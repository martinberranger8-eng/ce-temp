//
//  AppLockManager_V41.swift  (V41 : + notification didUnlockApp)
//  calcul'ette
//
//  V36: Window-level security & Apple Calculator decoy coordinator:
//    - Presents a dedicated `UIWindow` above the entire app hierarchy so zero
//      frames or modals leak underneath while locked.
//    - Pauses any playing video/audio immediately on lock (`didEngageAppLock`).
//    - Switches seamlessly from Passcode prompt -> Apple Calculator decoy when
//      a wrong code is entered, and unlocks when `realCode + =` is typed in the Calculator.
//    - Applies a native `UIVisualEffectView` privacy blur in the iOS App Switcher.
//

import UIKit

extension Notification.Name {
    /// V41 : publié quand l'utilisateur vient de déverrouiller l'app (code ou Calculatrice).
    static let didUnlockApp = Notification.Name("didUnlockApp_V41")
}

final class AppLockManager {
    static let shared = AppLockManager()

    private weak var hostScene: UIWindowScene?
    private weak var mainAppWindow: UIWindow?
    private var lockWindow: UIWindow?
    /// V466 : gate demandé pendant willConnectTo (fenêtre sans géométrie) — présenté au premier sceneDidBecomeActive.
    private var pendingLaunchGate = false
    private var switcherBlurView: UIVisualEffectView?
    private var backgroundEnteredAt: Date?
    private(set) var isLocked: Bool = false

    private init() {}

    func attach(scene: UIWindowScene, mainWindow: UIWindow) {
        self.hostScene = scene
        self.mainAppWindow = mainWindow
        guard AppSettings.shared.isAppLockEnabled else { return }
        if scene.activationState == .foregroundActive {
            // Scène déjà active (setup terminé, session en cours) : géométrie valide.
            presentLockGate(startInCalculator: AppSettings.shared.directCalculatorStealthMode, animated: false)
        } else {
            // willConnectTo : la fenêtre n'a pas encore de bounds fiables — différer,
            // sinon le contenu se dessine en 0×0 (fenêtre noire vide sur iOS 15).
            pendingLaunchGate = true
        }
    }

    // MARK: - Scene Lifecycle Hooks

    func handleWillResignActive() {
        guard AppSettings.shared.privacyBlurInSwitcher, !isLocked else { return }
        installSwitcherBlur()
    }

    func handleDidBecomeActive() {
        if pendingLaunchGate {
            pendingLaunchGate = false
            if AppSettings.shared.isAppLockEnabled {
                presentLockGate(startInCalculator: AppSettings.shared.directCalculatorStealthMode, animated: false)
            }
        }
        removeSwitcherBlur()
    }

    func handleDidEnterBackground() {
        backgroundEnteredAt = Date()
        if AppSettings.shared.isAppLockEnabled && AppSettings.shared.lockDelay == .immediately {
            // Engage lock right as the app enters background so zero frame flashes on reopen!
            presentLockGate(startInCalculator: AppSettings.shared.directCalculatorStealthMode, animated: false)
        } else if AppSettings.shared.privacyBlurInSwitcher {
            installSwitcherBlur()
        }
    }

    func handleWillEnterForeground() {
        removeSwitcherBlur()
        guard AppSettings.shared.isAppLockEnabled else {
            backgroundEnteredAt = nil
            return
        }
        if isLocked {
            backgroundEnteredAt = nil
            return
        }
        if let bgDate = backgroundEnteredAt {
            let elapsed = Date().timeIntervalSince(bgDate)
            backgroundEnteredAt = nil
            if elapsed >= AppSettings.shared.lockDelay.seconds {
                presentLockGate(startInCalculator: AppSettings.shared.directCalculatorStealthMode, animated: false)
            }
        }
    }

    // MARK: - Manual Actions (from Settings)

    func lockImmediately(startInCalculator: Bool = false) {
        guard AppSettings.shared.isAppLockEnabled else { return }
        presentLockGate(startInCalculator: startInCalculator, animated: true)
    }

    // MARK: - Lock Window Presentation

    private func resolvedScene() -> UIWindowScene? {
        if let s = hostScene { return s }
        return UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first
    }

