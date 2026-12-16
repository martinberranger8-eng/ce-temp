//
//  FirstRunSetupViewController.swift
//  calcul'ette
//
//  V464 : première configuration de l'application (affichée une seule fois).
//    - Configuration du code d'accès (réutilise PasscodeEntryViewController en .createNew,
//      avec choix de la longueur : 4, 6, 8 chiffres ou longueur libre).
//    - Interrupteur « Mode incognito » : la Calculatrice leurre s'affiche automatiquement
//      à l'ouverture de l'application, avant même l'écran de saisie du code.
//      Activé par défaut (AppSettings.registerDefaults).
//

import UIKit

final class FirstRunSetupViewController: UIViewController {

    // MARK: - UI

    private let scrollView = UIScrollView()
    private let iconContainer = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let introLabel = UILabel()

    private let codeCard = UIView()
    private let codeTitleLabel = UILabel()
    private let codeStatusLabel = UILabel()
    private let codeStatusIcon = UIImageView()

    private let incognitoCard = UIView()
    private let incognitoTitleLabel = UILabel()
    private let incognitoSubtitleLabel = UILabel()
    private let incognitoSwitch = UISwitch()

    private let finishButton = UIButton(type: .system)
    private let skipButton = UIButton(type: .system)
    private let footnoteLabel = UILabel()

    private var hasCode: Bool { AppSettings.shared.hasPasscode }

    /// Appelée à la fin du setup (Terminer ou Passer) : SceneDelegate installe
    /// alors l'interface principale. Fallback : dismiss si aucun callback fourni.
    var onFinish: (() -> Void)?

