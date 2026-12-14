//
//  OfflineDownloads_V43.swift
//  calcul'ette
//
//  V43 (bêta) : moteur de téléchargement INTELLIGENT (natif, sans dépendance) :
//    • coupure réseau / erreur → reprise automatique LÀ OÙ ÇA S'EST ARRÊTÉ
//      (MP4 : `resumeData` sauvegardé sur disque ; HLS : paquet partiel .movpkg réutilisé),
//      nouvelles tentatives espacées (2 s, 4 s, 8 s… max 5 min), attente du réseau ;
//    • lien expiré (403/404/410) → nouveau lien demandé automatiquement ;
//    • une vidéo est lancée → les téléchargements ralentissent (1 seul, priorité basse)
//      ou se mettent en pause selon la qualité de la connexion, puis reprennent ;
//    • en arrière-plan → sessions d'arrière-plan iOS (le téléchargement continue) ;
//    • app fermée de force → traité comme une erreur : reprise à la prochaine ouverture.
//
//  V41 (bêta) : Vidéos hors ligne façon Netflix / YouTube.
//    - `OfflineDownloadManager` : téléchargement complet d'une vidéo sur l'appareil
//        • HLS  → `AVAssetDownloadURLSession` (session d'arrière-plan, .movpkg lisible sans réseau)
//        • MP4  → `URLSession` d'arrière-plan (fichier .mp4)
//      Pause / reprise / annulation, progression en %, taille, miniature locale,
//      restauration des tâches au relancement, exclusion de la sauvegarde iCloud.
//    - `PlaybackPositionStore` : « Reprendre la lecture » + barres de progression
//      sur les miniatures (YouTube) + rangée « Continuer à regarder » (Netflix).
//    - Préférences V41 (qualité des téléchargements = 720p par défaut, etc.)
//

import Foundation
import AVFoundation
import UIKit

extension Notification.Name {
    /// `object` = identifiant de la vidéo concernée (String) ou nil pour un changement global.
    static let didUpdateOfflineDownloads = Notification.Name("didUpdateOfflineDownloads_V41")
    static let didUpdatePlaybackPositions = Notification.Name("didUpdatePlaybackPositions_V41")
}

// MARK: - Préférences V41

extension AppSettings {
    private enum V41Keys {
        static let offlineQuality = "v41.offlineQuality"
        static let warnCellularDownloads = "v41.warnCellularDownloads"
        static let vpnCheckOnLaunch = "v41.vpnCheckOnLaunch"
        static let vpnAlertOnDrop = "v41.vpnAlertOnDrop"
        static let autoResumePlayback = "v41.autoResumePlayback"
        static let offlineBanner = "v41.offlineBanner"
    }

    private func v41Bool(_ key: String, default def: Bool) -> Bool {
        if UserDefaults.standard.object(forKey: key) == nil { return def }
        return UserDefaults.standard.bool(forKey: key)
    }

    private func v41Notify() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .didUpdateAppSettings, object: nil)
        }
    }

    static let offlineQualityOptions: [Int] = [1080, 720, 480, 240]

    /// Qualité des téléchargements hors ligne (hauteur). 720p par défaut.
    var offlineQuality: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: V41Keys.offlineQuality)
            return v > 0 ? v : 720
        }
        set { UserDefaults.standard.set(newValue, forKey: V41Keys.offlineQuality); v41Notify() }
    }

    /// Demander une confirmation avant de télécharger en données mobiles.
    var warnCellularDownloads: Bool {
        get { v41Bool(V41Keys.warnCellularDownloads, default: true) }
        set { UserDefaults.standard.set(newValue, forKey: V41Keys.warnCellularDownloads); v41Notify() }
    }

    /// Vérifier qu'un VPN externe est actif à l'ouverture (alerte après déverrouillage).
    var vpnCheckOnLaunch: Bool {
        get { v41Bool(V41Keys.vpnCheckOnLaunch, default: true) }
        set { UserDefaults.standard.set(newValue, forKey: V41Keys.vpnCheckOnLaunch); v41Notify() }
    }

    /// Prévenir si le VPN externe se coupe pendant l'utilisation.
    var vpnAlertOnDrop: Bool {
        get { v41Bool(V41Keys.vpnAlertOnDrop, default: true) }
        set { UserDefaults.standard.set(newValue, forKey: V41Keys.vpnAlertOnDrop); v41Notify() }
    }

    /// Reprendre automatiquement là où la vidéo a été arrêtée.
    var autoResumePlayback: Bool {
        get { v41Bool(V41Keys.autoResumePlayback, default: true) }
        set { UserDefaults.standard.set(newValue, forKey: V41Keys.autoResumePlayback); v41Notify() }
    }

    /// Bandeau « Vous êtes hors ligne » quand la connexion est perdue.
    var offlineBanner: Bool {
        get { v41Bool(V41Keys.offlineBanner, default: true) }
        set { UserDefaults.standard.set(newValue, forKey: V41Keys.offlineBanner); v41Notify() }
    }
}

// MARK: - Formatage

enum OfflineFormat {
    static func bytes(_ b: Int64) -> String {
        let mb = Double(b) / (1024.0 * 1024.0)
        if mb >= 1024 { return String(format: "%.2f Go", mb / 1024.0).replacingOccurrences(of: ".", with: ",") }
        if mb >= 10 { return String(format: "%.0f Mo", mb) }
        return String(format: "%.1f Mo", max(0, mb)).replacingOccurrences(of: ".", with: ",")
    }

    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let s = Int(seconds.rounded(.down))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    static func percent(_ p: Double) -> String {
        "\(Int((max(0, min(1, p)) * 100).rounded(.down))) %"
    }
}

// MARK: - Reprendre la lecture

final class PlaybackPositionStore {
    static let shared = PlaybackPositionStore()

    struct Entry: Codable {
        var position: Double
        var duration: Double
        var updatedAt: Date
        var fraction: Double { duration > 0 ? max(0, min(1, position / duration)) : 0 }
        var isFinished: Bool { fraction >= 0.95 || (duration - position) < 15 }
    }

    private let key = "v41.playbackPositions"
    private let maxEntries = 500
    private var cache: [String: Entry] = [:]

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) {
            cache = decoded
        }
    }

    func save(videoID: String, position: Double, duration: Double) {
        guard !videoID.isEmpty, position.isFinite, duration.isFinite, duration > 1, position >= 0 else { return }
        if position < 5 && cache[videoID] == nil { return }
        cache[videoID] = Entry(position: position, duration: duration, updatedAt: Date())
        if cache.count > maxEntries {
            let sorted = cache.sorted { $0.value.updatedAt > $1.value.updatedAt }
            cache = Dictionary(uniqueKeysWithValues: sorted.prefix(maxEntries).map { ($0.key, $0.value) })
        }
        persist()
    }

    func entry(for videoID: String) -> Entry? { cache[videoID] }

    /// Fraction 0…1 pour la barre de progression des miniatures (nil = jamais regardée).
    func fraction(for videoID: String) -> Double? {
        guard let e = cache[videoID], e.position >= 5 else { return nil }
        return e.isFinished ? 1.0 : e.fraction
    }

    /// Position de reprise (nil si < 10 s ou vidéo terminée).
    func resumePosition(for videoID: String) -> Double? {
        guard let e = cache[videoID], e.position >= 10, !e.isFinished else { return nil }
        return e.position
    }

    /// Vidéos commencées mais pas terminées, de la plus récente à la plus ancienne.
    func inProgressIDs() -> [String] {
        cache.filter { $0.value.position >= 10 && !$0.value.isFinished }
            .sorted { $0.value.updatedAt > $1.value.updatedAt }
            .map { $0.key }
    }

    func clear(videoID: String) {
        cache.removeValue(forKey: videoID)
        persist()
        notify()
    }

    func clearAll() {
        cache.removeAll()
        persist()
        notify()
    }

    func notify() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .didUpdatePlaybackPositions, object: nil)
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(cache) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

// MARK: - V43.2 : vitesse & temps restant

/// Mesure la vitesse d'un téléchargement et estime le temps restant.
/// Fenêtre glissante de 12 s + lissage, pour un affichage stable (pas de chiffres qui sautent).
final class TransferRateTracker {
    private var samples: [(t: TimeInterval, bytes: Int64, progress: Double)] = []
    private let window: TimeInterval = 12
    private var smoothedBPS: Double?
    private var smoothedPPS: Double?
    private var smoothedETA: Double?
    private(set) var expectedBytes: Int64 = 0
    private(set) var lastSampleAt: TimeInterval = 0
    private(set) var lastBytes: Int64 = 0
    private(set) var lastProgress: Double = 0

