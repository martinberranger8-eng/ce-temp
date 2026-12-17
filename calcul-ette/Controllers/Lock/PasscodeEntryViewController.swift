//
//  PasscodeEntryViewController_V37.swift
//  calcul'ette
//
//  V36: Native Apple-HIG passcode gate & setup controller:
//    - `.unlock`: Shown on app launch when a passcode is active. Entering the
//      right code unlocks the app; entering ANY wrong code seamlessly switches
//      into `AppleCalculatorViewController_V37` (where typing `realCode + =` unlocks!).
//    - `.createNew` / `.changeExisting` / `.verifyToDisable`: Native sheet flow
//      from Settings allowing 4–8 digit numeric codes with confirmation.
//

import UIKit
import LocalAuthentication

/// V43.4 : longueur du code — préréglages 4 / 6 / 8 chiffres (validation automatique)
/// ou longueur libre (4 à 16 chiffres, validation par ✓ : aucune validation automatique).
enum PasscodeLengthChoice: Int, CaseIterable {
    case four = 4
    case six = 6
    case eight = 8
    case custom = 0

    var segmentTitle: String { self == .custom ? "Libre" : "\(rawValue)" }

    static let customMin = 4
    /// La Calculatrice leurre retient 16 chiffres au maximum.
    static let customMax = 16
    private static let manualKey = "passcode_manual_validation_v43"

    /// Le code enregistré a été créé en « longueur libre » → il faut toucher ✓ pour valider.
    static var storedNeedsValidation: Bool {
        get { UserDefaults.standard.bool(forKey: manualKey) && AppSettings.shared.hasPasscode }
        set { UserDefaults.standard.set(newValue, forKey: manualKey) }
    }

    /// Choix correspondant au code actuel (pour pré-sélectionner lors d'un changement).
    static var current: PasscodeLengthChoice {
        guard AppSettings.shared.hasPasscode, let n = AppSettings.shared.appPasscode?.count else { return .six }
        if storedNeedsValidation { return .custom }
        return PasscodeLengthChoice(rawValue: n) ?? .custom
    }

    /// Texte court pour les Paramètres.
    static var settingsDescription: String {
        let n = AppSettings.shared.appPasscode?.count ?? 4
        return storedNeedsValidation ? "Libre · \(n) chiffres" : "\(n) chiffres"
    }
}

final class PasscodeEntryViewController_V37: UIViewController {

    enum FlowMode {
        case unlock
        case createNew
        case changeExisting
        case verifyToDisable
    }

    private enum SetupStage {
        case verifyCurrent
        case enterFirst
        case confirmFirst(String)
    }

    let flowMode: FlowMode
    var onUnlockSuccess: (() -> Void)?
    /// V4610 : une animation de résultat (éjection / anneau) est en cours — la saisie est gelée.
    private var isAnimatingResult = false
    var onWrongCodeOpenCalculator: (() -> Void)?
    var onSetupCompleted: ((String?) -> Void)? // non-nil = new passcode saved, nil = disabled

    private var stage: SetupStage
    private var digits: String = ""

    private let iconContainer = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let dotsStack = UIStackView()
    private let hintLabel = UILabel()
    private let keypadStack = UIStackView()
    private var roundButtons: [KeypadButton] = []
    private var confirmBarButton: UIBarButtonItem?
    // V43.4 : longueur du code
    private var lengthChoice: PasscodeLengthChoice = PasscodeLengthChoice.current
    private let lengthControl = UISegmentedControl(items: PasscodeLengthChoice.allCases.map { $0.segmentTitle })
    private var validateKey: KeypadButton?
    private var leftBioKey: KeypadButton?
    private var cornerBioButton: UIButton?
    private var autoAdvanceWork: DispatchWorkItem?

    /// L'étape en cours demande de toucher ✓ (pas de validation automatique).
    private var needsManualValidation: Bool {
        switch (flowMode, stage) {
        case (.unlock, _), (_, .verifyCurrent):
            return PasscodeLengthChoice.storedNeedsValidation
        case (_, .enterFirst), (_, .confirmFirst):
            return lengthChoice == .custom
        }
    }

    private var targetUnlockLength: Int {
        max(4, AppSettings.shared.appPasscode?.count ?? 4)
    }

