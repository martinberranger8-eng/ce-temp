//
//  UpdateService.swift
//  calcul'ette
//
//  4.6.0 — Mises à jour de l'app depuis la source officielle :
//    - Vérification à chaque démarrage (notification si une version plus récente existe).
//    - Section Réglages : « Vérifier les mises à jour » + « Télécharger la dernière version ».
//    - L'IPA téléchargée (NON chiffrée) est enregistrée dans
//      Fichiers › calcul'ette › Mises à jour / calcul-ette-derniere.ipa
//      et REMPLACÉE à chaque nouveau téléchargement.
//    - « Partager l'IPA » : feuille de partage iOS (SideStore / LiveContainer / TrollStore /
//      autre appareil).
//    - Si l'app tourne DANS LiveContainer ou Note's : option « Tuer l'app » pour aller
//      installer la nouvelle IPA depuis la page de Sources de l'hôte.
//

import Foundation
import UIKit

extension Notification.Name {
    static let didUpdateDownloadedIPA = Notification.Name("didUpdateDownloadedIPA_V46")
}

final class UpdateService: NSObject {

    // MARK: - Types

    enum HostKind {
        case standalone
        case liveContainer
        case notes

        var label: String {
            switch self {
            case .standalone: return "iOS"
            case .liveContainer: return "LiveContainer"
            case .notes: return "Note's"
            }
        }
    }

    struct LatestInfo {
        let version: String
        let buildVersion: String
        let date: String
        let downloadURL: URL
        let size: Int64
        let minOSVersion: String
    }

    enum CheckResult {
        case updateAvailable(LatestInfo)
        case upToDate(LatestInfo)
        case failure(String)
    }

    // MARK: - État

    static let shared = UpdateService()
    private static let ipaFileName = "calcul-ette-derniere.ipa"

    // 4.6.2 — l'adresse de la source de mises à jour est MODIFIABLE dans Réglages ›
    // Mise à jour de l'app › « Adresse de la source » : la distribution migre sur le
    // serveur de l'éditeur, il suffit d'y coller l'URL du apps.json de cette source.
    static let sourceURLKey = "updateSourceURL_V462"
    public static let defaultSourceURL = "https://anonymousdev-1.github.io/source/apps.json"

    static var sourceURL: String {
        get {
            let stored = UserDefaults.standard.string(forKey: sourceURLKey) ?? ""
            return stored.isEmpty ? defaultSourceURL : stored
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == defaultSourceURL {
                UserDefaults.standard.removeObject(forKey: sourceURLKey)
            } else {
                UserDefaults.standard.set(trimmed, forKey: sourceURLKey)
            }
        }
    }

    private(set) var latest: LatestInfo?
    private(set) var lastCheckDate: Date?
    private(set) var lastError: String?
    private(set) var isChecking = false
    private(set) var isDownloading = false
    private(set) var downloadPercent = 0
    private var launchPromptShown = false
    private var downloadSession: URLSession?
    private var downloadDelegate: IPADownloadSession?

    /// La source a-t-elle été personnalisée (URL de l'éditeur) ?
    var isSourceCustom: Bool {
        UserDefaults.standard.string(forKey: Self.sourceURLKey)?.isEmpty == false
    }

    /// La version la plus récente de la source est-elle plus récente que l'app ?
    var isUpdateAvailable: Bool {
        guard let latest = latest else { return false }
        return Self.isNewer(latestVersion: latest.version, latestBuild: latest.buildVersion)
    }