    /// `bytes` = octets reçus au total (0 si inconnu), `progress` 0…1, `expected` = taille totale (0 si inconnue).
    func add(bytes: Int64, progress: Double, expected: Int64) {
        let now = ProcessInfo.processInfo.systemUptime
        // Reprise après une pause / coupure, ou compteur remis à zéro → nouvelle mesure.
        if let last = samples.last {
            if bytes < last.bytes || progress + 0.0001 < last.progress {
                reset()
            } else if now - last.t > 20 {
                samples.removeAll()   // long trou : nouvelle fenêtre, on garde l'affichage lissé
            }
        }
        if expected > 0 { expectedBytes = expected }
        samples.append((now, bytes, progress))
        samples.removeAll { now - $0.t > window }
        lastSampleAt = now
        lastBytes = bytes
        lastProgress = progress
        guard let first = samples.first, samples.count >= 2 else { return }
        let span = now - first.t
        guard span >= 1.5 else { return }
        let bps = Double(bytes - first.bytes) / span
        let pps = (progress - first.progress) / span
        if bytes > 0, bps >= 0 { smoothedBPS = smoothedBPS.map { $0 * 0.7 + bps * 0.3 } ?? bps }
        if pps >= 0 { smoothedPPS = smoothedPPS.map { $0 * 0.7 + pps * 0.3 } ?? pps }
        if let eta = rawRemaining {
            smoothedETA = smoothedETA.map { $0 * 0.75 + eta * 0.25 } ?? eta
        }
    }

    func reset() {
        samples.removeAll()
        smoothedBPS = nil
        smoothedPPS = nil
        smoothedETA = nil
    }

    /// Aucune donnée depuis plusieurs secondes (réseau coupé, serveur lent…).
    var isStalled: Bool {
        // V43.4 : iOS livre la progression par à-coups (morceau suivant, segment HLS, chiffrement,
        // passage arrière-plan → premier plan) : on garde la dernière vitesse affichée pendant
        // ces trous et on ne parle d'attente qu'après 25 s sans aucune donnée.
        lastSampleAt > 0 && ProcessInfo.processInfo.systemUptime - lastSampleAt > 25
    }

    var bytesPerSecond: Double? {
        guard !isStalled, let b = smoothedBPS, b > 1 else { return nil }
        return b
    }

    private var rawRemaining: Double? {
        if expectedBytes > 0, lastBytes > 0, let b = smoothedBPS, b > 1 {
            return Double(max(0, expectedBytes - lastBytes)) / b
        }
        if let p = smoothedPPS, p > 0.000_001 {
            return max(0, 1 - lastProgress) / p
        }
        return nil
    }

    var secondsRemaining: Double? {
        guard !isStalled, let eta = smoothedETA, eta.isFinite else { return nil }
        return eta
    }
}

extension OfflineFormat {
    /// « 2,4 Mo/s », « 850 Ko/s ».
    static func speed(_ bps: Double) -> String {
        let kb = bps / 1024.0
        if kb < 1000 { return String(format: "%.0f Ko/s", max(1, kb)) }
        let mb = kb / 1024.0
        if mb < 10 { return String(format: "%.1f Mo/s", mb).replacingOccurrences(of: ".", with: ",") }
        return String(format: "%.0f Mo/s", mb)
    }

    /// « reste 45 s », « reste 3 min 20 s », « reste 14 min », « reste 1 h 05 ».
    static func remaining(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "" }
        let s = max(1, Int(seconds.rounded()))
        if s < 60 {
            let r = s < 10 ? s : (s / 5) * 5
            return "reste \(max(1, r)) s"
        }
        if s < 600 {
            let m = s / 60
            let sec = ((s % 60) / 10) * 10
            return sec == 0 ? "reste \(m) min" : "reste \(m) min \(sec) s"
        }
        if s < 3600 { return "reste \(Int((Double(s) / 60).rounded())) min" }
        let h = s / 3600, m = (s % 3600) / 60
        if h >= 24 { return "reste plus d'un jour" }
        return String(format: "reste %d h %02d", h, m)
    }
}

// MARK: - Modèle d'une vidéo hors ligne

struct OfflineVideo: Codable, Identifiable {
    enum State: String, Codable {
        case preparing, downloading, paused, completed, failed
    }

    let id: String
    var video: Video
    var state: State
    var progress: Double
    var quality: Int
    var kind: String            // "hls" | "mp4"
    var relativePath: String?   // relatif à NSHomeDirectory()
    var bytes: Int64
    var addedAt: Date
    var completedAt: Date?
    var errorMessage: String?
    // V43 : reprise intelligente (champs optionnels → compatibles avec downloads.json V41)
    /// Flux choisi (pour relancer sans refaire la résolution).
    var sourceURL: String?
    var referer: String?
    /// Nombre de tentatives automatiques depuis la dernière réussite.
    var retryCount: Int?
    var nextRetryAt: Date?
    /// HLS : paquet .movpkg partiel (relatif à NSHomeDirectory()).
    var partialPath: String?
    /// État affiché (« Ralenti pendant la lecture », « Nouvel essai dans 8 s »…).
    var note: String?
    // V43.3 : téléchargement multi-connexions (MP4)
    /// Morceaux du fichier (nil = téléchargement classique en une connexion).
    var segments: [OfflineSegment]?
    var totalSize: Int64?
    /// Identifie la série de tâches en cours (ignore les tâches d'une ancienne tentative).
    var segmentGen: String?

    var partialURL: URL? {
        guard let rel = partialPath, !rel.isEmpty else { return nil }
        return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(rel)
    }

    var localURL: URL? {
        guard let rel = relativePath, !rel.isEmpty else { return nil }
        return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(rel)
    }

    var isActive: Bool { state == .preparing || state == .downloading }

    var qualityLabel: String { quality > 0 ? "\(quality)p" : "Auto" }
}

// MARK: - Gestionnaire de téléchargements

final class OfflineDownloadManager: NSObject {
    static let shared = OfflineDownloadManager()

    private static let hlsSessionID = "com.anonymousdev-1.calcul-ette.v41.offline.hls"
    private static let fileSessionID = "com.anonymousdev-1.calcul-ette.v41.offline.mp4"

    /// Accès sur le thread principal uniquement.
    private(set) var entries: [OfflineVideo] = []

    private var assetSession: AVAssetDownloadURLSession!
    private var fileSession: URLSession!
    private var tasks: [String: OfflineTransferHandle] = [:]
    private var cancelledIDs = Set<String>()
    private var lastProgressNotify: [String: Double] = [:]
    private var pendingHLSLocations: [String: URL] = [:]
    private var started = false
    // V43
    private var retryWork: [String: DispatchWorkItem] = [:]
    /// Tâches suspendues par le moteur (lecture en cours, file d'attente) — pas par l'utilisateur.
    private var heldIDs = Set<String>()
    /// HLS relancé depuis un paquet partiel (si ça échoue encore → on repart de zéro).
    private var partialAttemptIDs = Set<String>()
    /// Lien à redemander (expiré).
    private var forceResolveIDs = Set<String>()
    private var lastBytesWritten: [String: Int64] = [:]
    // V43.2 : vitesse & temps restant par téléchargement
    private var rateTrackers: [String: TransferRateTracker] = [:]
    private var lastHLSBytes: [String: Int64] = [:]
    private var rateTimer: Timer?
    private var killedIDs = Set<String>()
    // V43.3 : multi-connexions
    /// Sonde « le serveur accepte-t-il les plages ? » en cours.
    private var probingIDs = Set<String>()
    /// Serveur sans plages pour cette vidéo → une seule connexion.
    private var noSegmentIDs = Set<String>()
    static let maxAutoRetries = 12

    /// Fourni par l'AppDelegate quand iOS relance l'app pour terminer un téléchargement.
    var backgroundCompletionHandlers: [String: () -> Void] = [:]

