//
//  WebLoginViewController.swift
//  calcul'ette
//
//  4.6.0 — Connexion via le site : quand le formulaire natif se heurte à un CAPTCHA
//  (reconnaissance d'images), l'utilisateur ouvre le site dans une WebView intégrée,
//  se connecte là-bas (et résout le captcha à la main), puis l'app RÉCUPÈRE les cookies
//  de session depuis la WebView. Les cookies de l'app sont aussi injectés dans la
//  WebView avant l'ouverture (âge, préférences) pour partir sur les mêmes bases.
//

import UIKit
import WebKit

protocol WebLoginViewControllerDelegate: AnyObject {
    func webLoginDidSucceed()
    func webLoginDidCancel()
}

final class WebLoginViewController: UIViewController {

    weak var delegate: WebLoginViewControllerDelegate?
    /// V4614 : fenêtre dédiée (au-dessus de tout) — aucun voile du conteneur ne peut la recouvrir.
    var hostWindow: UIWindow?

    private var webView: WKWebView!
    private let closeButton = UIBarButtonItem()
    private var syncOutDone = false
    private var pollTimer: Timer?
    private var didNotifySuccess = false
    private var webViewTopConstraint: NSLayoutConstraint?

    private let startURL: URL = {
        // Page de connexion du site (le formulaire natif part du même endroit).
        let base = AccountSession.shared.activeBaseURL
        return URL(string: base + "/login") ?? URL(string: "https://www.pornhub.com/login")!
    }()

    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) n'est pas supporté")
    }

    deinit {
        pollTimer?.invalidate()
    }

    // MARK: - UI

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        setupUI()
        // V4615 : LE mécanisme des anciennes versions contre le voile du site — créer
        // systématiquement les cookies d'âge/consentement AVANT l'injection dans la
        // WebView. Sans eux, le site affiche son modal d'âge et floute TOUTE la page
        // (sur une instance LiveContainer fraîche, ces cookies n'existent pas encore).
        AccountSession.shared.ensureAgeCookies()
        // V4611 : présenté SANS UINavigationController, navigationItem n'est jamais rendu
        // (ni Annuler ni Terminé) — on installe une barre de repli.
        if navigationController == nil {
            installFallbackBar()
        }
        pushAppCookiesIntoWebView {
            self.loadLoginPage()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        purgeAnyResidualBlur()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // V4612 : dans LiveContainer, le flou peut être (ré)installé ENTRE viewWillAppear et
        // viewDidAppear — on purge une seconde fois, la webview est alors entièrement libre.
        purgeAnyResidualBlur()
    }

    private func purgeAnyResidualBlur() {
        AppLockManager.shared.purgeSwitcherBlurNow()
    }

    /// Barre de repli (Annuler / titre / Terminé) quand l'écran n'est pas dans un
    /// contrôleur de navigation — les navigationItem seraient silencieusement ignorés.
    private func installFallbackBar() {
        let bar = UIView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)

        let cancel = UIButton(type: .system)
        cancel.setTitle("Annuler", for: .normal)
        cancel.addTarget(self, action: #selector(onCancelTap), for: .touchUpInside)
        cancel.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(cancel)

        let titleLabel = UILabel()
        titleLabel.text = "Connexion sur le site"
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textAlignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(titleLabel)

        let done = UIButton(type: .system)
        done.setTitle("Terminé", for: .normal)
        done.titleLabel?.font = .boldSystemFont(ofSize: 17)
        done.tintColor = ThemeManager.shared.accentColor
        done.addTarget(self, action: #selector(onDoneTap), for: .touchUpInside)
        done.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(done)

        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 44),
            cancel.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 16),
            cancel.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            titleLabel.centerXAnchor.constraint(equalTo: bar.centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            done.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -16),
            done.centerYAnchor.constraint(equalTo: bar.centerYAnchor)
        ])

        // La webview passe sous la barre de repli.
        webViewTopConstraint?.isActive = false
        webViewTopConstraint = webView.topAnchor.constraint(equalTo: bar.bottomAnchor)
        webViewTopConstraint?.isActive = true
    }

    private func setupUI() {
        title = "Connexion sur le site"
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .cancel,
            target: self, action: #selector(onCancelTap)
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "Terminé", style: .done,
            target: self, action: #selector(onDoneTap)
        )

        // V4612 : plus AUCUN texte sur cet écran — l'explication vit sur la page de
        // connexion native, AVANT d'ouvrir le site. La webview occupe tout l'écran.
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = AccountSession.shared.userAgent // même UA que l'app
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)

        webViewTopConstraint = webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor)
        NSLayoutConstraint.activate([
            webViewTopConstraint!,
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        // Détection régulière : le site connecte parfois sans changer d'URL (SPA).
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.detectLoggedInState()
        }
    }

    // MARK: - Cookies app ⇄ WebView

    /// Injecte les cookies de l'app (âge, session éventuelle) dans la WebView.
    private func pushAppCookiesIntoWebView(done: @escaping () -> Void) {
        let store = WKWebsiteDataStore.default().httpCookieStore
        let appCookies = (HTTPCookieStorage.shared.cookies ?? [])
            .filter { $0.domain.contains("pornhub") }
        let group = DispatchGroup()
        for cookie in appCookies {
            group.enter()
            store.setCookie(cookie) { group.leave() }
        }
        group.notify(queue: .main, execute: done)
    }

    /// Récupère les cookies de la WebView (session créée sur le site) vers l'app.
    private func pullWebCookiesIntoApp(completion: @escaping () -> Void) {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            for cookie in cookies where cookie.domain.contains("pornhub") {
                HTTPCookieStorage.shared.setCookie(cookie)
            }
            AccountSession.shared.captureCurrentHTTPCookies()
            completion()
        }
    }

    // MARK: - Chargement + détection

    private func loadLoginPage() {
        var req = URLRequest(url: startURL)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        webView.load(req)
    }

    private func detectLoggedInState() {
        guard !syncOutDone else { return }
        let js = """
        (function() {
            if (document.getElementById('headerProfileMenu')) return 'yes';
            if (document.querySelector('.userMenu')) return 'yes';
            if (document.getElementById('mobileProfileMenu')) return 'yes';
            if (document.getElementById('profileMenuDropdown')) return 'yes';
            return 'no';
        })()
        """
        webView.evaluateJavaScript(js) { [weak self] result, _ in
            guard let self = self, (result as? String) == "yes" else { return }
            self.adoptSession()
        }
    }

    /// Session détectée : synchronise les cookies puis valide côté app.
    private func adoptSession() {
        guard !syncOutDone else { return }
        syncOutDone = true
        pollTimer?.invalidate()
        pullWebCookiesIntoApp { [weak self] in
            guard let self = self else { return }
            AccountSession.shared.adoptWebLoginSession { ok, username in
                if ok {
                    guard !self.didNotifySuccess else { return }
                    self.didNotifySuccess = true
                    self.closeAndNotify { self.delegate?.webLoginDidSucceed() }
                } else {
                    self.syncOutDone = false
                    self.retryAlert(reason: username.isEmpty ? "aucun compte connecté détecté" : "session invalide")
                }
            }
        }
    }

    private func retryAlert(reason: String) {
        let alert = UIAlertController(
            title: "Connexion non détectée",
            message: "L'app n'a pas retrouvé de session valide sur le site (\(reason)). Terminez la connexion dans la page, puis touchez « Terminé ».",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Continuer sur le site", style: .cancel))
        alert.addAction(UIAlertAction(title: "Réessayer maintenant", style: .default) { [weak self] _ in
            self?.adoptSession()
        })
        present(alert, animated: true)
    }

    // MARK: - Boutons

    @objc private func onDoneTap() {
        adoptSession()
    }

    @objc private func onCancelTap() {
        closeAndNotify { [weak self] in
            self?.delegate?.webLoginDidCancel()
        }
    }

    /// V4614 : fermeture = masquer la fenêtre dédiée (repli : dismiss classique).
    private func closeAndNotify(_ after: @escaping () -> Void) {
        pollTimer?.invalidate()
        let w = hostWindow
        hostWindow = nil
        if let w {
            UIView.animate(withDuration: 0.18, animations: { w.alpha = 0 }, completion: { _ in
                w.isHidden = true
                w.rootViewController = nil
                after()
            })
        } else {
            dismiss(animated: true) { after() }
        }
    }
}

extension WebLoginViewController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        detectLoggedInState()
    }
}
