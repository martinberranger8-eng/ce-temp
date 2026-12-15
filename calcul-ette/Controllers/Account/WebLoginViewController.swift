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

    private var webView: WKWebView!
    private let closeButton = UIBarButtonItem()
    private let hintLabel = UILabel()
    private var syncOutDone = false
    private var pollTimer: Timer?
    private var didNotifySuccess = false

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
        pushAppCookiesIntoWebView {
            self.loadLoginPage()
        }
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

        hintLabel.text = "Connectez-vous sur le site (et résolvez le CAPTCHA s'il apparaît). Dès que la connexion est détectée, l'app récupère votre session. Sinon touchez « Terminé »."
        hintLabel.font = .preferredFont(forTextStyle: .footnote)
        hintLabel.textColor = .secondaryLabel
        hintLabel.numberOfLines = 0
        hintLabel.textAlignment = .center
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hintLabel)

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = AccountSession.shared.userAgent // même UA que l'app
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)

        NSLayoutConstraint.activate([
            hintLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            hintLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            hintLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            webView.topAnchor.constraint(equalTo: hintLabel.bottomAnchor, constant: 8),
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
                    self.dismiss(animated: true) {
                        self.delegate?.webLoginDidSucceed()
                    }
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
        pollTimer?.invalidate()
        dismiss(animated: true) {
            self.delegate?.webLoginDidCancel()
        }
    }
}

extension WebLoginViewController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        detectLoggedInState()
    }
}
