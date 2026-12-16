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

        // V468 : démarrage classique éprouvé (hôte standard comme LiveContainer/Note's).
        // L'écran de première configuration voyage dans la FENÊTRE DE VERROUILLAGE
        // (AppLockManager) — le chemin d'affichage le plus fiable — au lieu d'un swap
        // de racine au moment de la connexion de scène.
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = TabBarController()
        self.window = window
        window.makeKeyAndVisible()

        ThemeManager.shared.apply()
        AppLockManager.shared.attach(scene: windowScene, mainWindow: window)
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