    let baseDirectory: URL = {
        let fm = FileManager.default
        let support = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        var dir = support.appendingPathComponent("Offline_V41", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: dir.appendingPathComponent("thumbs", isDirectory: true), withIntermediateDirectories: true)
        try? fm.createDirectory(at: dir.appendingPathComponent("videos", isDirectory: true), withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }()

    private var storeURL: URL { baseDirectory.appendingPathComponent("downloads.json") }

    private override init() {
        super.init()
        load()
    }

    /// À appeler au lancement (crée les sessions et récupère les tâches en cours).
    func start() {
        guard !started else { return }
        started = true

        let hlsConfig = URLSessionConfiguration.background(withIdentifier: Self.hlsSessionID)
        hlsConfig.isDiscretionary = false
        hlsConfig.sessionSendsLaunchEvents = true
        assetSession = AVAssetDownloadURLSession(configuration: hlsConfig,
                                                 assetDownloadDelegate: self,
                                                 delegateQueue: .main)

        let fileConfig = URLSessionConfiguration.background(withIdentifier: Self.fileSessionID)
        fileConfig.isDiscretionary = false
        fileConfig.sessionSendsLaunchEvents = true
        fileConfig.httpMaximumConnectionsPerHost = 16   // V43.3 : multi-connexions
        fileSession = URLSession(configuration: fileConfig, delegate: self, delegateQueue: .main)

        DownloadNetworkMonitor.shared.start()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(onPolicyInputChanged), name: .playbackActivityChanged, object: nil)
        nc.addObserver(self, selector: #selector(onNetworkChanged(_:)), name: .downloadNetworkChanged, object: nil)
        nc.addObserver(self, selector: #selector(onPolicyInputChanged), name: UIApplication.didEnterBackgroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(onForeground), name: UIApplication.willEnterForegroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(onWillBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)

        restoreTasks()
        // V43.3 : chiffre ce qui est encore en clair (anciennes versions)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.secureStoredFiles() }
    }

    // MARK: V43.2 — vitesse & temps restant

    /// Vitesse actuelle (octets/s) d'un téléchargement, nil si inconnue ou à l'arrêt.
    func speed(for id: String) -> Double? {
        rateTrackers[id]?.bytesPerSecond
    }

    /// Temps restant estimé (secondes), nil tant que l'estimation n'est pas fiable.
    func timeRemaining(for id: String) -> Double? {
        rateTrackers[id]?.secondsRemaining
    }

    /// Texte prêt à afficher : « 2,4 Mo/s · reste 3 min 20 s », « Calcul du temps restant… »,
    /// « En attente de données… ». nil si le téléchargement n'est pas en cours.
    func transferText(for id: String) -> String? {
        guard let e = entry(for: id), e.state == .downloading else { return nil }
        if let note = e.note, !note.isEmpty, heldIDs.contains(id) { return nil }
        guard let t = rateTrackers[id] else { return "Calcul du temps restant…" }
        if !NetworkStatus.shared.isConnected { return "En attente du réseau…" }
        if t.isStalled { return "Connexion lente, le téléchargement continue…" }
        var parts: [String] = []
        if let b = t.bytesPerSecond { parts.append(OfflineFormat.speed(b)) }
        if let r = t.secondsRemaining { parts.append(OfflineFormat.remaining(r)) }
        if let seg = tasks[id] as? SegmentedTransfer, seg.activeConnections > 1 {
            parts.append("\(seg.activeConnections) connexions")
        }
        if parts.isEmpty { return "Calcul du temps restant…" }
        if t.bytesPerSecond != nil, t.secondsRemaining == nil { parts.append("calcul du temps restant…") }
        return parts.joined(separator: " · ")
    }

    /// Temps restant de tous les téléchargements en cours (le plus long), pour l'en-tête.
    var overallTransferText: String? {
        let ids = entries.filter { $0.state == .downloading }.map { $0.id }
        guard !ids.isEmpty else { return nil }
        let speeds = ids.compactMap { rateTrackers[$0]?.bytesPerSecond }
        let etas = ids.compactMap { rateTrackers[$0]?.secondsRemaining }
        var parts: [String] = []
        if !speeds.isEmpty { parts.append(OfflineFormat.speed(speeds.reduce(0, +))) }
        if let m = etas.max(), etas.count == ids.count { parts.append(OfflineFormat.remaining(m)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    fileprivate func recordTransfer(_ id: String, bytes: Int64, progress: Double, expected: Int64) {
        let t = rateTrackers[id] ?? TransferRateTracker()
        rateTrackers[id] = t
        t.add(bytes: bytes, progress: progress, expected: expected)
        ensureRateTimer()
    }

    fileprivate func clearTransfer(_ id: String) {
        rateTrackers.removeValue(forKey: id)
        lastHLSBytes.removeValue(forKey: id)
    }

    /// Rafraîchit l'affichage chaque seconde pendant les téléchargements (vitesse, temps restant,
    /// « En attente de données » quand plus rien n'arrive).
    private func ensureRateTimer() {
        guard rateTimer == nil else { return }
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let downloading = self.entries.filter { $0.state == .downloading }.map { $0.id }
            for id in self.rateTrackers.keys where !downloading.contains(id) { self.clearTransfer(id) }
            guard !downloading.isEmpty, UIApplication.shared.applicationState != .background else {
                if downloading.isEmpty {
                    self.rateTimer?.invalidate()
                    self.rateTimer = nil
                }
                return
            }
            for id in downloading { self.notify(id) }
        }
        RunLoop.main.add(t, forMode: .common)
        rateTimer = t
    }

    // MARK: Lecture de l'état

    func entry(for id: String) -> OfflineVideo? {
        entries.first { $0.id == id }
    }

    func isDownloaded(_ id: String) -> Bool {
        guard let e = entry(for: id), e.state == .completed, let url = e.localURL else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    func localPlaybackURL(for id: String) -> URL? {
        guard isDownloaded(id) else { return nil }
        return entry(for: id)?.localURL
    }

    var completedEntries: [OfflineVideo] { entries.filter { $0.state == .completed } }
    var activeCount: Int { entries.filter { $0.isActive }.count }
    var totalBytes: Int64 { entries.reduce(0) { $0 + $1.bytes } }

    /// Résumé court pour l'onglet Compte / les Paramètres.
    var summaryText: String {
        let done = completedEntries.count
        var parts: [String] = []
        parts.append(done == 0 ? "Aucune vidéo" : "\(done) vidéo\(done > 1 ? "s" : "")")
        if totalBytes > 0 { parts.append(OfflineFormat.bytes(totalBytes)) }
        let active = entries.filter { $0.isActive }
        if !active.isEmpty {
            let avg = active.reduce(0.0) { $0 + $1.progress } / Double(active.count)
            parts.append("\(active.count) en cours (\(OfflineFormat.percent(avg)))")
        }
        let paused = entries.filter { $0.state == .paused }.count
        if paused > 0 { parts.append("\(paused) en pause") }
        return parts.joined(separator: " · ")
    }

    /// V43.3 : miniature chiffrée, nom opaque.
    func thumbnailURL(for id: String) -> URL {
        baseDirectory.appendingPathComponent("thumbs/\(MediaVault.opaqueName(for: id, tag: "thumb")).dat")
    }

    private func legacyThumbnailURL(for id: String) -> URL {
        baseDirectory.appendingPathComponent("thumbs/\(Self.safe(id)).jpg")
    }

    func localThumbnail(for id: String) -> UIImage? {
        if let d = MediaVault.readSmallFile(thumbnailURL(for: id)), let img = UIImage(data: d) { return img }
        return UIImage(contentsOfFile: legacyThumbnailURL(for: id).path)
    }

    /// V43.3 : fichier vidéo chiffré (AES-256-GCM), nom opaque, sans extension parlante.
    func encryptedVideoURL(for id: String) -> URL {
        baseDirectory.appendingPathComponent("videos/\(MediaVault.opaqueName(for: id, tag: "video")).dat")
    }

    // MARK: Actions

    enum StartResult {
        case started
        case alreadyDownloaded
        case alreadyRunning
    }

    /// Lance le téléchargement d'une vidéo. `streamURLs` permet de fournir directement des flux
    /// (ex. Shorties) ; sinon la page vidéo est résolue sans compter de vue ni d'historique.
    @discardableResult
    func download(video: Video, quality: Int? = nil, streamURLs: [URL]? = nil) -> StartResult {
        start()
        let id = video.videoID
        guard !id.isEmpty else { return .alreadyRunning }
        if let existing = entry(for: id) {
            if existing.state == .completed, isDownloaded(id) { return .alreadyDownloaded }
            if existing.isActive { return .alreadyRunning }
            if existing.state == .paused || existing.state == .failed, hasResumableData(existing) {
                resume(id)
                return .started
            }
            removeFiles(for: existing)
            entries.removeAll { $0.id == id }
        }

        let target = quality ?? AppSettings.shared.offlineQuality
        let entry = OfflineVideo(id: id, video: video, state: .preparing, progress: 0, quality: target,
                                 kind: "hls", relativePath: nil, bytes: 0, addedAt: Date(),
                                 completedAt: nil, errorMessage: nil)
        entries.insert(entry, at: 0)
        cancelledIDs.remove(id)
        persist()
        notify(id)

        saveThumbnail(for: video)

        Task { [weak self] in
            guard let self = self else { return }
            let choice = await self.pickSource(for: video, target: target, provided: streamURLs)
            await MainActor.run {
                guard let current = self.entry(for: id), current.state == .preparing,
                      !self.cancelledIDs.contains(id) else { return }
                guard let choice = choice else {
                    // Hors ligne ou page indisponible : nouvel essai automatique.
                    self.scheduleRetry(id, reason: DownloadNetworkMonitor.shared.isConnected
                                       ? "Aucun flux trouvé" : "Pas de connexion")
                    return
                }
                self.update(id) {
                    $0.kind = choice.kind
                    if choice.height > 0 { $0.quality = choice.height }
                    $0.sourceURL = choice.url.absoluteString
                    $0.referer = choice.referer
                }
                self.beginTransfer(id: id, title: video.title ?? "Vidéo", url: choice.url,
                                   kind: choice.kind, referer: choice.referer)
            }
        }
        return .started
    }

    func pause(_ id: String) {
        guard let e = entry(for: id), e.isActive else { return }
        cancelRetry(id)
        heldIDs.remove(id)
        if let t = tasks[id], t.state == .running { t.suspend() }
        clearTransfer(id)
        update(id) {
            $0.state = .paused
            $0.note = nil
            $0.nextRetryAt = nil
        }
        reconcile()
    }

    func resume(_ id: String) {
        guard let e = entry(for: id) else { return }
        cancelRetry(id)
        if tasks[id] != nil, e.state == .paused {
            heldIDs.insert(id) // le moteur décide s'il tourne maintenant (lecture en cours…)
            update(id) { $0.state = .downloading; $0.errorMessage = nil; $0.retryCount = 0 }
            reconcile()
        } else if e.state == .failed || e.state == .paused || (e.state == .downloading && tasks[id] == nil) {
            update(id) {
                $0.state = .downloading
                $0.errorMessage = nil
                $0.retryCount = 0
                $0.nextRetryAt = nil
                $0.note = "Reprise…"
            }
            performRetry(id)
        }
    }

    /// Reprend là où le téléchargement s'est arrêté si possible, sinon recommence.
    func retry(_ id: String) {
        guard let e = entry(for: id) else { return }
        if e.state == .completed {
            restartFromScratch(id)
            return
        }
        resume(id)
    }

    /// Supprime ce qui a été téléchargé et recommence au début.
    func restartFromScratch(_ id: String) {
        guard let e = entry(for: id) else { return }
        cancelRetry(id)
        cancelTask(id)
        removeFiles(for: e)
        entries.removeAll { $0.id == id }
        persist()
        download(video: e.video, quality: e.quality)
    }

    func delete(_ id: String) {
        cancelRetry(id)
        heldIDs.remove(id)
        clearTransfer(id)
        cancelTask(id)
        if let e = entry(for: id) { removeFiles(for: e) }
        try? FileManager.default.removeItem(at: thumbnailURL(for: id))
        try? FileManager.default.removeItem(at: legacyThumbnailURL(for: id))
        entries.removeAll { $0.id == id }
        persist()
        notify(id)
    }

    func deleteAll() {
        for e in entries { delete(e.id) }
        // Nettoyage des éventuels restes
        let videos = baseDirectory.appendingPathComponent("videos", isDirectory: true)
        if let items = try? FileManager.default.contentsOfDirectory(at: videos, includingPropertiesForKeys: nil) {
            items.forEach { try? FileManager.default.removeItem(at: $0) }
        }
        notify(nil)
    }

    func pauseAll() { entries.filter { $0.isActive }.forEach { pause($0.id) } }
    func resumeAll() { entries.filter { $0.state == .paused || $0.state == .failed }.forEach { resume($0.id) } }

    // MARK: Choix du flux

    private struct SourceChoice {
        let url: URL
        let kind: String
        let height: Int
        let referer: String
    }

    private func pickSource(for video: Video, target: Int, provided: [URL]?) async -> SourceChoice? {
        var options: [(url: URL, kind: String, height: Int, referer: String)] = []
        if let provided = provided, !provided.isEmpty {
            for u in provided {
                let isHLS = u.path.lowercased().contains(".m3u8")
                options.append((u, isHLS ? "hls" : "mp4", StreamQualityHint.height(from: u), "https://fr.pornhub.com/"))
            }
        } else {
            let res = await ModernAPIService.shared.resolveStream(id: video.videoID, recordView: false)
            for c in res.candidates {
                var h = StreamQualityHint.height(fromDetail: c.detail)
                if h == 0 { h = StreamQualityHint.height(from: c.url) }
                options.append((c.url, c.source == "mp4" ? "mp4" : "hls", h, c.referer))
            }
        }
        guard !options.isEmpty else { return nil }

        // Meilleure hauteur ≤ cible, sinon la plus petite au-dessus ; MP4 prioritaire à hauteur égale.
        func rank(_ h: Int) -> (Int, Int) {
            if h > 0 && h <= target { return (0, -h) }
            if h > 0 { return (1, h) }
            return (2, 0)
        }
        let sorted = options.sorted { a, b in
            let ra = rank(a.height), rb = rank(b.height)
            if ra.0 != rb.0 { return ra.0 < rb.0 }
            if ra.1 != rb.1 { return ra.1 < rb.1 }
            return a.kind == "mp4" && b.kind != "mp4"
        }
        let best = sorted[0]
        return SourceChoice(url: best.url, kind: best.kind, height: best.height, referer: best.referer)
    }

    private func assetOptions(referer: String) -> [String: Any] {
        let ua = NativeMediaResourceLoader.defaultUserAgent
        var options: [String: Any] = [
            "AVURLAssetHTTPHeaderFieldsKey": ["Referer": referer, "User-Agent": ua]
        ]
        if #available(iOS 16.0, *) {
            options[AVURLAssetHTTPUserAgentKey] = ua
        }
        return options
    }

    private func beginTransfer(id: String, title: String, url: URL, kind: String, referer: String) {
        forceResolveIDs.remove(id)
        if kind == "mp4" {
            // V43.3 : plusieurs connexions si le serveur accepte les plages.
            let conns = AppSettings.shared.downloadConnections
            if conns > 1, !noSegmentIDs.contains(id) {
                probingIDs.insert(id)
                update(id) { $0.state = .downloading; $0.note = "Préparation des connexions…" }
                SegmentedTransfer.probe(url: url, referer: referer) { [weak self] total in
                    guard let self = self else { return }
                    self.probingIDs.remove(id)
                    guard let e = self.entry(for: id), e.state == .downloading || e.state == .preparing,
                          self.tasks[id] == nil, !self.cancelledIDs.contains(id) else { return }
                    if let total = total, total >= SegmentedTransfer.minSegmentedSize {
                        self.startSegmented(id: id, url: url, referer: referer, total: total)
                    } else if total == nil, e.segments?.contains(where: { $0.done }) == true {
                        // Morceaux déjà reçus mais sonde sans réponse (réseau instable) :
                        // on réessaie plutôt que de tout reprendre en une connexion.
                        self.scheduleRetry(id, reason: "Réseau instable")
                    } else {
                        self.beginSingleMP4(id: id, url: url, referer: referer)
                    }
                }
                return
            }
            beginSingleMP4(id: id, url: url, referer: referer)
            return
        }
        beginHLS(id: id, title: title, url: url, referer: referer)
    }

    /// Téléchargement MP4 classique (une seule connexion).
    private func beginSingleMP4(id: String, url: URL, referer: String) {
        do {
            var req = URLRequest(url: url)
            req.setValue(NativeMediaResourceLoader.defaultUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue(referer, forHTTPHeaderField: "Referer")
            let task = fileSession.downloadTask(with: req)
            task.taskDescription = id
            tasks[id] = task
            update(id) { $0.state = .downloading; $0.note = nil }
            heldIDs.insert(id)   // tâche neuve = suspendue ; `reconcile` la démarre si un créneau est libre
            reconcile()
        }
    }

    // MARK: V43.3 — multi-connexions

    func partsDirectory(for id: String) -> URL {
        baseDirectory.appendingPathComponent("parts/\(MediaVault.opaqueName(for: id, tag: "parts"))", isDirectory: true)
    }

    private func startSegmented(id: String, url: URL, referer: String, total: Int64) {
        guard let e = entry(for: id) else { return }
        let conns = AppSettings.shared.downloadConnections
        let dir = partsDirectory(for: id)
        var segs = e.segments
        var gen = e.segmentGen
        if segs == nil || gen == nil || e.totalSize != total {
            // Nouveau fichier (ou taille différente) : nouveau découpage.
            try? FileManager.default.removeItem(at: dir)
            segs = SegmentedTransfer.plan(total: total, connections: conns)
            gen = SegmentedTransfer.newGeneration()
        } else {
            segs = SegmentedTransfer.validated(segs ?? [], in: dir)
        }
        let finalSegs = segs ?? []
        let finalGen = gen ?? SegmentedTransfer.newGeneration()
        update(id) {
            $0.segments = finalSegs
            $0.totalSize = total
            $0.segmentGen = finalGen
            $0.state = .downloading
            $0.note = nil
        }
        let t = SegmentedTransfer(id: id, generation: finalGen, url: url, referer: referer, total: total,
                                  segments: finalSegs, session: fileSession, partsDir: dir,
                                  destination: encryptedVideoURL(for: id))
        t.delegate = self
        t.maxParallel = conns
        tasks[id] = t
        heldIDs.insert(id)
        reconcile()
    }

    /// Fin / erreur d'un morceau dont le téléchargement segmenté n'existe pas (encore) en
    /// mémoire — typiquement iOS qui réveille l'app en arrière-plan avant `restoreTasks`.
    fileprivate func orphanChunkFinished(id: String, gen: String, index: Int,
                                         task: URLSessionDownloadTask, location: URL) {
        guard let e = entry(for: id), e.segmentGen == gen, var segs = e.segments,
              segs.indices.contains(index), !segs[index].done else { return }
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 206 else { return }
        let dir = partsDirectory(for: id)
        guard SegmentedTransfer.storeEncryptedPart(from: location, segment: segs[index], in: dir) else { return }
        segs[index].done = true
        let doneBytes = segs.filter { $0.done }.reduce(Int64(0)) { $0 + $1.length }
        let total = max(1, e.totalSize ?? 1)
        update(id) {
            $0.segments = segs
            $0.progress = min(0.999, Double(doneBytes) / Double(total))
        }
    }

    fileprivate func orphanChunkFailed(id: String, gen: String, index: Int, error: NSError?) {
        guard let e = entry(for: id), e.segmentGen == gen,
              let rd = error?.userInfo[NSURLSessionDownloadTaskResumeData] as? Data else { return }
        let dir = partsDirectory(for: id)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? rd.write(to: SegmentedTransfer.resumeURL(in: dir, index: index), options: .atomic)
    }

    @objc fileprivate func onWillBackground() {
        // Confie toutes les parties restantes à iOS (elles continuent app fermée).
        for (id, t) in tasks {
            guard let seg = t as? SegmentedTransfer, !heldIDs.contains(id) else { continue }
            seg.prepareForBackground()
        }
    }

    private func beginHLS(id: String, title: String, url: URL, referer: String) {
        let asset = AVURLAsset(url: url, options: assetOptions(referer: referer))
        // V43.3 : aucun titre ni miniature visibles dans Réglages › Stockage iPhone.
        guard let task = assetSession.makeAssetDownloadTask(
            asset: asset,
            assetTitle: Self.neutralAssetTitle(id),
            assetArtworkData: nil,
            options: [AVAssetDownloadTaskMinimumRequiredMediaBitrateKey: 0]
        ) else {
            fail(id, message: "Téléchargement HLS impossible sur cet appareil.")
            return
        }
        task.taskDescription = id
        tasks[id] = task
        update(id) { $0.state = .downloading; $0.note = nil }
        heldIDs.insert(id)
        reconcile()
    }

    // MARK: Interne

    private func restoreTasks() {
        let group = DispatchGroup()
        var found: [String: URLSessionTask] = [:]
        var chunks: [URLSessionTask] = []
        group.enter()
        assetSession.getAllTasks { list in
            DispatchQueue.main.async {
                for t in list { if let id = t.taskDescription { found[id] = t } }
                group.leave()
            }
        }
        group.enter()
        fileSession.getAllTasks { list in
            DispatchQueue.main.async {
                for t in list {
                    if SegmentedTransfer.parse(t.taskDescription) != nil { chunks.append(t); continue }
                    if let id = t.taskDescription { found[id] = t }
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self = self else { return }
            for (id, t) in found {
                if self.entry(for: id) == nil { t.cancel(); continue }
                self.tasks[id] = t
            }
            // V43.3 : morceaux encore vivants → on recrée le téléchargement segmenté.
            var byID: [String: [(Int, URLSessionDownloadTask)]] = [:]
            for t in chunks {
                guard let p = SegmentedTransfer.parse(t.taskDescription), let dt = t as? URLSessionDownloadTask,
                      let e = self.entry(for: p.id), e.segmentGen == p.generation else { t.cancel(); continue }
                guard e.isActive, self.tasks[p.id] == nil else {
                    // En pause : on garde la progression du morceau pour plus tard.
                    let dir = self.partsDirectory(for: p.id)
                    dt.cancel(byProducingResumeData: { data in
                        guard let data = data else { return }
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        try? data.write(to: SegmentedTransfer.resumeURL(in: dir, index: p.index), options: .atomic)
                    })
                    continue
                }
                byID[p.id, default: []].append((p.index, dt))
            }
            for (id, list) in byID {
                guard let e = self.entry(for: id), let segs = e.segments, let total = e.totalSize,
                      let gen = e.segmentGen, let str = e.sourceURL, let url = URL(string: str) else {
                    list.forEach { $0.1.cancel() }
                    continue
                }
                let dir = self.partsDirectory(for: id)
                let t = SegmentedTransfer(id: id, generation: gen, url: url, referer: e.referer ?? "https://fr.pornhub.com/",
                                          total: total, segments: SegmentedTransfer.validated(segs, in: dir),
                                          session: self.fileSession, partsDir: dir,
                                          destination: self.encryptedVideoURL(for: id))
                t.delegate = self
                t.maxParallel = AppSettings.shared.downloadConnections
                for (i, dt) in list { t.adopt(dt, index: i) }
                self.tasks[id] = t
                if e.state == .downloading { self.heldIDs.insert(id) }
            }
            var changed = false
            for i in self.entries.indices {
                let e = self.entries[i]
                if e.state == .completed, let url = e.localURL, !FileManager.default.fileExists(atPath: url.path) {
                    self.entries[i].state = .failed
                    self.entries[i].errorMessage = "Fichier introuvable — touchez pour retélécharger."
                    changed = true
                } else if e.isActive, self.tasks[e.id] == nil {
                    // App fermée (ou tuée) pendant le téléchargement : traité comme une erreur,
                    // relancé automatiquement dans un instant (après réception des données de reprise).
                    self.entries[i].state = .downloading
                    self.entries[i].note = "Reprise après fermeture de l'app…"
                    changed = true
                    self.killedIDs.insert(e.id)
                } else if e.state == .paused, let t = self.tasks[e.id], t.state == .running {
                    t.suspend()
                }
            }
            if changed { self.persist() }
            self.notify(nil)
            // Laisse le temps aux sessions d'arrière-plan de livrer leurs `resumeData`.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self = self else { return }
                let ids = self.killedIDs
                self.killedIDs.removeAll()
                for id in ids where self.tasks[id] == nil && self.retryWork[id] == nil {
                    guard let e = self.entry(for: id), e.state == .downloading else { continue }
                    if AppSettings.shared.downloadAutoRetry {
                        self.performRetry(id)
                    } else {
                        self.fail(id, message: "Téléchargement interrompu — touchez pour reprendre.")
                    }
                }
                self.reconcile()
            }
        }
    }

    private func cancelTask(_ id: String) {
        cancelledIDs.insert(id)
        tasks[id]?.cancel()
        tasks.removeValue(forKey: id)
    }

    private func update(_ id: String, _ mutate: (inout OfflineVideo) -> Void) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        mutate(&entries[idx])
        persist()
        notify(id)
    }

    private func fail(_ id: String, message: String) {
        tasks.removeValue(forKey: id)
        heldIDs.remove(id)
        cancelRetry(id)
        update(id) {
            $0.state = .failed
            $0.errorMessage = message
            $0.note = nil
            $0.nextRetryAt = nil
        }
        reconcile()
    }

    private func complete(_ id: String, location: URL) {
        tasks.removeValue(forKey: id)
        heldIDs.remove(id)
        cancelRetry(id)
        partialAttemptIDs.remove(id)
        try? FileManager.default.removeItem(at: resumeDataURL(for: id))
        var location = location
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: location.path, isDirectory: &isDir), isDir.boolValue {
            // HLS (.movpkg) : rangé sous un nom opaque dans le dossier de l'app.
            let dest = baseDirectory.appendingPathComponent("videos/\(MediaVault.opaqueName(for: id, tag: "pkg")).movpkg")
            if location.standardizedFileURL.path != dest.standardizedFileURL.path {
                try? FileManager.default.removeItem(at: dest)
                if (try? FileManager.default.moveItem(at: location, to: dest)) != nil { location = dest }
            }
        }
        Self.protect(location)
        let rel = Self.relativeToHome(location)
        let size = Self.allocatedSize(of: location)
        update(id) {
            $0.state = .completed
            $0.progress = 1
            $0.relativePath = rel
            $0.bytes = size
            $0.completedAt = Date()
            $0.errorMessage = nil
            $0.note = nil
            $0.retryCount = nil
            $0.nextRetryAt = nil
            $0.partialPath = nil
            $0.segments = nil
            $0.totalSize = nil
            $0.segmentGen = nil
        }
        try? FileManager.default.removeItem(at: partsDirectory(for: id))
        noSegmentIDs.remove(id)
        reconcile()
        secureStoredFiles()
        if let e = entry(for: id) {
            DispatchQueue.main.async {
                TopBannerCenter.shared.show(
                    id: "offline-done-\(id)",
                    style: .success,
                    title: "Disponible hors ligne",
                    message: e.video.title ?? "Vidéo téléchargée",
                    actions: [],
                    autoHide: 3.5
                )
            }
        }
    }

    private func removeFiles(for e: OfflineVideo) {
        if let url = e.localURL { try? FileManager.default.removeItem(at: url) }
        if let partial = e.partialURL { try? FileManager.default.removeItem(at: partial) }
        try? FileManager.default.removeItem(at: resumeDataURL(for: e.id))
        if let pending = pendingHLSLocations[e.id] { try? FileManager.default.removeItem(at: pending) }
        pendingHLSLocations.removeValue(forKey: e.id)
        try? FileManager.default.removeItem(at: partsDirectory(for: e.id))
    }

    private func saveThumbnail(for video: Video) {
        let dest = thumbnailURL(for: video.videoID)
        guard !FileManager.default.fileExists(atPath: dest.path),
              let url = VideoCell.rankedThumbnailURLs(for: video).first else { return }
        var req = URLRequest(url: url)
        req.setValue(NativeMediaResourceLoader.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        TorService.shared.sharedSession.dataTask(with: req) { data, _, _ in
            guard let data = data, UIImage(data: data) != nil else { return }
            MediaVault.writeSmallFile(data, to: dest)
            DispatchQueue.main.async { [weak self] in self?.notify(video.videoID) }
        }.resume()
    }

    private func notify(_ id: String?) {
        NotificationCenter.default.post(name: .didUpdateOfflineDownloads, object: id)
    }

    /// Liste illisible pour l'instant (iPhone pas encore déverrouillé depuis le démarrage) :
    /// on n'écrase surtout pas le fichier.
    private var storeLocked = false

    private func load() {
        guard FileManager.default.fileExists(atPath: storeURL.path) else { storeLocked = false; return }
        guard let data = MediaVault.readSmallFile(storeURL),
              let decoded = try? JSONDecoder().decode([OfflineVideo].self, from: data) else {
            storeLocked = true
            return
        }
        storeLocked = false
        entries = decoded
    }

    private func persist() {
        guard !storeLocked, let data = try? JSONEncoder().encode(entries) else { return }
        // V43.3 : la liste (titres, liens…) est chiffrée elle aussi.
        MediaVault.writeSmallFile(data, to: storeURL)
    }

    private static func neutralAssetTitle(_ id: String) -> String {
        "Données \(MediaVault.opaqueName(for: id, tag: "asset").prefix(6))"
    }

    // MARK: V43.3 — coffre chiffré

    private var securing = false
    private var secureFailedIDs = Set<String>()
    private let vaultQueue = DispatchQueue(label: "calculette.offline.vault", qos: .utility)

    private static func protect(_ url: URL) {
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen],
                                               ofItemAtPath: url.path)
    }

    private func needsEncryption(_ e: OfflineVideo) -> Bool {
        guard e.state == .completed, !secureFailedIDs.contains(e.id), let url = e.localURL else { return false }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { return false }
        return !MediaVault.isVaultFile(url)
    }

    /// Chiffre (un par un, en arrière-plan) les vidéos encore en clair : anciennes versions
    /// ou téléchargement en une seule connexion qui vient de se terminer. La vidéo reste
    /// lisible pendant l'opération ; le fichier en clair est supprimé juste après.
    func secureStoredFiles() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.secureStoredFiles() }
            return
        }
        guard !securing, !storeLocked, MediaVault.isAvailable else { return }
        let fm = FileManager.default
        var changed = false

        // 1) Persistance chiffrée (si la liste date d'avant la V43.3)
        if let raw = try? Data(contentsOf: storeURL), !MediaVault.isSealed(raw) { changed = true }

        // 2) Miniatures + paquets HLS : noms opaques
        for i in entries.indices {
            let id = entries[i].id
            let legacy = legacyThumbnailURL(for: id)
            if let d = try? Data(contentsOf: legacy) {
                if MediaVault.writeSmallFile(d, to: thumbnailURL(for: id)) { try? fm.removeItem(at: legacy) }
            }
            if entries[i].state == .completed, entries[i].kind == "hls", let url = entries[i].localURL,
               url.pathExtension == "movpkg" {
                let dest = baseDirectory.appendingPathComponent("videos/\(MediaVault.opaqueName(for: id, tag: "pkg")).movpkg")
                if url.standardizedFileURL.path != dest.standardizedFileURL.path,
                   fm.fileExists(atPath: url.path), !fm.fileExists(atPath: dest.path),
                   (try? fm.moveItem(at: url, to: dest)) != nil {
                    entries[i].relativePath = Self.relativeToHome(dest)
                    Self.protect(dest)
                    changed = true
                }
            }
        }
        if changed { persist() }

        // 3) Vidéos MP4 en clair → fichier chiffré
        guard let e = entries.first(where: { needsEncryption($0) }), let src = e.localURL else { return }
        let id = e.id
        let dest = encryptedVideoURL(for: id)
        let size = Self.allocatedSize(of: src)
        if CameraRecordingStore.freeDiskBytes() < size + 80 * 1024 * 1024 { return }   // réessai plus tard
        securing = true
        var bg = UIBackgroundTaskIdentifier.invalid
        bg = UIApplication.shared.beginBackgroundTask(withName: "vault-\(id)") {
            UIApplication.shared.endBackgroundTask(bg)
            bg = .invalid
        }
        vaultQueue.async { [weak self] in
            let ok = (try? MediaVault.encryptFile(from: src, to: dest, kind: .mp4)) != nil
            DispatchQueue.main.async {
                defer { if bg != .invalid { UIApplication.shared.endBackgroundTask(bg); bg = .invalid } }
                guard let self = self else { return }
                self.securing = false
                if ok, let cur = self.entry(for: id), cur.state == .completed, cur.localURL?.path == src.path {
                    Self.protect(dest)
                    let rel = Self.relativeToHome(dest)
                    let bytes = Self.allocatedSize(of: dest)
                    self.update(id) { $0.relativePath = rel; $0.bytes = bytes }
                    try? fm.removeItem(at: src)
                    self.notify(id)
                } else {
                    try? fm.removeItem(at: dest)
                    if !ok { self.secureFailedIDs.insert(id) }
                }
                self.secureStoredFiles()
            }
        }
    }