    init(mode: FlowMode) {
        self.flowMode = mode
        switch mode {
        case .unlock:
            self.stage = .verifyCurrent
        case .createNew:
            self.stage = .enterFirst
        case .changeExisting, .verifyToDisable:
            self.stage = .verifyCurrent
        }
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        setupNavigationIfModal()
        setupViews()
        updatePromptsForCurrentStage(animated: false)
        refreshDots()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if flowMode == .unlock && AppSettings.shared.biometricsEnabled {
            promptBiometricsIfAvailable()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        keypadStack.layoutIfNeeded()
        for b in roundButtons {
            b.updateCornerShape()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        keypadStack.layoutIfNeeded()
        for b in roundButtons {
            b.updateCornerShape()
        }
    }

    // MARK: - Navigation (Sheet Mode from Settings)

    private func setupNavigationIfModal() {
        guard flowMode != .unlock else { return }
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "Annuler",
            style: .plain,
            target: self,
            action: #selector(onCancelTap)
        )
        let actionBtn = UIBarButtonItem(
            title: "Continuer",
            style: .done,
            target: self,
            action: #selector(onNextStepTap)
        )
        actionBtn.isEnabled = false
        confirmBarButton = actionBtn
        lengthControl.addTarget(self, action: #selector(onLengthChanged), for: .valueChanged)
        lengthControl.accessibilityLabel = "Longueur du code"
        if flowMode == .createNew { lengthChoice = .six }
        updateRightBarButtonVisibility()
    }

    private func updateRightBarButtonVisibility() {
        guard flowMode != .unlock else { updateValidateKey(); return }
        switch stage {
        case .verifyCurrent:
            navigationItem.rightBarButtonItem = nil
        case .enterFirst:
            confirmBarButton?.title = "Continuer"
            confirmBarButton?.isEnabled = lengthChoice == .custom
                ? digits.count >= PasscodeLengthChoice.customMin
                : digits.count == lengthChoice.rawValue
            navigationItem.rightBarButtonItem = confirmBarButton
        case .confirmFirst(let first):
            confirmBarButton?.title = "Enregistrer"
            confirmBarButton?.isEnabled = digits.count == first.count
            navigationItem.rightBarButtonItem = confirmBarButton
        }
        updateLengthControlVisibility()
        updateValidateKey()
    }

    // MARK: - V43.4 : longueur du code & touche ✓

    private func updateLengthControlVisibility() {
        guard flowMode != .unlock else { return }
        if case .enterFirst = stage {
            lengthControl.selectedSegmentIndex = PasscodeLengthChoice.allCases.firstIndex(of: lengthChoice) ?? 1
            navigationItem.titleView = lengthControl
        } else {
            navigationItem.titleView = nil
        }
    }

    @objc private func onLengthChanged() {
        let idx = lengthControl.selectedSegmentIndex
        guard PasscodeLengthChoice.allCases.indices.contains(idx) else { return }
        ThemeManager.shared.haptic(.light)
        lengthChoice = PasscodeLengthChoice.allCases[idx]
        autoAdvanceWork?.cancel()
        digits = ""
        updatePromptsForCurrentStage(animated: true)
        refreshDots()
    }

    private func updateValidateKey() {
        let manual = needsManualValidation
        validateKey?.isHidden = !manual
        let minCount: Int
        switch stage {
        case .confirmFirst(let first): minCount = first.count
        case .enterFirst: minCount = PasscodeLengthChoice.customMin
        case .verifyCurrent: minCount = 1
        }
        let enabled = digits.count >= minCount
        validateKey?.isEnabled = enabled
        validateKey?.alpha = enabled ? 1 : 0.4
        // Face ID / Touch ID : touche en bas à gauche, ou petit bouton en haut si ✓ occupe la place.
        leftBioKey?.isHidden = manual
        cornerBioButton?.isHidden = !manual
    }

    private func onValidateTap() {
        guard !isAnimatingResult, needsManualValidation, !digits.isEmpty else { return }
        ThemeManager.shared.haptic(.medium)
        switch (flowMode, stage) {
        case (.unlock, _):
            evaluateUnlockAttempt()
        case (_, .verifyCurrent):
            evaluateCurrentPasscodeVerification()
        case (_, .enterFirst):
            guard digits.count >= PasscodeLengthChoice.customMin else {
                subtitleLabel.text = "Au moins \(PasscodeLengthChoice.customMin) chiffres."
                return
            }
            onNextStepTap()
        case (_, .confirmFirst):
            onNextStepTap()
        }
    }

    // MARK: - Views

    private func setupViews() {
        let accent = ThemeManager.shared.accentColor

        iconContainer.translatesAutoresizingMaskIntoConstraints = false
        iconContainer.backgroundColor = accent.withAlphaComponent(0.14)
        iconContainer.layer.cornerRadius = 28
        iconContainer.layer.cornerCurve = .continuous

        let symCfg = UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold)
        iconView.image = UIImage(systemName: "lock.shield.fill", withConfiguration: symCfg)
        iconView.tintColor = accent
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconContainer.addSubview(iconView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 24, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 2

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = .preferredFont(forTextStyle: .subheadline)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.textAlignment = .center
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.numberOfLines = 3

        dotsStack.translatesAutoresizingMaskIntoConstraints = false
        dotsStack.axis = .horizontal
        dotsStack.alignment = .center
        dotsStack.spacing = 14

        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.font = .preferredFont(forTextStyle: .footnote)
        hintLabel.textColor = .tertiaryLabel
        hintLabel.textAlignment = .center
        hintLabel.adjustsFontForContentSizeCategory = true
        hintLabel.numberOfLines = 3

        keypadStack.translatesAutoresizingMaskIntoConstraints = false
        keypadStack.axis = .vertical
        keypadStack.distribution = .fillEqually
        keypadStack.spacing = 14

        for rowDigits in [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]] {
            let row = UIStackView()
            row.axis = .horizontal
            row.distribution = .fillEqually
            row.spacing = 22
            for d in rowDigits {
                let btn = makeDigitButton(d)
                row.addArrangedSubview(btn)
            }
            keypadStack.addArrangedSubview(row)
        }

        // Bottom row: [Biometrics or Spacer] [0] [Delete]
        let bottomRow = UIStackView()
        bottomRow.axis = .horizontal
        bottomRow.distribution = .fillEqually
        bottomRow.spacing = 22

        // V43.4 : case de gauche = ✓ (longueur libre) et/ou Face ID / Touch ID
        let leftSlot = UIView()
        if flowMode == .unlock && AppSettings.shared.biometricsEnabled && canEvaluateBiometrics() {
            let bioBtn = KeypadButton(title: nil, symbol: biometricSymbolName(), isPlain: true)
            bioBtn.accessibilityLabel = "Déverrouiller avec Face ID ou Touch ID"
            bioBtn.onTap = { [weak self] in self?.promptBiometricsIfAvailable() }
            roundButtons.append(bioBtn)
            bioBtn.translatesAutoresizingMaskIntoConstraints = false
            leftSlot.addSubview(bioBtn)
            NSLayoutConstraint.activate([
                bioBtn.topAnchor.constraint(equalTo: leftSlot.topAnchor),
                bioBtn.bottomAnchor.constraint(equalTo: leftSlot.bottomAnchor),
                bioBtn.leadingAnchor.constraint(equalTo: leftSlot.leadingAnchor),
                bioBtn.trailingAnchor.constraint(equalTo: leftSlot.trailingAnchor)
            ])
            leftBioKey = bioBtn

            let corner = UIButton(type: .system)
            corner.translatesAutoresizingMaskIntoConstraints = false
            corner.setImage(UIImage(systemName: biometricSymbolName(),
                                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .medium)), for: .normal)
            corner.tintColor = .label
            corner.accessibilityLabel = "Déverrouiller avec Face ID ou Touch ID"
            corner.addTarget(self, action: #selector(onCornerBioTap), for: .touchUpInside)
            corner.isHidden = true
            view.addSubview(corner)
            NSLayoutConstraint.activate([
                corner.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
                corner.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
                corner.widthAnchor.constraint(equalToConstant: 44),
                corner.heightAnchor.constraint(equalToConstant: 44)
            ])
            cornerBioButton = corner
        }
        let okKey = KeypadButton(title: nil, symbol: "checkmark", isPlain: false)
        okKey.accessibilityLabel = "Valider le code"
        okKey.onTap = { [weak self] in self?.onValidateTap() }
        okKey.isHidden = true
        okKey.translatesAutoresizingMaskIntoConstraints = false
        roundButtons.append(okKey)
        leftSlot.addSubview(okKey)
        NSLayoutConstraint.activate([
            okKey.topAnchor.constraint(equalTo: leftSlot.topAnchor),
            okKey.bottomAnchor.constraint(equalTo: leftSlot.bottomAnchor),
            okKey.leadingAnchor.constraint(equalTo: leftSlot.leadingAnchor),
            okKey.trailingAnchor.constraint(equalTo: leftSlot.trailingAnchor)
        ])
        validateKey = okKey
        bottomRow.addArrangedSubview(leftSlot)

        let zeroBtn = makeDigitButton("0")
        bottomRow.addArrangedSubview(zeroBtn)

        let delBtn = KeypadButton(title: nil, symbol: "delete.left", isPlain: true)
        delBtn.accessibilityLabel = "Effacer le dernier chiffre"
        delBtn.onTap = { [weak self] in self?.handleDelete() }
        roundButtons.append(delBtn)
        bottomRow.addArrangedSubview(delBtn)

        keypadStack.addArrangedSubview(bottomRow)

        view.addSubview(iconContainer)
        view.addSubview(titleLabel)
        view.addSubview(subtitleLabel)
        view.addSubview(dotsStack)
        view.addSubview(hintLabel)
        view.addSubview(keypadStack)

        let firstBtn = roundButtons.first!
        NSLayoutConstraint.activate([
            iconContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: flowMode == .unlock ? 36 : 12),
            iconContainer.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            iconContainer.widthAnchor.constraint(equalToConstant: 56),
            iconContainer.heightAnchor.constraint(equalToConstant: 56),

            iconView.centerXAnchor.constraint(equalTo: iconContainer.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconContainer.centerYAnchor),

            titleLabel.topAnchor.constraint(equalTo: iconContainer.bottomAnchor, constant: 14),
            titleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            titleLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            subtitleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            subtitleLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),

            dotsStack.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 22),
            dotsStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            dotsStack.heightAnchor.constraint(equalToConstant: 20),

            hintLabel.topAnchor.constraint(equalTo: dotsStack.bottomAnchor, constant: 12),
            hintLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            hintLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),

