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

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let windowScene = (scene as? UIWindowScene) else { return }

        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = TabBarController()
        self.window = window
        window.makeKeyAndVisible()

        ThemeManager.shared.apply()
        AppLockManager.shared.attach(scene: windowScene, mainWindow: window)

        // V464 : première configuration — code d'accès + mode incognito (une seule fois).
        if !AppSettings.shared.hasPasscode && !AppSettings.shared.isSetupCompleted {
            let setup = FirstRunSetupViewController()
            setup.modalPresentationStyle = .overFullScreen
            window.rootViewController?.present(setup, animated: false)
        }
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