    private static func safe(_ id: String) -> String {
        id.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
    }

    private static func relativeToHome(_ url: URL) -> String {
        let home = URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL.path
        let path = url.standardizedFileURL.path
        if path.hasPrefix(home) {
            var rel = String(path.dropFirst(home.count))
            while rel.hasPrefix("/") { rel.removeFirst() }
            return rel
        }
        // Chemins /private/var/... vs /var/... : on se rabat sur le dossier Library/...
        if let r = path.range(of: "/Library/") {
            return "Library/" + path[r.upperBound...]
        }
        return url.relativePath
    }

    static func allocatedSize(of url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]
        if !isDir.boolValue {
            let v = try? url.resourceValues(forKeys: Set(keys))
            return Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? v?.fileSize ?? 0)
        }
        var total: Int64 = 0
        if let en = fm.enumerator(at: url, includingPropertiesForKeys: keys) {
            for case let f as URL in en {
                let v = try? f.resourceValues(forKeys: Set(keys))
                total += Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? v?.fileSize ?? 0)
            }
        }
        return total
    }

    fileprivate func setProgress(_ id: String, _ p: Double) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        let clamped = max(0, min(0.999, p))
        entries[idx].progress = clamped
        if entries[idx].state == .preparing { entries[idx].state = .downloading }
        let last = lastProgressNotify[id] ?? -1
        if clamped - last >= 0.01 || clamped < last {
            lastProgressNotify[id] = clamped
            notify(id)
            if Int(clamped * 100) % 10 == 0 { persist() }
        }
    }
}