    private func presentLockGate(startInCalculator: Bool, animated: Bool) {
        guard let scene = resolvedScene() else { return }
        removeSwitcherBlur()

        // Pause any active video/audio player immediately
        NotificationCenter.default.post(name: .didEngageAppLock, object: nil)
        mainAppWindow?.endEditing(true)

        let win: UIWindow
        if let existing = lockWindow {
            win = existing
        } else {
            let created = UIWindow(windowScene: scene)
            created.windowLevel = .alert + 1
            created.backgroundColor = startInCalculator ? .black : .systemBackground
            lockWindow = created
            win = created
        }

        isLocked = true
        let rootVC: UIViewController
        if startInCalculator {
            win.tag = 99_036 // Keep Calculator pure dark regardless of app theme
            win.overrideUserInterfaceStyle = .dark
            rootVC = makeCalculatorController()
        } else {
            win.tag = 0
            let mode = ThemeManager.shared.mode
            win.overrideUserInterfaceStyle = mode == .dark ? .dark : (mode == .light ? .light : .unspecified)
            win.tintColor = ThemeManager.shared.accentColor
            rootVC = makePasscodeUnlockController()
        }
        win.rootViewController = rootVC
        rootVC.loadViewIfNeeded()
        // La fenêtre dimensionne elle-même sa vue racine : on n'épingle le frame
        // que si la fenêtre a déjà une géométrie réelle (sinon 0×0 = écran noir).
        rootVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        if animated && !UIAccessibility.isReduceMotionEnabled {
            win.alpha = 0
            win.makeKeyAndVisible()
            if win.bounds.width > 0 {
                rootVC.view.frame = win.bounds
                rootVC.view.setNeedsLayout()
                rootVC.view.layoutIfNeeded()
            }
            UIView.animate(withDuration: 0.20, delay: 0, options: .curveEaseOut) {
                win.alpha = 1
            }
        } else {
            win.alpha = 1
            win.makeKeyAndVisible()
            if win.bounds.width > 0 {
                rootVC.view.frame = win.bounds
                rootVC.view.setNeedsLayout()
                rootVC.view.layoutIfNeeded()
            }
        }
    }

    private func switchToCalculatorDecoy() {
        guard let win = lockWindow else { return }
        NotificationCenter.default.post(name: .didEngageAppLock, object: nil)
        win.tag = 99_036
        win.overrideUserInterfaceStyle = .dark
        win.backgroundColor = .black
        let calc = makeCalculatorController()
        calc.loadViewIfNeeded()
        calc.view.frame = win.bounds
        calc.view.setNeedsLayout()
        calc.view.layoutIfNeeded()

        let duration = UIAccessibility.isReduceMotionEnabled ? 0.12 : 0.24
        UIView.transition(
            with: win,
            duration: duration,
            options: .transitionCrossDissolve,
            animations: {
                win.rootViewController = calc
                calc.view.frame = win.bounds
                calc.view.layoutIfNeeded()
            }
        )
    }

    private func unlockApp() {
        guard let win = lockWindow else {
            isLocked = false
            NotificationCenter.default.post(name: .didUnlockApp, object: nil)
            return
        }
        isLocked = false
        backgroundEnteredAt = nil
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let duration = reduceMotion ? 0.15 : 0.26

        UIView.animate(withDuration: duration, delay: 0, options: .curveEaseOut, animations: {
            win.alpha = 0
            if !reduceMotion {
                win.transform = CGAffineTransform(scaleX: 1.04, y: 1.04)
            }
        }) { [weak self] _ in
            win.isHidden = true
            win.rootViewController = nil
            win.transform = .identity
            self?.lockWindow = nil
            self?.mainAppWindow?.makeKeyAndVisible()
            ThemeManager.shared.apply()
            NotificationCenter.default.post(name: .didUnlockApp, object: nil)
        }
    }

    private func makePasscodeUnlockController() -> PasscodeEntryViewController_V37 {
        let vc = PasscodeEntryViewController_V37(mode: .unlock)
        vc.onUnlockSuccess = { [weak self] in
            self?.unlockApp()
        }
        vc.onWrongCodeOpenCalculator = { [weak self] in
            self?.switchToCalculatorDecoy()
        }
        return vc
    }

    private func makeCalculatorController() -> AppleCalculatorViewController_V37 {
        let calc = AppleCalculatorViewController_V37()
        calc.isPreviewMode = false
        calc.onSecretUnlock = { [weak self] in
            self?.unlockApp()
        }
        return calc
    }

    // MARK: - iOS App Switcher Privacy Blur

    private func installSwitcherBlur() {
        guard switcherBlurView == nil, let win = mainAppWindow else { return }
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        blur.frame = win.bounds
        blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        blur.isUserInteractionEnabled = false

        let lockImg = UIImageView(image: UIImage(systemName: "eye.slash.fill",
                                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 34, weight: .semibold)))
        lockImg.tintColor = .secondaryLabel
        lockImg.translatesAutoresizingMaskIntoConstraints = false
        blur.contentView.addSubview(lockImg)
        NSLayoutConstraint.activate([
            lockImg.centerXAnchor.constraint(equalTo: blur.contentView.centerXAnchor),
            lockImg.centerYAnchor.constraint(equalTo: blur.contentView.centerYAnchor)
        ])

        win.addSubview(blur)
        switcherBlurView = blur
    }

    private func removeSwitcherBlur() {
        guard let blur = switcherBlurView else { return }
        switcherBlurView = nil
        UIView.animate(withDuration: 0.14, animations: {
            blur.alpha = 0
        }) { _ in
            blur.removeFromSuperview()
        }
    }
}