    // MARK: - Infos de l'app installée

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
    static var currentBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    }

    /// L'app tourne-t-elle DANS LiveContainer ou Note's ? (chemins + classes + conteneur redirigé)
    static let hostKind: HostKind = {
        let bundlePath = Bundle.main.bundleURL.path
        if bundlePath.contains("Note-s") || bundlePath.contains("Note's") { return .notes }
        if bundlePath.contains("LiveContainer") { return .liveContainer }
        if NSClassFromString("LCManager") != nil
            || NSClassFromString("LiveContainer.LCManager") != nil
            || NSClassFromString("LCMainTabController") != nil {
            return .liveContainer
        }
        // LiveContainer redirige le conteneur de l'invité sous Documents/Data/Application/<UUID>.
        if NSHomeDirectory().contains("/Documents/Data/Application/") { return .liveContainer }
        return .standalone
    }()

    // MARK: - Fichier IPA téléchargé

    static var updateFolder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = docs.appendingPathComponent("Mises à jour", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var ipaFileURL: URL? {
        let url = Self.updateFolder.appendingPathComponent(Self.ipaFileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    var ipaFileSize: Int64 {
        guard let url = ipaFileURL else { return 0 }
        return (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
    }

    // MARK: - Comparaison de versions

    static func isNewer(latestVersion: String, latestBuild: String) -> Bool {
        // Le numéro de build (61, 62…) est la référence absolue ; sinon comparaison sémantique.
        if let lb = Int(latestBuild.trimmingCharacters(in: .whitespaces)),
           let cb = Int(currentBuild.trimmingCharacters(in: .whitespaces)),
           lb != cb {
            return lb > cb
        }
        return semanticCompare(latestVersion, currentVersion) > 0
    }

    private static func semanticCompare(_ a: String, _ b: String) -> Int {
        let pa = a.split(separator: ".").map { Int($0.prefix(while: { $0.isNumber })) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0.prefix(while: { $0.isNumber })) ?? 0 }
        let n = max(pa.count, pb.count)
        for i in 0 ..< n {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    // MARK: - Textes pour la section Réglages

    var checkStatusText: String {
        if isChecking { return "Vérification en cours…" }
        if isUpdateAvailable, let l = latest {
            return "Nouvelle version : \(l.version) (\(l.buildVersion)) — touchez « Télécharger »"
        }
        if let l = latest, lastError == nil { return "À jour ✓ · dernière version : \(l.version) (\(l.buildVersion))" }
        if let err = lastError { return "Dernière vérification : échec (\(err))" }
        return "La source est vérifiée à chaque démarrage"
    }

    var downloadRowText: String {
        if isDownloading { return "Téléchargement… \(downloadPercent) %" }
        if isUpdateAvailable, let l = latest {
            return "Nouvelle IPA \(l.version) prête — enregistrée dans Fichiers › calcul'ette › Mises à jour"
        }
        return "Télécharge l'IPA sans vérifier (2ᵉ instance, partage) · remplacée à chaque version"
    }

    // MARK: - Vérification

    /// Appelée à CHAQUE démarrage (AppDelegate) : bannière / alerte si une version plus récente existe.
    func checkOnLaunch() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            self?.checkForUpdates { [weak self] result in
                guard let self = self else { return }
                if case .updateAvailable(let info) = result {
                    self.presentLaunchPrompt(info: info)
                }
            }
        }
    }

    func checkForUpdates(completion: @escaping (CheckResult) -> Void) {
        guard !isChecking else { return }
        isChecking = true
        DispatchQueue.main.async { NotificationCenter.default.post(name: .didUpdateAppSettings, object: nil) }

        guard var comps = URLComponents(string: Self.sourceURL) else {
            self.lastError = "adresse de la source invalide"
            DispatchQueue.main.async { completion(.failure(self.lastError!)) }
            return
        }
        comps.queryItems = [URLQueryItem(name: "t", value: String(Int(Date().timeIntervalSince1970)))]
        var req = URLRequest(url: comps.url!)
        req.timeoutInterval = 15
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("calcul-ette/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { [weak self] data, _, error in
            guard let self = self else { return }
            self.isChecking = false
            defer { DispatchQueue.main.async { NotificationCenter.default.post(name: .didUpdateAppSettings, object: nil) } }

            guard error == nil, let data = data,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let apps = json["apps"] as? [[String: Any]] else {
                self.lastError = error?.localizedDescription ?? "réponse invalide"
                DispatchQueue.main.async { completion(.failure(self.lastError ?? "réponse invalide")) }
                return
            }

            guard let entry = apps.first(where: { ($0["name"] as? String) == "calcul'ette" }),
                  let versions = entry["versions"] as? [[String: Any]],
                  let newest = versions.first,
                  let version = newest["version"] as? String,
                  let buildVersion = newest["buildVersion"] as? String,
                  let urlString = newest["downloadURL"] as? String,
                  let downloadURL = URL(string: urlString) else {
                self.lastError = "entrée calcul'ette introuvable dans la source"
                DispatchQueue.main.async { completion(.failure(self.lastError!)) }
                return
            }

            let info = LatestInfo(
                version: version,
                buildVersion: buildVersion,
                date: (newest["date"] as? String) ?? "",
                downloadURL: downloadURL,
                size: Int64((newest["size"] as? Int) ?? 0),
                minOSVersion: (newest["minOSVersion"] as? String) ?? "15.0"
            )
            self.latest = info
            self.lastCheckDate = Date()
            self.lastError = nil

            DispatchQueue.main.async {
                completion(self.isUpdateAvailable ? .updateAvailable(info) : .upToDate(info))
            }
        }.resume()
    }

    // MARK: - Téléchargement de l'IPA

    /// « Télécharger la dernière version » : télécharge DIRECTEMENT l'IPA la plus récente
    /// de la source, sans exiger de vérification préalable (utile pour une 2ᵉ instance
    /// ou pour récupérer l'IPA). Le fichier remplace toujours le précédent.
    func downloadLatestIPA() {
        guard !isDownloading else {
            TopBannerCenter.shared.show(id: "update-download", style: .info,
                                        title: "Téléchargement déjà en cours…",
                                        message: "\(downloadPercent) %", actions: [], autoHide: 2)
            return
        }
        if let known = latest {
            startDownload(info: known)
        } else {
            // Pas encore de renseignement : une vérification rapide d'abord (une seule fois).
            checkForUpdates { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .updateAvailable(let info), .upToDate(let info):
                    self.startDownload(info: info)
                case .failure(let msg):
                    TopBannerCenter.shared.show(id: "update-fail", style: .warning,
                                                title: "Impossible de trouver l'IPA",
                                                message: msg, actions: [], autoHide: 7)
                }
            }
        }
    }

    private func startDownload(info: LatestInfo) {
        isDownloading = true
        downloadPercent = 0
        TopBannerCenter.shared.show(id: "update-download", style: .info,
                                    title: "Téléchargement de l'IPA \(info.version)…",
                                    message: "0 % · Fichiers › calcul'ette › Mises à jour",
                                    actions: [], autoHide: nil)

        let delegate = IPADownloadSession { [weak self] progress in
            guard let self = self else { return }
            let pct = Int(progress * 100)
            guard pct >= self.downloadPercent + 2 || pct >= 100 else { return }
            self.downloadPercent = pct
            DispatchQueue.main.async {
                TopBannerCenter.shared.show(id: "update-download", style: .info,
                                            title: "Téléchargement de l'IPA \(info.version)…",
                                            message: "\(pct) %", actions: [], autoHide: nil)
            }
        } completion: { [weak self] result in
            guard let self = self else { return }
            self.isDownloading = false
            self.downloadSession?.invalidateAndCancel()
            self.downloadSession = nil
            self.downloadDelegate = nil
            DispatchQueue.main.async {
                TopBannerCenter.shared.dismiss(id: "update-download")
                switch result {
                case .success(let url):
                    NotificationCenter.default.post(name: .didUpdateDownloadedIPA, object: nil)
                    ThemeManager.shared.notificationHaptic(.success)
                    TopBannerCenter.shared.show(id: "update-ok", style: .success,
                                                title: "IPA \(info.version) enregistrée ✓",
                                                message: "Fichiers › calcul'ette › Mises à jour · \(url.lastPathComponent)",
                                                actions: [
                                                    TopBannerCenter.Action(title: "Partager l'IPA") {
                                                        self.presentShareSheet()
                                                    }
                                                ],
                                                autoHide: 9)
                case .failure(let error):
                    ThemeManager.shared.notificationHaptic(.error)
                    TopBannerCenter.shared.show(id: "update-fail", style: .warning,
                                                title: "Échec du téléchargement",
                                                message: error.localizedDescription,
                                                actions: [], autoHide: 8)
                }
            }
        }
        downloadDelegate = delegate
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 120
        cfg.timeoutIntervalForResource = 600
        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        downloadSession = session
        session.downloadTask(with: info.downloadURL).resume()
    }

    // MARK: - Partage

    func presentShareSheet() {
        guard let url = ipaFileURL else {
            TopBannerCenter.shared.show(id: "update-fail", style: .warning,
                                        title: "Aucune IPA téléchargée",
                                        message: "Téléchargez d'abord la dernière version.",
                                        actions: [], autoHide: 5)
            return
        }
        guard let top = Self.topViewController() else { return }
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = top.view
        top.present(activity, animated: true)
    }

    // MARK: - Tuer l'app (mise à jour via Sources, hôte LiveContainer / Note's)

    func killAppForSourcesUpdate() {
        TopBannerCenter.shared.show(id: "update-kill", style: .info,
                                    title: "Fermeture de calcul'ette…",
                                    message: "Rouvrez-la depuis \(Self.hostKind.label) puis installez l'IPA depuis les Sources.",
                                    actions: [], autoHide: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            exit(0) // app sideloadée : sortie volontaire demandée par l'utilisateur
        }
    }

    // MARK: - Notifications au démarrage

    private func presentLaunchPrompt(info: LatestInfo) {
        guard !launchPromptShown else { return }
        let show = { [weak self] in
            guard let self = self, !self.launchPromptShown else { return }
            self.launchPromptShown = true
            self.presentUpdatePrompt(info: info)
        }

        if AppLockManager.shared.isLocked {
            // Ne rien montrer au-dessus du verrou : attendre le déverrouillage.
            var token: NSObjectProtocol?
            token = NotificationCenter.default.addObserver(forName: .didUnlockApp, object: nil, queue: .main) { _ in
                if let t = token { NotificationCenter.default.removeObserver(t) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { show() }
            }
        } else {
            show()
        }
    }

    /// Prompt de mise à jour : dans LiveContainer / Note's → alerte avec les 2 options
    /// (Télécharger l'IPA / Tuer l'app → Sources) + Plus tard ; en standalone → bannière
    /// avec action de téléchargement. Utilisée au démarrage ET par la vérification manuelle.
    func presentUpdatePrompt(info: LatestInfo) {
        let host = Self.hostKind
        if host != .standalone {
            let alert = UIAlertController(
                title: "Mise à jour disponible : \(info.version)",
                message: "Version installée : \(Self.currentVersion) (\(Self.currentBuild)) · vous utilisez calcul'ette dans \(host.label).",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "Télécharger l'IPA", style: .default) { [weak self] _ in
                self?.downloadLatestIPA()
            })
            alert.addAction(UIAlertAction(title: "Tuer l'app → mise à jour via Sources", style: .destructive) { [weak self] _ in
                self?.killAppForSourcesUpdate()
            })
            alert.addAction(UIAlertAction(title: "Plus tard", style: .cancel))
            Self.topViewController()?.present(alert, animated: true)
        } else {
            TopBannerCenter.shared.show(
                id: "update-available",
                style: .info,
                title: "Mise à jour disponible : \(info.version)",
                message: "Version installée : \(Self.currentVersion) (\(Self.currentBuild)). Tout est dans Réglages › Mise à jour de l'app.",
                actions: [
                    TopBannerCenter.Action(title: "Télécharger l'IPA") {
                        TopBannerCenter.shared.dismiss(id: "update-available")
                        self.downloadLatestIPA()
                    }
                ],
                autoHide: nil
            )
        }
    }

    // MARK: - Helpers

    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap { $0.windows }.first { $0.isKeyWindow }
            ?? scenes.flatMap { $0.windows }.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}

// MARK: - Session de téléchargement (progression + remplacement du fichier)

private final class IPADownloadSession: NSObject, URLSessionDownloadDelegate {

    private let onProgress: (Double) -> Void
    private let onCompletion: (Result<URL, Error>) -> Void

    init(onProgress: @escaping (Double) -> Void,
         completion: @escaping (Result<URL, Error>) -> Void) {
        self.onProgress = onProgress
        self.onCompletion = completion
        super.init()
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        let dest = UpdateService.updateFolder.appendingPathComponent("calcul-ette-derniere.ipa")
        try? FileManager.default.removeItem(at: dest) // remplace l'IPA de la version précédente
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            onCompletion(.success(dest))
        } catch {
            onCompletion(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            onCompletion(.failure(error))
        }
    }
}