// MARK: - Délégués

extension OfflineDownloadManager: AVAssetDownloadDelegate, URLSessionDownloadDelegate {

    func urlSession(_ session: URLSession,
                    assetDownloadTask: AVAssetDownloadTask,
                    didLoad timeRange: CMTimeRange,
                    totalTimeRangesLoaded loadedTimeRanges: [NSValue],
                    timeRangeExpectedToLoad: CMTimeRange) {
        guard let id = assetDownloadTask.taskDescription else { return }
        let expected = timeRangeExpectedToLoad.duration.seconds
        guard expected.isFinite, expected > 0 else { return }
        let loaded = loadedTimeRanges.reduce(0.0) { acc, v in
            let s = v.timeRangeValue.duration.seconds
            return acc + (s.isFinite ? s : 0)
        }
        let fraction = loaded / expected
        setProgress(id, fraction)
        // V43.2 : octets reçus (si iOS les fournit) → vitesse ; sinon estimation via la progression.
        let received = assetDownloadTask.countOfBytesReceived
        if received > 0 {
            let prev = lastHLSBytes[id] ?? received
            if received > prev { DownloadThroughput.shared.add(received - prev) }
            lastHLSBytes[id] = received
        }
        // Taille totale inconnue en HLS : temps restant estimé à partir du rythme de progression.
        recordTransfer(id, bytes: max(0, received), progress: fraction, expected: 0)
    }

