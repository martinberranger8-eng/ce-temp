//
//  LoginViewController_V34.swift
//  calcul'ette
//
//  V34: 100% Native login screen — email login fix, show/hide password eye toggle,
//  inline error feedback, and native 2-factor verification code prompt.
//

import UIKit

protocol LoginViewControllerDelegate: AnyObject {
    func loginDidSucceed()
    func loginDidCancel()
}

final class LoginViewController: UIViewController {
    weak var delegate: LoginViewControllerDelegate?

    private let scrollView = UIScrollView()
    private let contentView = UIView()

    private let iconView: UIImageView = {
        let iv = UIImageView(image: UIImage(systemName: "person.crop.circle.badge.checkmark"))
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.tintColor = .systemOrange
        iv.contentMode = .scaleAspectFit
        return iv
    }()

    private let titleLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = .systemFont(ofSize: 28, weight: .bold)
        l.text = "Connexion"
        l.textAlignment = .center
        l.textColor = .label
        l.adjustsFontForContentSizeCategory = true
        return l
    }()

    private let subtitleLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = .preferredFont(forTextStyle: .subheadline)
        l.adjustsFontForContentSizeCategory = true
        l.text = "Connectez-vous avec l'adresse e-mail et le mot de passe de votre compte pour retrouver vos favoris, playlists, abonnements et historique."
        l.textAlignment = .center
        l.numberOfLines = 0
        l.textColor = .secondaryLabel
        return l
    }()

    private let errorLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = .preferredFont(forTextStyle: .footnote)
        l.adjustsFontForContentSizeCategory = true
        l.textColor = .systemRed
        l.textAlignment = .center
        l.numberOfLines = 0
        l.isHidden = true
        return l
    }()

    private let identifierField: UITextField = {
        let tf = UITextField()
        tf.translatesAutoresizingMaskIntoConstraints = false
        tf.backgroundColor = .secondarySystemGroupedBackground
        tf.layer.cornerRadius = 12
        tf.layer.cornerCurve = .continuous
        tf.keyboardType = .emailAddress
        tf.autocapitalizationType = .none
        tf.autocorrectionType = .no
        tf.spellCheckingType = .no
        tf.textContentType = .username
        tf.clearButtonMode = .whileEditing
        tf.placeholder = "Adresse e-mail du compte"
        tf.font = .preferredFont(forTextStyle: .body)
        tf.adjustsFontForContentSizeCategory = true
        tf.returnKeyType = .next
        let leftPad = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 50))
        tf.leftView = leftPad
        tf.leftViewMode = .always
        return tf
    }()

    private let passwordField: UITextField = {
        let tf = UITextField()
        tf.translatesAutoresizingMaskIntoConstraints = false
        tf.backgroundColor = .secondarySystemGroupedBackground
        tf.layer.cornerRadius = 12
        tf.layer.cornerCurve = .continuous
        tf.isSecureTextEntry = true
        tf.textContentType = .password
        tf.autocapitalizationType = .none
        tf.autocorrectionType = .no
        tf.spellCheckingType = .no
        tf.placeholder = "Mot de passe"
        tf.font = .preferredFont(forTextStyle: .body)
        tf.adjustsFontForContentSizeCategory = true
        tf.returnKeyType = .go
        let leftPad = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 50))
        tf.leftView = leftPad
        tf.leftViewMode = .always
        return tf
    }()

    private let eyeButton = UIButton(type: .system)

    private let loginButton: UIButton = {
        var cfg = UIButton.Configuration.filled()
        cfg.title = "Se connecter"
        cfg.buttonSize = .large
        cfg.cornerStyle = .large
        cfg.baseBackgroundColor = .systemOrange
        cfg.baseForegroundColor = .white
        let b = UIButton(configuration: cfg)
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }()

    // V4612 : l'explication de la connexion web vit ICI (avant d'ouvrir le site) —
    // l'écran web, lui, est vierge de tout texte.
    private let webLoginHint: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = .preferredFont(forTextStyle: .footnote)
        l.textColor = .secondaryLabel
        l.textAlignment = .center
        l.numberOfLines = 0
        l.text = "Le site demande parfois un CAPTCHA. Touchez « Se connecter via le site » : la page s'ouvre en clair, connectez-vous là-bas — dès que c'est fait, l'app récupère votre session automatiquement. « Terminé » (en haut à droite) force la récupération, « Annuler » referme."
        return l
    }()

    // 4.6.0 : le site demande parfois un CAPTCHA (reconnaissance d'images) que le
    // formulaire natif ne peut pas résoudre — on ouvre le site dans une WebView et
    // l'app récupère la session via les cookies.
    private let webLoginButton: UIButton = {
        var cfg = UIButton.Configuration.borderless()
        cfg.title = "Se connecter via le site (captcha)"
        cfg.image = UIImage(systemName: "safari")
        cfg.imagePadding = 8
        cfg.baseForegroundColor = .systemBlue
        let b = UIButton(configuration: cfg)
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }()

    private let cancelButton: UIButton = {
        let b = UIButton(type: .system)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.setTitle("Annuler", for: .normal)
        b.setTitleColor(.secondaryLabel, for: .normal)
        return b
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            sheetPresentationController?.detents = [.large()]
            sheetPresentationController?.prefersGrabberVisible = true
            sheetPresentationController?.preferredCornerRadius = 24
        }
        setupPasswordToggle()
        setupViews()
        setupKeyboardObservers()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        identifierField.becomeFirstResponder()
    }

    private func setupPasswordToggle() {
        eyeButton.frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        eyeButton.tintColor = .secondaryLabel
        eyeButton.setImage(UIImage(systemName: "eye"), for: .normal)
        eyeButton.accessibilityLabel = "Afficher ou masquer le mot de passe"
        eyeButton.addTarget(self, action: #selector(togglePasswordVisibility), for: .touchUpInside)

        let container = UIView(frame: CGRect(x: 0, y: 0, width: 48, height: 44))
        container.addSubview(eyeButton)
        passwordField.rightView = container
        passwordField.rightViewMode = .always
    }

    @objc private func togglePasswordVisibility() {
        passwordField.isSecureTextEntry.toggle()
        let icon = passwordField.isSecureTextEntry ? "eye" : "eye.slash"
        eyeButton.setImage(UIImage(systemName: icon), for: .normal)
    }

    private func setupViews() {
        view.addSubview(scrollView)
        scrollView.addSubview(contentView)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        contentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.keyboardDismissMode = .interactive

        contentView.addSubview(iconView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(subtitleLabel)
        contentView.addSubview(identifierField)
        contentView.addSubview(passwordField)
        contentView.addSubview(errorLabel)
        contentView.addSubview(loginButton)
        contentView.addSubview(webLoginButton)
        contentView.addSubview(webLoginHint)   // V4613 : le label DOIT être dans la hiérarchie avant ses contraintes (crash 4.6.12)
        contentView.addSubview(cancelButton)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentView.topAnchor.constraint(equalTo: scrollView.topAnchor),
            contentView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            contentView.widthAnchor.constraint(equalTo: scrollView.widthAnchor),

            iconView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 28),
            iconView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 68),
            iconView.heightAnchor.constraint(equalToConstant: 68),

            titleLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 16),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 28),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -28),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),

            identifierField.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 24),
            identifierField.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 28),
            identifierField.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -28),
            identifierField.heightAnchor.constraint(equalToConstant: 52),

            passwordField.topAnchor.constraint(equalTo: identifierField.bottomAnchor, constant: 12),
            passwordField.leadingAnchor.constraint(equalTo: identifierField.leadingAnchor),
            passwordField.trailingAnchor.constraint(equalTo: identifierField.trailingAnchor),
            passwordField.heightAnchor.constraint(equalToConstant: 52),

            errorLabel.topAnchor.constraint(equalTo: passwordField.bottomAnchor, constant: 12),
            errorLabel.leadingAnchor.constraint(equalTo: identifierField.leadingAnchor),
            errorLabel.trailingAnchor.constraint(equalTo: identifierField.trailingAnchor),

            loginButton.topAnchor.constraint(equalTo: errorLabel.bottomAnchor, constant: 16),
            loginButton.leadingAnchor.constraint(equalTo: identifierField.leadingAnchor),
            loginButton.trailingAnchor.constraint(equalTo: identifierField.trailingAnchor),
            loginButton.heightAnchor.constraint(equalToConstant: 52),

            webLoginButton.topAnchor.constraint(equalTo: loginButton.bottomAnchor, constant: 14),
            webLoginButton.leadingAnchor.constraint(equalTo: identifierField.leadingAnchor),
            webLoginButton.trailingAnchor.constraint(equalTo: identifierField.trailingAnchor),

            webLoginHint.topAnchor.constraint(equalTo: webLoginButton.bottomAnchor, constant: 6),
            webLoginHint.leadingAnchor.constraint(equalTo: identifierField.leadingAnchor),
            webLoginHint.trailingAnchor.constraint(equalTo: identifierField.trailingAnchor),

            cancelButton.topAnchor.constraint(equalTo: webLoginHint.bottomAnchor, constant: 14),
            cancelButton.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            cancelButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -40)
        ])

        loginButton.addTarget(self, action: #selector(onLoginTap), for: .touchUpInside)
        webLoginButton.addTarget(self, action: #selector(onWebLoginTap), for: .touchUpInside)
        cancelButton.addTarget(self, action: #selector(onCancelTap), for: .touchUpInside)

        identifierField.delegate = self
        passwordField.delegate = self
    }

    private func setupKeyboardObservers() {
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillShow(_:)),
                                               name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillHide(_:)),
                                               name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @objc private func keyboardWillShow(_ n: Notification) {
        guard let frame = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        scrollView.contentInset.bottom = frame.height + 20
        scrollView.verticalScrollIndicatorInsets.bottom = frame.height
    }

    @objc private func keyboardWillHide(_ n: Notification) {
        scrollView.contentInset.bottom = 0
        scrollView.verticalScrollIndicatorInsets.bottom = 0
    }

    @objc private func onLoginTap() {
        view.endEditing(true)
        errorLabel.isHidden = true
        guard let identifier = identifierField.text?.trimmingCharacters(in: .whitespacesAndNewlines), !identifier.isEmpty,
              let pass = passwordField.text, !pass.isEmpty else {
            showError("Veuillez saisir votre adresse e-mail et votre mot de passe.")
            return
        }
        if !identifier.contains("@") {
            showError("Veuillez saisir l'adresse e-mail associée à votre compte (et non le pseudo).")
            return
        }

        setLoading(true)
        AccountSession.shared.loginWithOutcome(identifier: identifier, password: pass) { [weak self] outcome in
            guard let self = self else { return }
            self.setLoading(false)
            self.handleOutcome(outcome, identifier: identifier, password: pass)
        }
    }

    private func handleOutcome(_ outcome: AccountSession.LoginOutcome, identifier: String, password: String) {
        switch outcome {
        case .success:
            ThemeManager.shared.haptic(.medium)
            delegate?.loginDidSucceed()

        case .twoFactorRequired(let challenge):
            promptTwoFactorCode(challenge: challenge, identifier: identifier, password: password)

        case .failure(let msg):
            let base = msg.isEmpty ? "Échec de la connexion." : msg
            if base.lowercased().contains("identifiant") {
                // 4.6.1 : le serveur refuse parfois des identifiants CORRECTS (anti-bot,
                // jeton périmé…) — orienter vers la connexion par le site, qui règle aussi
                // les CAPTCHA que le formulaire natif ne peut pas résoudre.
                showError(base + "\n\nVérifiez la casse (majuscules/minuscules). Si vos identifiants sont sûrs, touchez « Se connecter via le site (captcha) » ci-dessous : le site s'ouvre et l'app récupère votre session automatiquement.")
            } else {
                showError(base)
            }
        }
    }

    private func promptTwoFactorCode(challenge: AccountSession.TwoFactorChallenge, identifier: String, password: String) {
        let alert = UIAlertController(
            title: "Code de vérification",
            message: "Entrez le code à 6 chiffres envoyé à \(challenge.email).",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.placeholder = "Code de vérification"
            tf.keyboardType = .numberPad
            tf.textContentType = .oneTimeCode
            tf.textAlignment = .center
        }
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: "Valider", style: .default) { [weak self] _ in
            guard let self = self else { return }
            let code = alert.textFields?.first?.text ?? ""
            self.setLoading(true)
            AccountSession.shared.verifyTwoFactor(
                code: code,
                challenge: challenge,
                identifier: identifier,
                password: password
            ) { [weak self] outcome in
                guard let self = self else { return }
                self.setLoading(false)
                self.handleOutcome(outcome, identifier: identifier, password: password)
            }
        })
        present(alert, animated: true)
    }

    @objc private func onCancelTap() {
        delegate?.loginDidCancel()
    }

    // 4.6.0 : connexion sur le site (le CAPTCHA se résout à la main dans la WebView).
    @objc private func onWebLoginTap() {
        ThemeManager.shared.haptic()
        let web = WebLoginViewController()
        web.delegate = self
        let nav = UINavigationController(rootViewController: web)
        nav.modalPresentationStyle = .fullScreen
        // V4614 : la connexion web vit dans sa PROPRE fenêtre (niveau .alert + 2), comme la
        // fenêtre de verrouillage — aucun voile/flou du conteneur ne peut jamais la recouvrir.
        if let scene = view.window?.windowScene
            ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            let w = UIWindow(windowScene: scene)
            w.windowLevel = .alert + 2
            w.rootViewController = nav
            w.makeKeyAndVisible()
            web.hostWindow = w
        } else {
            // Aucune scène disponible : repli sur la présentation classique.
            present(nav, animated: true)
        }
    }

    private func setLoading(_ loading: Bool) {
        var cfg = loginButton.configuration
        cfg?.showsActivityIndicator = loading
        cfg?.title = loading ? "Connexion en cours…" : "Se connecter"
        loginButton.configuration = cfg
        loginButton.isEnabled = !loading
        identifierField.isEnabled = !loading
        passwordField.isEnabled = !loading
    }

    private func showError(_ msg: String) {
        ThemeManager.shared.haptic()
        errorLabel.text = msg
        errorLabel.isHidden = false
    }
}

extension LoginViewController: UITextFieldDelegate {
    func textFieldShouldReturn(_ tf: UITextField) -> Bool {
        if tf == identifierField {
            passwordField.becomeFirstResponder()
        } else {
            onLoginTap()
        }
        return true
    }
}

extension LoginViewController: WebLoginViewControllerDelegate {
    func webLoginDidSucceed() {
        ThemeManager.shared.haptic(.medium)
        errorLabel.text = nil
        errorLabel.isHidden = true
        delegate?.loginDidSucceed()
    }

    func webLoginDidCancel() {
        // Rien : l'utilisateur continue la saisie manuelle s'il veut.
    }
}