    private func completeSetup() {
        if let onFinish {
            onFinish()
        } else {
            dismiss(animated: true)
        }
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = UIColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1)
        buildUI()
        refreshCodeCard()
    }

    // MARK: - Construction

    private func buildUI() {
        let accent = ThemeManager.shared.accentColor

        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = true
        view.addSubview(scrollView)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        // Icône
        iconContainer.backgroundColor = accent
        iconContainer.layer.cornerRadius = 20
        iconContainer.translatesAutoresizingMaskIntoConstraints = false
        iconContainer.widthAnchor.constraint(equalToConstant: 76).isActive = true
        iconContainer.heightAnchor.constraint(equalToConstant: 76).isActive = true
        iconView.image = UIImage(systemName: "function",
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 34, weight: .semibold))
        iconView.tintColor = .white
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconContainer.addSubview(iconView)
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: iconContainer.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconContainer.centerYAnchor)
        ])
        stack.addArrangedSubview(iconContainer)

        // Titre
        titleLabel.text = "Bienvenue dans calcul'ette"
        titleLabel.font = .systemFont(ofSize: 26, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        stack.setCustomSpacing(14, after: iconContainer)
        stack.addArrangedSubview(titleLabel)

        // Introduction
        introLabel.text = "Une calculatrice ordinaire quand on ouvre l'application. Tapez votre code, puis « = » : le lecteur s'ouvre. Effacez le code : la calculatrice revient."
        introLabel.font = .systemFont(ofSize: 15, weight: .regular)
        introLabel.textColor = .secondaryLabel
        introLabel.textAlignment = .center
        introLabel.numberOfLines = 0
        stack.setCustomSpacing(14, after: titleLabel)
        stack.addArrangedSubview(introLabel)

        // Carte 1 : le code
        codeCard.backgroundColor = .secondarySystemBackground
        codeCard.layer.cornerRadius = 16
        codeCard.translatesAutoresizingMaskIntoConstraints = false
        codeCard.heightAnchor.constraint(equalToConstant: 74).isActive = true
        stack.setCustomSpacing(26, after: introLabel)
        stack.addArrangedSubview(codeCard)

        let codeStack = UIStackView()
        codeStack.axis = .horizontal
        codeStack.alignment = .center
        codeStack.spacing = 12
        codeStack.translatesAutoresizingMaskIntoConstraints = false
        codeCard.addSubview(codeStack)

        codeTitleLabel.text = "Votre code d'accès"
        codeTitleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        codeTitleLabel.textColor = .label

        codeStatusLabel.text = "Touchez pour le créer"
        codeStatusLabel.font = .systemFont(ofSize: 13, weight: .regular)
        codeStatusLabel.textColor = .secondaryLabel

        let codeLabels = UIStackView(arrangedSubviews: [codeTitleLabel, codeStatusLabel])
        codeLabels.axis = .vertical
        codeLabels.spacing = 2

        codeStatusIcon.contentMode = .scaleAspectFit
        codeStatusIcon.translatesAutoresizingMaskIntoConstraints = false
        codeStatusIcon.widthAnchor.constraint(equalToConstant: 24).isActive = true
        codeStatusIcon.heightAnchor.constraint(equalToConstant: 24).isActive = true

        let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
        chevron.tintColor = .tertiaryLabel
        chevron.contentMode = .scaleAspectFit
        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.widthAnchor.constraint(equalToConstant: 14).isActive = true

        codeStack.addArrangedSubview(codeStatusIcon)
        codeStack.addArrangedSubview(codeLabels)
        codeStack.addArrangedSubview(chevron)
        NSLayoutConstraint.activate([
            codeStack.leadingAnchor.constraint(equalTo: codeCard.leadingAnchor, constant: 16),
            codeStack.trailingAnchor.constraint(equalTo: codeCard.trailingAnchor, constant: -14),
            codeStack.centerYAnchor.constraint(equalTo: codeCard.centerYAnchor)
        ])
        let codeTap = UITapGestureRecognizer(target: self, action: #selector(presentCodeSetup))
        codeCard.addGestureRecognizer(codeTap)
        codeCard.isUserInteractionEnabled = true

        // Carte 2 : mode incognito
        incognitoCard.backgroundColor = .secondarySystemBackground
        incognitoCard.layer.cornerRadius = 16
        incognitoCard.translatesAutoresizingMaskIntoConstraints = false
        stack.setCustomSpacing(14, after: codeCard)
        stack.addArrangedSubview(incognitoCard)

        incognitoTitleLabel.text = "Mode incognito"
        incognitoTitleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        incognitoTitleLabel.textColor = .label

        incognitoSubtitleLabel.text = "La Calculatrice s'affiche automatiquement à l'ouverture, avant même l'écran de code."
        incognitoSubtitleLabel.font = .systemFont(ofSize: 13, weight: .regular)
        incognitoSubtitleLabel.textColor = .secondaryLabel
        incognitoSubtitleLabel.numberOfLines = 0

        incognitoSwitch.isOn = AppSettings.shared.directCalculatorStealthMode
        incognitoSwitch.onTintColor = accent
        incognitoSwitch.addTarget(self, action: #selector(incognitoChanged(_:)), for: .valueChanged)

        let incognitoLabels = UIStackView(arrangedSubviews: [incognitoTitleLabel, incognitoSubtitleLabel])
        incognitoLabels.axis = .vertical
        incognitoLabels.spacing = 3

        let incognitoStack = UIStackView(arrangedSubviews: [incognitoLabels, incognitoSwitch])
        incognitoStack.axis = .horizontal
        incognitoStack.alignment = .center
        incognitoStack.spacing = 12
        incognitoStack.translatesAutoresizingMaskIntoConstraints = false
        incognitoCard.addSubview(incognitoStack)
        NSLayoutConstraint.activate([
            incognitoStack.leadingAnchor.constraint(equalTo: incognitoCard.leadingAnchor, constant: 16),
            incognitoStack.trailingAnchor.constraint(equalTo: incognitoCard.trailingAnchor, constant: -14),
            incognitoStack.topAnchor.constraint(equalTo: incognitoCard.topAnchor, constant: 14),
            incognitoStack.bottomAnchor.constraint(equalTo: incognitoCard.bottomAnchor, constant: -14)
        ])

        // Bouton Terminer
        finishButton.setTitle("Terminer", for: .normal)
        finishButton.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        finishButton.setTitleColor(UIColor(red: 0.1, green: 0.06, blue: 0.0, alpha: 1), for: .normal)
        finishButton.setTitleColor(.tertiaryLabel, for: .disabled)
        finishButton.backgroundColor = accent
        finishButton.layer.cornerRadius = 14
        finishButton.translatesAutoresizingMaskIntoConstraints = false
        finishButton.heightAnchor.constraint(equalToConstant: 52).isActive = true
        finishButton.addTarget(self, action: #selector(finishTapped), for: .touchUpInside)
        stack.setCustomSpacing(28, after: incognitoCard)
        stack.addArrangedSubview(finishButton)

        // Passer
        skipButton.setTitle("Passer pour l'instant", for: .normal)
        skipButton.titleLabel?.font = .systemFont(ofSize: 14, weight: .regular)
        skipButton.setTitleColor(.secondaryLabel, for: .normal)
        skipButton.heightAnchor.constraint(equalToConstant: 38).isActive = true
        skipButton.addTarget(self, action: #selector(skipTapped), for: .touchUpInside)
        stack.setCustomSpacing(6, after: finishButton)
        stack.addArrangedSubview(skipButton)

        // Note
        footnoteLabel.text = "Tout se modifie plus tard dans Réglages › Verrouillage par code."
        footnoteLabel.font = .systemFont(ofSize: 12, weight: .regular)
        footnoteLabel.textColor = .tertiaryLabel
        footnoteLabel.textAlignment = .center
        footnoteLabel.numberOfLines = 0
        stack.setCustomSpacing(10, after: skipButton)
        stack.addArrangedSubview(footnoteLabel)

        // Contraintes du stack dans la scroll view
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.topAnchor, constant: 40),
            stack.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: -22),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -24),
            iconContainer.centerXAnchor.constraint(equalTo: stack.centerXAnchor)
        ])
    }

    // MARK: - État

    private func refreshCodeCard() {
        if hasCode, let code = AppSettings.shared.appPasscode {
            codeStatusIcon.image = UIImage(systemName: "checkmark.circle.fill")
            codeStatusIcon.tintColor = .systemGreen
            codeStatusLabel.text = "Code de \(code.count) chiffres défini"
            codeStatusLabel.textColor = .systemGreen
            finishButton.isEnabled = true
            finishButton.alpha = 1
        } else {
            codeStatusIcon.image = UIImage(systemName: "lock.open.fill")
            codeStatusIcon.tintColor = .systemOrange
            codeStatusLabel.text = "Touchez pour le créer"
            codeStatusLabel.textColor = .secondaryLabel
            finishButton.isEnabled = false
            finishButton.alpha = 0.55
        }
    }

    // MARK: - Actions

    @objc private func presentCodeSetup() {
        ThemeManager.shared.haptic()
        let vc = PasscodeEntryViewController_V37(mode: .createNew)
        vc.onSetupCompleted = { [weak self] savedCode in
            guard let self else { return }
            if savedCode != nil {
                ThemeManager.shared.notificationHaptic(.success)
            }
            self.refreshCodeCard()
        }
        present(vc, animated: true)
    }

    @objc private func incognitoChanged(_ sender: UISwitch) {
        ThemeManager.shared.selectionHaptic()
        AppSettings.shared.directCalculatorStealthMode = sender.isOn
    }

    @objc private func finishTapped() {
        guard hasCode else { return }
        ThemeManager.shared.notificationHaptic(.success)
        AppSettings.shared.isSetupCompleted = true
        completeSetup()
    }

    @objc private func skipTapped() {
        ThemeManager.shared.haptic()
        AppSettings.shared.isSetupCompleted = true
        completeSetup()
    }
}