    func urlSession(_ session: URLSession,
                    assetDownloadTask: AVAssetDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard let id = assetDownloadTask.taskDescription else { return }
        pendingHLSLocations[id] = location
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        if let p = SegmentedTransfer.parse(downloadTask.taskDescription) {
            (tasks[p.id] as? SegmentedTransfer).map {
                if $0.generation == p.generation {
                    $0.chunkDidWrite(index: p.index, task: downloadTask, bytesWritten: bytesWritten, totalWritten: totalBytesWritten)
                }
            }
            return
        }
        guard let id = downloadTask.taskDescription else { return }
        DownloadThroughput.shared.add(bytesWritten)
        let p = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        recordTransfer(id, bytes: totalBytesWritten, progress: p, expected: max(0, totalBytesExpectedToWrite))
        guard totalBytesExpectedToWrite > 0 else { return }
        setProgress(id, p)
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        if let p = SegmentedTransfer.parse(downloadTask.taskDescription) {
            if let t = tasks[p.id] as? SegmentedTransfer, t.generation == p.generation {
                t.chunkDidFinish(index: p.index, task: downloadTask, location: location)
            } else if tasks[p.id] == nil {
                orphanChunkFinished(id: p.id, gen: p.generation, index: p.index, task: downloadTask, location: location)
            }
            return
        }
        guard let id = downloadTask.taskDescription else { return }
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            pendingHLSLocations.removeValue(forKey: id)
            return
        }
        // Le fichier temporaire doit être déplacé avant la fin de cette méthode.
        // Nom neutre, puis chiffrement en arrière-plan dès la fin (voir `secureStoredFiles`).
        let dest = baseDirectory.appendingPathComponent("videos/\(MediaVault.opaqueName(for: id, tag: "raw")).part")
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            pendingHLSLocations[id] = dest
        } catch {
            pendingHLSLocations.removeValue(forKey: id)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let p = SegmentedTransfer.parse(task.taskDescription) {
            if let t = tasks[p.id] as? SegmentedTransfer, t.generation == p.generation {
                t.chunkDidComplete(index: p.index, task: task, error: error as NSError?)
            } else if tasks[p.id] == nil {
                orphanChunkFailed(id: p.id, gen: p.generation, index: p.index, error: error as NSError?)
            }
            return
        }
        guard let id = task.taskDescription else { return }
        // Tâche périmée (une nouvelle a déjà été lancée pour cette vidéo).
        if let current = tasks[id], current !== task { return }
        let location = pendingHLSLocations.removeValue(forKey: id)
        let nsError = error as NSError?
        let resumeData = nsError?.userInfo[NSURLSessionDownloadTaskResumeData] as? Data

        if cancelledIDs.contains(id) {
            cancelledIDs.remove(id)
            if let loc = location { try? FileManager.default.removeItem(at: loc) }
            return
        }
        guard let current0 = entry(for: id) else {
            if let loc = location { try? FileManager.default.removeItem(at: loc) }
            return
        }
        tasks.removeValue(forKey: id)
        heldIDs.remove(id)

        if let error = nsError {
            // 1) Garder ce qui a déjà été téléchargé
            if let rd = resumeData { saveResumeData(rd, for: id) }
            if task is AVAssetDownloadTask, let loc = location {
                let rel = Self.relativeToHome(loc)
                update(id) { $0.partialPath = rel }
            } else if let loc = location {
                try? FileManager.default.removeItem(at: loc)
            }
            if partialAttemptIDs.contains(id) && error.domain != NSURLErrorDomain {
                // Le paquet partiel n'est pas réutilisable : on repartira de zéro.
                if let p = self.entry(for: id)?.partialURL { try? FileManager.default.removeItem(at: p) }
                update(id) { $0.partialPath = nil }
            }
            partialAttemptIDs.remove(id)

            // 2) Classer l'erreur
            let http = (task.response as? HTTPURLResponse)?.statusCode ?? 0
            switch Self.classify(error, http: http) {
            case .fatal(let msg):
                fail(id, message: msg)
            case .expiredLink:
                forceResolveIDs.insert(id)
                try? FileManager.default.removeItem(at: resumeDataURL(for: id))
                scheduleRetry(id, reason: "Lien expiré, nouveau lien demandé", immediate: (current0.retryCount ?? 0) == 0)
            case .transient(let msg, let immediate):
                scheduleRetry(id, reason: msg, immediate: immediate)
            }
            return
        }

        if let http = task.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if let loc = location { try? FileManager.default.removeItem(at: loc) }
            switch http.statusCode {
            case 403, 404, 410:
                forceResolveIDs.insert(id)
                scheduleRetry(id, reason: "Lien expiré (HTTP \(http.statusCode))", immediate: true)
            case 408, 429, 500...599:
                scheduleRetry(id, reason: "Serveur occupé (HTTP \(http.statusCode))")
            default:
                fail(id, message: "Serveur : HTTP \(http.statusCode)")
            }
            return
        }

        guard let loc = location else {
            scheduleRetry(id, reason: "Fichier téléchargé introuvable")
            return
        }
        complete(id, location: loc)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let ident = session.configuration.identifier else { return }
            self.backgroundCompletionHandlers.removeValue(forKey: ident)?()
        }
    }
}

