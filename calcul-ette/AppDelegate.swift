//
//  AppDelegate.swift
//  calcul'ette
//
//  V41: + reprise des téléchargements hors ligne en arrière-plan (sessions URLSession background)
//

import UIKit

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        LocalizationSwizzler.installIfNeeded()   // V4.4 : langue de l'interface (locale)
        ThemeManager.shared.apply()
        NetworkStatus.shared.start()
        TorService.shared.startupIfNeeded()   // 4.5.0 : préchauffe Tor dès l'ouverture si le mode est actif
        OfflineDownloadManager.shared.start()
        return true
    }
    
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
    
    func application(_ application: UIApplication, didDiscardSceneSessions sceneSessions: Set<UISceneSession>) {}

    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        OfflineDownloadManager.shared.backgroundCompletionHandlers[identifier] = completionHandler
        OfflineDownloadManager.shared.start()
    }
}