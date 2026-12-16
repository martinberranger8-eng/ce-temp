//
//  SceneDelegate_V36.swift
//  calcul'ette
//
//  V36: Scene delegate — initializes main TabBarController, applies ThemeManager,
//  and hooks `AppLockManager` into every launch & foreground/background transition.
//

import UIKit

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var hostScene: UIWindowScene?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let windowScene = (scene as? UIWindowScene) else { return }
        hostScene = windowScene

        let window = UIWindow(windowScene: windowScene)
        self.window = window

        // V465/V467 : première configuration — l'écran de configuration EST la racine de la
        // fenêtre (aucune présentation modale pendant willConnectTo : sur iOS 15 la vue
        // présentée trop tôt peut s'afficher vide = écran noir).
        // Le 1er démarrage se détermine UNIQUEMENT par le flag UserDefaults (effacé à chaque
        // désinstallation) — JAMAIS par le code du Keychain, qui survit à la désinstallation
        // (iOS standard comme LiveContainer) et faisait sauter l'écran à tort.
        let isFirstRun = !AppSettings.shared.isSetupCompleted
        if isFirstRun {
            let setup = FirstRunSetupViewController()
            setup.onFinish = { [weak self] in self?.installMainInterface() }
            window.rootViewController = setup
        } else {
            window.rootViewController = TabBarController()
        }
        window.makeKeyAndVisible()

        ThemeManager.shared.apply()

        // Le verrouillage / le leurre ne s'attachent qu'une fois la configuration terminée.
        if !isFirstRun {
            AppLockManager.shared.attach(scene: windowScene, mainWindow: window)
        }
    }

    /// V465 : installe l'interface principale à la fin de la première configuration
    /// puis attache le verrouillage (le leurre s'affiche si le mode incognito est actif).
    func installMainInterface() {
        guard let window, let scene = hostScene else { return }
        window.rootViewController = TabBarController()
        ThemeManager.shared.apply()
        AppLockManager.shared.attach(scene: scene, mainWindow: window)
    }

    func sceneDidDisconnect(_ scene: UIScene) {}

    func sceneDidBecomeActive(_ scene: UIScene) {
        AppLockManager.shared.handleDidBecomeActive()
    }

    func sceneWillResignActive(_ scene: UIScene) {
        AppLockManager.shared.handleWillResignActive()
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        AppLockManager.shared.handleWillEnterForeground()
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        AppLockManager.shared.handleDidEnterBackground()
    }
}