// MARK: - V43 : moteur intelligent (reprise, nouvelles tentatives, priorités)

extension OfflineDownloadManager {
    enum ErrorKind {
        case transient(String, immediate: Bool)
        case expiredLink
        case fatal(String)
    }

    static func classify(_ error: NSError, http: Int) -> ErrorKind {
        if [403, 404, 410].contains(http) { return .expiredLink }
        if error.domain == NSCocoaErrorDomain,
           error.code == NSFileWriteOutOfSpaceError || error.code == NSFileWriteVolumeReadOnlyError {
            return .fatal("Espace de stockage insuffisant — libérez de la place puis touchez pour reprendre.")
        }
        if error.domain == NSURLErrorDomain {
            switch error.code {
            case NSURLErrorCancelled:
                // Annulé par iOS (app fermée de force, mise à jour, manque de ressources).
                return .transient("Interrompu par iOS", immediate: true)
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost,
                 NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff, NSURLErrorCallIsActive:
                return .transient("Connexion perdue", immediate: false)
            case NSURLErrorTimedOut, NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost,
                 NSURLErrorDNSLookupFailed, NSURLErrorSecureConnectionFailed, NSURLErrorCannotLoadFromNetwork,
                 NSURLErrorBackgroundSessionWasDisconnected, NSURLErrorResourceUnavailable,
                 NSURLErrorBadServerResponse, NSURLErrorZeroByteResource, NSURLErrorCannotParseResponse:
                return .transient("Réseau instable", immediate: false)
            case NSURLErrorCannotWriteToFile, NSURLErrorCannotCreateFile, NSURLErrorCannotMoveFile:
                return .fatal("Écriture impossible (espace de stockage ?) — touchez pour reprendre.")
            case NSURLErrorFileDoesNotExist, NSURLErrorBadURL, NSURLErrorUnsupportedURL:
                return .expiredLink
            default:
                return .transient("Erreur réseau (\(error.code))", immediate: false)
            }
        }
        // AVFoundation (HLS) & autres : on retente, avec un nouveau lien au besoin.
        return .transient("Erreur de lecture du flux", immediate: false)
    }

    // MARK: resumeData