            keypadStack.topAnchor.constraint(greaterThanOrEqualTo: hintLabel.bottomAnchor, constant: 16),
            keypadStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            keypadStack.widthAnchor.constraint(equalToConstant: 274),
            keypadStack.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),

            firstBtn.heightAnchor.constraint(equalTo: firstBtn.widthAnchor)
        ])
    }

    @objc private func onCornerBioTap() { promptBiometricsIfAvailable() }

    private func makeDigitButton(_ digit: String) -> KeypadButton {
        let btn = KeypadButton(title: digit, symbol: nil, isPlain: false)
        btn.accessibilityLabel = "Chiffre \(digit)"
        btn.onTap = { [weak self] in self?.handleDigit(digit) }
        roundButtons.append(btn)
        return btn
    }

    // MARK: - Stage & Dots Rendering

    private func updatePromptsForCurrentStage(animated: Bool) {
        let applyText: () -> Void = {
            let manual = self.needsManualValidation
            switch (self.flowMode, self.stage) {
            case (.unlock, _):
                self.titleLabel.text = "Code d'accès"
                self.subtitleLabel.text = manual
                    ? "Saisissez votre code puis touchez ✓."
                    : "Saisissez votre code pour ouvrir l'application."
                self.hintLabel.text = nil
            case (_, .verifyCurrent):
                self.titleLabel.text = "Code actuel"
                let base = self.flowMode == .verifyToDisable
                    ? "Confirmez votre code actuel pour désactiver le verrouillage."
                    : "Saisissez d'abord votre code actuel."
                self.subtitleLabel.text = manual ? base + " Touchez ✓ pour valider." : base
                self.hintLabel.text = nil
            case (_, .enterFirst):
                self.titleLabel.text = "Choisir un code"
                if self.lengthChoice == .custom {
                    self.subtitleLabel.text = "Longueur libre : de \(PasscodeLengthChoice.customMin) à \(PasscodeLengthChoice.customMax) chiffres, puis touchez ✓. À l'ouverture, il faudra aussi toucher ✓."
                } else {
                    self.subtitleLabel.text = "Saisissez un code de \(self.lengthChoice.rawValue) chiffres. Il sera validé automatiquement."
                }
                self.hintLabel.text = "Si un mauvais code est saisi à l'ouverture, une Calculatrice Apple s'ouvrira : tapez alors votre vrai code suivi de « = »."
            case (_, .confirmFirst(let first)):
                self.titleLabel.text = "Confirmer le code"
                self.subtitleLabel.text = manual
                    ? "Saisissez à nouveau votre code puis touchez ✓."
                    : "Saisissez à nouveau vos \(first.count) chiffres."
                self.hintLabel.text = "Dans la Calculatrice leurre, tapez ce code puis « = » pour déverrouiller."
            }
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: view, duration: 0.2, options: .transitionCrossDissolve, animations: applyText)
        } else {
            applyText()
        }
        updateRightBarButtonVisibility()
    }

    private func refreshDots() {
        dotsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let accent = ThemeManager.shared.accentColor

        let totalDots: Int
        switch (flowMode, stage) {
        case (.unlock, _), (_, .verifyCurrent):
            // Longueur libre : on n'affiche que les chiffres tapés (la longueur reste secrète).
            totalDots = needsManualValidation ? max(1, digits.count) : targetUnlockLength
        case (_, .enterFirst):
            totalDots = lengthChoice == .custom ? max(PasscodeLengthChoice.customMin, digits.count) : lengthChoice.rawValue
        case (_, .confirmFirst(let first)):
            totalDots = first.count
        }

        // Codes longs : points plus petits et plus serrés (tient sur un iPhone 6).
        let size: CGFloat = totalDots > 8 ? 10 : 14
        dotsStack.spacing = totalDots > 8 ? 7 : 14
        for idx in 0..<totalDots {
            let filled = idx < digits.count
            let dot = UIView()
            dot.translatesAutoresizingMaskIntoConstraints = false
            dot.layer.cornerRadius = size / 2
            dot.backgroundColor = filled ? accent : .clear
            dot.layer.borderWidth = 1.8
            dot.layer.borderColor = (filled ? accent : UIColor.tertiaryLabel).cgColor
            NSLayoutConstraint.activate([
                dot.widthAnchor.constraint(equalToConstant: size),
                dot.heightAnchor.constraint(equalToConstant: size)
            ])
            dotsStack.addArrangedSubview(dot)
        }
        dotsStack.isAccessibilityElement = true
        dotsStack.accessibilityLabel = "Saisie du code"
        dotsStack.accessibilityValue = "\(digits.count) sur \(totalDots) chiffres saisis"
    }

    // MARK: - Input Handling

    private func handleDigit(_ d: String) {
        guard !isAnimatingResult else { return }
        ThemeManager.shared.haptic(.light)
        let manual = needsManualValidation
        let maxAllowed: Int
        switch (flowMode, stage) {
        case (.unlock, _), (_, .verifyCurrent):
            maxAllowed = manual ? PasscodeLengthChoice.customMax : targetUnlockLength
        case (_, .enterFirst):
            maxAllowed = lengthChoice == .custom ? PasscodeLengthChoice.customMax : lengthChoice.rawValue
        case (_, .confirmFirst(let first)):
            maxAllowed = first.count
        }

        guard digits.count < maxAllowed else { return }
        digits.append(d)
        refreshDots()
        updateRightBarButtonVisibility()

        // Longueur libre : jamais de validation automatique (touche ✓).
        guard !manual else { return }
        switch (flowMode, stage) {
        case (.unlock, _):
            if digits.count == targetUnlockLength {
                evaluateUnlockAttempt()
            }
        case (_, .verifyCurrent):
            if digits.count == targetUnlockLength {
                evaluateCurrentPasscodeVerification()
            }
        case (_, .enterFirst):
            // Préréglage 4 / 6 / 8 : on passe à la confirmation dès le dernier chiffre.
            if digits.count == lengthChoice.rawValue {
                scheduleAutoAdvance()
            }
        case (_, .confirmFirst(let first)):
            if digits.count == first.count {
                scheduleAutoAdvance()
            }
        }
    }

    /// Laisse le dernier point se remplir avant de passer à l'étape suivante.
    private func scheduleAutoAdvance() {
        autoAdvanceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.onNextStepTap() }
        autoAdvanceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    private func handleDelete() {
        guard !isAnimatingResult, !digits.isEmpty else { return }
        ThemeManager.shared.haptic(.light)
        autoAdvanceWork?.cancel()
        digits.removeLast()
        refreshDots()
        updateRightBarButtonVisibility()
    }

    private func evaluateUnlockAttempt() {
        let entered = digits
        if AppSettings.shared.verifyPasscode(entered) {
            ThemeManager.shared.notificationHaptic(.success)
            // V4610 : les billes s'enroulent en anneau, la coche se dessine, puis l'app s'ouvre.
            curlDotsIntoRingThenValidate { [weak self] in
                self?.onUnlockSuccess?()
            }
        } else {
            // V4610 : mauvais code -> les billes se tendent puis sont éjectées de l'écran,
            // et la calculatrice-leurre prend la main (comportement inchangé).
            ThemeManager.shared.notificationHaptic(.error)
            digits = ""
            flingDotsOffScreen { [weak self] in
                self?.onWrongCodeOpenCalculator?()
            }
        }
    }

    // MARK: - V4610 Animations de résultat (mot de passe « lance-pierre »)

    /// Copie les billes en surcouche (view coords) et masque la pile : elles deviennent libres.
    private func snapshotDotsAsFreeViews() -> [UIView] {
        var copies: [UIView] = []
        for case let dot as UIView in dotsStack.arrangedSubviews {
            let frame = dotsStack.convert(dot.frame, to: view)
            let copy = UIView(frame: frame)
            copy.layer.cornerRadius = dot.layer.cornerRadius
            copy.backgroundColor = dot.backgroundColor ?? .clear
            copy.layer.borderWidth = dot.layer.borderWidth
            copy.layer.borderColor = dot.layer.borderColor
            view.addSubview(copy)
            copies.append(copy)
        }
        dotsStack.alpha = 0
        return copies
    }

    /// Mauvais code : tension en arrière (lance-pierre) puis éjection des billes hors de l'écran.
    private func flingDotsOffScreen(completion: @escaping () -> Void) {
        isAnimatingResult = true
        let finish = { [weak self] in
            self?.dotsStack.alpha = 1
            self?.refreshDots()
            self?.isAnimatingResult = false
            completion()
        }
        guard !UIAccessibility.isReduceMotionEnabled else { finish(); return }
        view.layoutIfNeeded()
        let copies = snapshotDotsAsFreeViews()
        let original = copies.map { $0.frame }
        let width = view.bounds.width

        // 1) La rangée se tend en arrière.
        UIView.animate(withDuration: 0.26, delay: 0, options: [.curveEaseOut], animations: {
            for (i, copy) in copies.enumerated() {
                copy.frame = original[i].offsetBy(dx: -34 - CGFloat(i) * 3, dy: 1.5)
                copy.transform = CGAffineTransform(scaleX: 0.92, y: 1.06)
            }
        }, completion: { _ in
            // 2) Relâchement : chaque bille est éjectée, accélère et tournoie hors de l'écran.
            for (i, copy) in copies.enumerated() {
                let start = original[i]
                let midX = start.midX + 64
                let midY = start.midY - CGFloat.random(in: 18...34)
                let exitY = start.midY + CGFloat.random(in: 26...130)
                let spin = CGFloat.random(in: 3.0...6.5) * (Bool.random() ? 1 : -1)
                UIView.animateKeyframes(withDuration: 0.58, delay: Double(i) * 0.028, options: [.calculationModeCubic], animations: {
                    UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 0.32) {
                        copy.center = CGPoint(x: midX, y: midY)
                    }
                    UIView.addKeyframe(withRelativeStartTime: 0.28, relativeDuration: 0.72) {
                        copy.center = CGPoint(x: width + 90, y: exitY)
                        copy.transform = CGAffineTransform(rotationAngle: spin).scaledBy(x: 0.72, y: 0.72)
                        copy.alpha = 0
                    }
                })
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.72, execute: finish)
        })
    }

    /// Bon code : les billes s'enroulent en anneau, l'anneau se trace, la coche se dessine.
    private func curlDotsIntoRingThenValidate(completion: @escaping () -> Void) {
        isAnimatingResult = true
        guard !UIAccessibility.isReduceMotionEnabled else {
            isAnimatingResult = false
            completion()
            return
        }
        view.layoutIfNeeded()
        let copies = snapshotDotsAsFreeViews()
        let original = copies.map { $0.frame }
        guard let first = original.first, let last = original.last else {
            isAnimatingResult = false
            completion()
            return
        }
        let center = CGPoint(x: (first.midX + last.midX) / 2, y: (first.midY + last.midY) / 2)
        let radius: CGFloat = 34
        let accent = ThemeManager.shared.accentColor
        let count = max(copies.count, 1)

        // 1) Chaque bille glisse vers sa place sur le cercle (départ en haut, sens horaire).
        for (i, copy) in copies.enumerated() {
            let angle = -CGFloat.pi / 2 + CGFloat(i) * (2 * CGFloat.pi / CGFloat(count))
            let target = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
            UIView.animate(withDuration: 0.46, delay: Double(i) * 0.05, options: [.curveEaseInOut], animations: {
                copy.center = target
                copy.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
            })
        }

        // 2) L'anneau se trace autour du cercle.
        let ringRadius = radius + 15
        let ring = CAShapeLayer()
        ring.path = UIBezierPath(ovalIn: CGRect(x: center.x - ringRadius, y: center.y - ringRadius,
                                                width: ringRadius * 2, height: ringRadius * 2)).cgPath
        ring.strokeColor = accent.cgColor
        ring.fillColor = UIColor.clear.cgColor
        ring.lineWidth = 3
        ring.lineCap = .round
        ring.strokeEnd = 0
        view.layer.addSublayer(ring)
        let ringAnim = CABasicAnimation(keyPath: "strokeEnd")
        ringAnim.fromValue = 0
        ringAnim.toValue = 1
        ringAnim.duration = 0.38
        ringAnim.fillMode = .forwards
        ringAnim.isRemovedOnCompletion = false

        // 3) La coche de validation se dessine au centre.
        let check = CAShapeLayer()
        let checkPath = UIBezierPath()
        checkPath.move(to: CGPoint(x: center.x - 15, y: center.y + 1))
        checkPath.addLine(to: CGPoint(x: center.x - 4, y: center.y + 12))
        checkPath.addLine(to: CGPoint(x: center.x + 17, y: center.y - 12))
        check.path = checkPath.cgPath
        check.strokeColor = UIColor.systemGreen.cgColor
        check.fillColor = UIColor.clear.cgColor
        check.lineWidth = 4
        check.lineCap = .round
        check.lineJoin = .round
        check.strokeEnd = 0
        view.layer.addSublayer(check)
        let checkAnim = CABasicAnimation(keyPath: "strokeEnd")
        checkAnim.fromValue = 0
        checkAnim.toValue = 1
        checkAnim.duration = 0.26
        checkAnim.fillMode = .forwards
        checkAnim.isRemovedOnCompletion = false

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            CATransaction.begin()
            CATransaction.setCompletionBlock {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) { completion() }
            }
            ring.add(ringAnim, forKey: "draw")
            check.add(checkAnim, forKey: "draw")
            CATransaction.commit()
        }
        // Les calques disparaissent avec l'écran au déverrouillage : pas de nettoyage nécessaire.
    }

    private func evaluateCurrentPasscodeVerification() {
        if AppSettings.shared.verifyPasscode(digits) {
            ThemeManager.shared.notificationHaptic(.success)
            digits = ""
            if flowMode == .verifyToDisable {
                AppSettings.shared.clearPasscode()
                onSetupCompleted?(nil)
                dismiss(animated: true)
            } else {
                stage = .enterFirst
                updatePromptsForCurrentStage(animated: true)
                refreshDots()
            }
        } else {
            ThemeManager.shared.notificationHaptic(.error)
            shakeDotsAndReset(errorSubtitle: "Code incorrect. Réessayez.")
        }
    }

    @objc private func onNextStepTap() {
        switch stage {
        case .verifyCurrent:
            break
        case .enterFirst:
            let valid = lengthChoice == .custom
                ? (PasscodeLengthChoice.customMin...PasscodeLengthChoice.customMax).contains(digits.count)
                : digits.count == lengthChoice.rawValue
            guard valid else { return }
            ThemeManager.shared.haptic(.light)
            let chosen = digits
            digits = ""
            stage = .confirmFirst(chosen)
            updatePromptsForCurrentStage(animated: true)
            refreshDots()
        case .confirmFirst(let first):
            if digits == first {
                ThemeManager.shared.notificationHaptic(.success)
                AppSettings.shared.setPasscode(first)
                PasscodeLengthChoice.storedNeedsValidation = (lengthChoice == .custom)
                onSetupCompleted?(first)
                dismiss(animated: true)
            } else {
                ThemeManager.shared.notificationHaptic(.error)
                stage = .enterFirst
                shakeDotsAndReset(errorSubtitle: "Les deux codes ne correspondent pas. Recommencez.")
                updateRightBarButtonVisibility()
            }
        }
    }

    @objc private func onCancelTap() {
        ThemeManager.shared.haptic()
        dismiss(animated: true)
    }

    private func shakeDotsAndReset(errorSubtitle: String) {
        subtitleLabel.text = errorSubtitle
        subtitleLabel.textColor = .systemRed
        if !UIAccessibility.isReduceMotionEnabled {
            let anim = CAKeyframeAnimation(keyPath: "transform.translation.x")
            anim.timingFunction = CAMediaTimingFunction(name: .linear)
            anim.duration = 0.36
            anim.values = [-12, 12, -9, 9, -5, 5, 0]
            dotsStack.layer.add(anim, forKey: "shake")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { [weak self] in
            guard let self = self else { return }
            self.digits = ""
            self.subtitleLabel.textColor = .secondaryLabel
            self.refreshDots()
        }
    }

    // MARK: - Optional Biometrics (Face ID / Touch ID)

    private func canEvaluateBiometrics() -> Bool {
        let ctx = LAContext()
        var err: NSError?
        return ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
    }

    private func biometricSymbolName() -> String {
        let ctx = LAContext()
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return ctx.biometryType == .faceID ? "faceid" : "touchid"
    }

    private func promptBiometricsIfAvailable() {
        let ctx = LAContext()
        ctx.localizedFallbackTitle = ""
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err) else { return }
        ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                           localizedReason: "Déverrouiller l'application") { [weak self] ok, _ in
            guard ok else { return }
            DispatchQueue.main.async {
                ThemeManager.shared.notificationHaptic(.success)
                self?.onUnlockSuccess?()
            }
        }
    }

    // MARK: - Circular Tactile Numpad Button

    private final class KeypadButton: UIControl {
        var onTap: (() -> Void)?
        private let isPlain: Bool
        private let label = UILabel()
        private let icon = UIImageView()

        init(title: String?, symbol: String?, isPlain: Bool) {
            self.isPlain = isPlain
            super.init(frame: .zero)
            isAccessibilityElement = true
            accessibilityTraits = .button
            backgroundColor = isPlain ? .clear : .secondarySystemGroupedBackground
            clipsToBounds = true

            if let symbol = symbol {
                let cfg = UIImage.SymbolConfiguration(pointSize: 23, weight: .medium)
                icon.image = UIImage(systemName: symbol, withConfiguration: cfg)
                icon.tintColor = .label
                icon.translatesAutoresizingMaskIntoConstraints = false
                addSubview(icon)
                NSLayoutConstraint.activate([
                    icon.centerXAnchor.constraint(equalTo: centerXAnchor),
                    icon.centerYAnchor.constraint(equalTo: centerYAnchor)
                ])
            } else {
                label.text = title
                label.font = .monospacedDigitSystemFont(ofSize: 30, weight: .regular)
                label.textColor = .label
                label.translatesAutoresizingMaskIntoConstraints = false
                addSubview(label)
                NSLayoutConstraint.activate([
                    label.centerXAnchor.constraint(equalTo: centerXAnchor),
                    label.centerYAnchor.constraint(equalTo: centerYAnchor)
                ])
            }

            addTarget(self, action: #selector(down), for: [.touchDown, .touchDragEnter])
            addTarget(self, action: #selector(up), for: .touchUpInside)
            addTarget(self, action: #selector(cancel), for: [.touchDragExit, .touchCancel])
        }

        required init?(coder: NSCoder) { fatalError() }

        override var bounds: CGRect {
            didSet {
                if bounds.size != oldValue.size {
                    updateCornerShape()
                }
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            updateCornerShape()
        }

        func updateCornerShape() {
            let diameter = min(bounds.width, bounds.height)
            guard diameter > 0 else { return }
            layer.cornerRadius = diameter * 0.5
            layer.cornerCurve = .circular
        }

        @objc private func down() {
            backgroundColor = isPlain ? UIColor.tertiarySystemFill : UIColor.systemFill
        }

        @objc private func up() {
            onTap?()
            restore()
        }

        @objc private func cancel() {
            restore()
        }

        private func restore() {
            let d = UIAccessibility.isReduceMotionEnabled ? 0.0 : 0.16
            UIView.animate(withDuration: d) {
                self.backgroundColor = self.isPlain ? .clear : .secondarySystemGroupedBackground
            }
        }
    }
}