    var resumeDirectory: URL {
        let dir = baseDirectory.appendingPathComponent("resume", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func resumeDataURL(for id: String) -> URL {
        let safe = id.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        return resumeDirectory.appendingPathComponent("\(safe).resume")
    }

    fileprivate func saveResumeData(_ data: Data, for id: String) {
        try? data.write(to: resumeDataURL(for: id), options: .atomic)
    }

    func hasResumableData(_ e: OfflineVideo) -> Bool {
        if FileManager.default.fileExists(atPath: resumeDataURL(for: e.id).path) { return true }
        if let p = e.partialURL, FileManager.default.fileExists(atPath: p.path) { return true }
        if e.segments?.contains(where: { $0.done }) == true { return true }
        return tasks[e.id] != nil
    }

    // MARK: Nouvelles tentatives

    fileprivate func cancelRetry(_ id: String) {
        retryWork.removeValue(forKey: id)?.cancel()
    }

    /// Programme une nouvelle tentative (attente exponentielle, ou dès le retour du réseau).
    fileprivate func scheduleRetry(_ id: String, reason: String, immediate: Bool = false) {
        guard let e = entry(for: id) else { return }
        cancelRetry(id)
        guard AppSettings.shared.downloadAutoRetry else {
            fail(id, message: "\(reason) — touchez pour reprendre.")
            return
        }
        let attempt = (e.retryCount ?? 0) + 1
        guard attempt <= Self.maxAutoRetries else {
            fail(id, message: "\(reason) — échec après \(Self.maxAutoRetries) essais, touchez pour reprendre.")
            return
        }
        let online = DownloadNetworkMonitor.shared.isConnected
        let base = immediate ? 0.5 : min(300, 2 * pow(2, Double(min(attempt - 1, 8))))
        let delay = base + Double.random(in: 0...(base * 0.2))
        update(id) {
            $0.state = .downloading
            $0.retryCount = attempt
            $0.errorMessage = nil
            if online {
                $0.nextRetryAt = Date().addingTimeInterval(delay)
                $0.note = delay < 1.5 ? "Reprise…" : "\(reason) · nouvel essai dans \(Int(delay.rounded())) s"
            } else {
                $0.nextRetryAt = nil
                $0.note = "En attente du réseau — reprise automatique"
            }
        }
        guard online else { return } // relancé par `onNetworkChanged`
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.retryWork.removeValue(forKey: id)
            self.performRetry(id)
        }
        retryWork[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Relance : `resumeData` (MP4) → paquet partiel (HLS) → même lien → nouveau lien.
    fileprivate func performRetry(_ id: String) {
        guard let e = entry(for: id), e.state == .downloading || e.state == .preparing,
              tasks[id] == nil, !probingIDs.contains(id) else { return }
        cancelRetry(id)
        update(id) { $0.nextRetryAt = nil; $0.note = "Reprise…" }
        let title = e.video.title ?? "Vidéo"

        if !forceResolveIDs.contains(id) {
            if e.kind == "mp4", let data = try? Data(contentsOf: resumeDataURL(for: id)) {
                try? FileManager.default.removeItem(at: resumeDataURL(for: id))
                let task = fileSession.downloadTask(withResumeData: data)
                task.taskDescription = id
                tasks[id] = task
                heldIDs.insert(id)
                update(id) { $0.note = nil }
                reconcile()
                return
            }
            if e.kind == "hls", let partial = e.partialURL,
               FileManager.default.fileExists(atPath: partial.path) {
                let asset = AVURLAsset(url: partial, options: assetOptions(referer: e.referer ?? "https://fr.pornhub.com/"))
                if let task = assetSession.makeAssetDownloadTask(
                    asset: asset, assetTitle: Self.neutralAssetTitle(id), assetArtworkData: nil,
                    options: [AVAssetDownloadTaskMinimumRequiredMediaBitrateKey: 0]) {
                    partialAttemptIDs.insert(id)
                    task.taskDescription = id
                    tasks[id] = task
                    heldIDs.insert(id)
                    update(id) { $0.note = nil }
                    reconcile()
                    return
                }
            }
            if let str = e.sourceURL, let url = URL(string: str) {
                beginTransfer(id: id, title: title, url: url, kind: e.kind, referer: e.referer ?? "https://fr.pornhub.com/")
                return
            }
        }

        // Nouveau lien (le précédent a expiré ou n'est pas connu)
        if let p = e.partialURL { try? FileManager.default.removeItem(at: p) }
        try? FileManager.default.removeItem(at: resumeDataURL(for: id))
        // Multi-connexions : les morceaux finis sont gardés (réutilisés si même taille),
        // les données de reprise des morceaux en cours sont liées à l'ancien lien.
        SegmentedTransfer.removeChunkResumeData(in: partsDirectory(for: id))
        update(id) { $0.partialPath = nil; $0.state = .preparing; $0.note = "Nouveau lien…" }
        let video = e.video
        let quality = e.quality
        Task { [weak self] in
            guard let self = self else { return }
            let choice = await self.pickSource(for: video, target: quality, provided: nil)
            await MainActor.run {
                guard let cur = self.entry(for: id), cur.state == .preparing, self.tasks[id] == nil,
                      !self.probingIDs.contains(id) else { return }
                guard let c = choice else {
                    self.update(id) { $0.state = .downloading }
                    self.scheduleRetry(id, reason: DownloadNetworkMonitor.shared.isConnected
                                       ? "Vidéo indisponible" : "Pas de connexion")
                    return
                }
                self.update(id) {
                    $0.kind = c.kind
                    $0.sourceURL = c.url.absoluteString
                    $0.referer = c.referer
                    $0.progress = 0
                    if c.height > 0 { $0.quality = c.height }
                }
                self.beginTransfer(id: id, title: video.title ?? "Vidéo", url: c.url, kind: c.kind, referer: c.referer)
            }
        }
    }

    // MARK: Politique (lecture en cours, réseau)

    /// Décide quelles tâches tournent (et à quelle priorité) selon `SmartDownloadPolicy`.
    func reconcile() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.reconcile() }
            return
        }
        let policy = SmartDownloadPolicy.current()
        var slots = policy.maxConcurrent
        // Les plus anciens d'abord (la liste est triée du plus récent au plus ancien).
        for e in entries.reversed() where e.state == .downloading {
            guard let t = tasks[e.id] else { continue }
            if slots > 0 {
                slots -= 1
                t.priority = policy.lowPriority ? URLSessionTask.lowPriority : URLSessionTask.defaultPriority
                if let seg = t as? SegmentedTransfer {
                    // Pendant une lecture (« ralentir ») : une seule connexion.
                    seg.maxParallel = policy.lowPriority ? 1 : AppSettings.shared.downloadConnections
                }
                if t.state == .suspended {
                    t.resume()
                }
                heldIDs.remove(e.id)
                setNote(e.id, policy.runningNote)
            } else {
                if t.state == .running { t.suspend() }
                heldIDs.insert(e.id)
                setNote(e.id, policy.heldNote)
            }
        }
    }

    private func setNote(_ id: String, _ note: String?) {
        guard let idx = entries.firstIndex(where: { $0.id == id }), entries[idx].note != note else { return }
        entries[idx].note = note
        notify(id)
    }

    @objc fileprivate func onPolicyInputChanged() {
        reconcile()
    }

    @objc fileprivate func onForeground() {
        if storeLocked {
            load()
            if !storeLocked { notify(nil) }
        }
        secureStoredFiles()
        // Relance ce qui attendait (minuteries suspendues en arrière-plan).
        let now = Date()
        for e in entries where e.state == .downloading && tasks[e.id] == nil && retryWork[e.id] == nil {
            if let at = e.nextRetryAt, at > now { continue }
            performRetry(e.id)
        }
        reconcile()
    }

    @objc fileprivate func onNetworkChanged(_ note: Notification) {
        let restored = (note.object as? Bool) ?? false
        if restored {
            // Retour du réseau : on relance tout de suite ce qui attendait.
            for e in entries where e.state == .downloading && tasks[e.id] == nil {
                cancelRetry(e.id)
                performRetry(e.id)
            }
        }
        reconcile()
    }

    /// Libellé d'état pour les Paramètres.
    var smartStatusText: String {
        var parts = [DownloadNetworkMonitor.shared.label]
        let running = entries.filter { $0.state == .downloading && tasks[$0.id]?.state == .running }.count
        let waiting = entries.filter { $0.state == .downloading && tasks[$0.id]?.state != .running }.count
        if running > 0 { parts.append("\(running) en cours") }
        if waiting > 0 { parts.append("\(waiting) en attente") }
        if running > 0, let r = DownloadThroughput.shared.label { parts.append(r) }
        if PlaybackActivity.shared.isPlaying { parts.append("lecture en cours") }
        return parts.joined(separator: " · ")
    }
}


// MARK: - V43.3 : délégué du téléchargement multi-connexions

extension OfflineDownloadManager: SegmentedTransferDelegate {
    func segmentedTransfer(_ t: SegmentedTransfer, downloaded: Int64, total: Int64, delta: Int64) {
        guard tasks[t.id] === t else { return }
        if delta > 0 { DownloadThroughput.shared.add(delta) }
        let p = total > 0 ? Double(downloaded) / Double(total) : 0
        recordTransfer(t.id, bytes: downloaded, progress: p, expected: total)
        setProgress(t.id, p)
    }

    func segmentedTransferSegmentsChanged(_ t: SegmentedTransfer) {
        guard tasks[t.id] === t, let idx = entries.firstIndex(where: { $0.id == t.id }) else { return }
        entries[idx].segments = t.segments
        persist()
    }

    func segmentedTransfer(_ t: SegmentedTransfer, didFinishAt url: URL) {
        guard tasks[t.id] === t else { return }
        complete(t.id, location: url)
    }

    func segmentedTransfer(_ t: SegmentedTransfer, didFailWith error: NSError, http: Int) {
        guard tasks[t.id] === t, let current = entry(for: t.id) else { return }
        let id = t.id
        tasks.removeValue(forKey: id)
        heldIDs.remove(id)
        if let idx = entries.firstIndex(where: { $0.id == id }) { entries[idx].segments = t.segments }
        persist()

        if error.domain == SegmentedTransfer.errorDomain && error.code == SegmentedTransfer.rangeUnsupportedCode {
            // Serveur sans plages : téléchargement classique.
            noSegmentIDs.insert(id)
            try? FileManager.default.removeItem(at: partsDirectory(for: id))
            update(id) { $0.segments = nil; $0.totalSize = nil; $0.segmentGen = nil; $0.note = "Une seule connexion…" }
            if let str = current.sourceURL, let url = URL(string: str) {
                beginTransfer(id: id, title: current.video.title ?? "Vidéo", url: url, kind: "mp4",
                              referer: current.referer ?? "https://fr.pornhub.com/")
            } else {
                scheduleRetry(id, reason: "Nouveau lien", immediate: true)
            }
            return
        }
        switch Self.classify(error, http: http) {
        case .fatal(let msg):
            fail(id, message: msg)
        case .expiredLink:
            forceResolveIDs.insert(id)
            scheduleRetry(id, reason: "Lien expiré, nouveau lien demandé", immediate: (current.retryCount ?? 0) == 0)
        case .transient(let msg, let immediate):
            scheduleRetry(id, reason: msg, immediate: immediate)
        }
    }
}
