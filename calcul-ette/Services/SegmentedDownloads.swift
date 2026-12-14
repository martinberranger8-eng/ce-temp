//
//  SegmentedDownloads_V43.swift
//  calcul'ette
//
//  V43.3 (bêta) : téléchargement multi-connexions « façon Prism / IDM » pour les vidéos MP4.
//
//  Principe (repris du moteur prism-engine, adapté à iOS) :
//    1. Sonde sans aller-retour inutile : `GET Range: bytes=0-0`. Un `206` avec la taille
//       totale prouve que le serveur accepte les plages → mode segmenté. Sinon (200, erreur,
//       petit fichier) → téléchargement classique en une seule connexion.
//    2. Le fichier est découpé en morceaux de ~12 Mo (au plus 40). Plusieurs morceaux sont
//       téléchargés EN MÊME TEMPS, chacun sur sa propre connexion HTTP (`Range: bytes=a-b`).
//       Les serveurs vidéo limitent souvent le débit PAR connexion : 8 connexions ≈ jusqu'à
//       8× plus rapide (dans la limite de la connexion internet).
//    3. Chaque morceau est une tâche de la session d'ARRIÈRE-PLAN iOS : ça continue quand
//       l'app est fermée, et chaque morceau terminé est gardé sur le disque (rien n'est perdu
//       si l'app est tuée : seuls les morceaux en cours reprennent, avec leurs données de
//       reprise).
//    4. Limites du serveur (`429` / `503`) : le nombre de connexions baisse tout seul.
//       Erreur sur un morceau : seul ce morceau est retenté (attente 0,5 s·2ⁿ, max 30 s).
//       Lien expiré (403/404/410) : nouveau lien demandé, les morceaux déjà reçus sont gardés
//       si le fichier a la même taille.
//    5. Chaque morceau est CHIFFRÉ dès sa réception (AES-256-GCM, `MediaVault`) : aucune
//       vidéo complète en clair n'existe jamais sur le disque. Quand tous les morceaux sont
//       là, le fichier final = en-tête + morceaux chiffrés mis bout à bout (pas de
//       re-chiffrement ; marge disque = un seul morceau, supprimé dès qu'il est copié).
//
//  Le HLS (`.m3u8`) reste géré par `AVAssetDownloadTask` (Apple ne permet pas de le
//  paralléliser dans une session d'arrière-plan) ; le choix du flux privilégie déjà le MP4.
//

import Foundation
import UIKit

// MARK: - Poignée commune (tâche simple ou téléchargement segmenté)

/// Ce que le moteur `OfflineDownloadManager` manipule : une `URLSessionTask` classique ou un
/// `SegmentedTransfer` (plusieurs tâches). Mêmes opérations : reprendre, suspendre, annuler.
protocol OfflineTransferHandle: AnyObject {
    var state: URLSessionTask.State { get }
    var priority: Float { get set }
    func resume()
    func suspend()
    func cancel()
}

extension URLSessionTask: OfflineTransferHandle {}

// MARK: - Modèle

/// Un morceau du fichier : octets `start...end` (bornes incluses).
struct OfflineSegment: Codable, Equatable {
    var index: Int
    var start: Int64
    var end: Int64
    var done: Bool

    var length: Int64 { end - start + 1 }
}

// MARK: - Préférence : connexions par téléchargement

extension AppSettings {
    private enum V43SegmentKeys {
        static let connections = "v43.downloadConnections"
    }

    static let downloadConnectionOptions = [1, 4, 8, 16]

    /// Connexions simultanées par vidéo (1 = désactivé, téléchargement classique).
    var downloadConnections: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: V43SegmentKeys.connections)
            return AppSettings.downloadConnectionOptions.contains(v) ? v : 8
        }
        set {
            UserDefaults.standard.set(newValue, forKey: V43SegmentKeys.connections)
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .didUpdateAppSettings, object: nil)
                NotificationCenter.default.post(name: .playbackActivityChanged, object: nil)
            }
        }
    }

    static func downloadConnectionsLabel(_ n: Int) -> String {
        n <= 1 ? "1 (désactivé)" : "\(n) connexions"
    }
}

// MARK: - Délégué

protocol SegmentedTransferDelegate: AnyObject {
    /// Octets reçus au total (morceaux finis + en cours), `delta` = nouveaux octets.
    func segmentedTransfer(_ t: SegmentedTransfer, downloaded: Int64, total: Int64, delta: Int64)
    /// Un morceau est terminé (à enregistrer pour la reprise après fermeture de l'app).
    func segmentedTransferSegmentsChanged(_ t: SegmentedTransfer)
    /// Fichier assemblé et vérifié.
    func segmentedTransfer(_ t: SegmentedTransfer, didFinishAt url: URL)
    /// Échec global (lien expiré, erreur fatale, morceau impossible à récupérer, plages refusées).
    func segmentedTransfer(_ t: SegmentedTransfer, didFailWith error: NSError, http: Int)
}

// MARK: - Téléchargement segmenté

final class SegmentedTransfer: OfflineTransferHandle {
    static let errorDomain = "SegmentedTransfer"
    /// Le serveur a répondu 200 (fichier entier) à une demande de plage → mode classique.
    static let rangeUnsupportedCode = 1
    /// Assemblage impossible (espace disque).
    static let assembleFailedCode = 2

    /// En dessous, une seule connexion suffit.
    static let minSegmentedSize: Int64 = 6 * 1024 * 1024
    static let targetSegmentSize: Int64 = 12 * 1024 * 1024
    static let maxSegments = 40
    static let maxRetriesPerSegment = 8

    let id: String
    let generation: String
    let url: URL
    let referer: String
    let total: Int64
    private(set) var segments: [OfflineSegment]
    weak var delegate: SegmentedTransferDelegate?

    /// Connexions simultanées voulues (réglage / politique de lecture).
    var maxParallel: Int = 8 {
        didSet { if oldValue != maxParallel { pump() } }
    }

    var priority: Float = URLSessionTask.defaultPriority {
        didSet { for t in chunkTasks.values { t.priority = priority } }
    }

    private let session: URLSession
    private let partsDir: URL
    private let destination: URL
    private var chunkTasks: [Int: URLSessionDownloadTask] = [:]
    private var written: [Int: Int64] = [:]
    private var retries: [Int: Int] = [:]
    private var waitingRetry = Set<Int>()
    /// Morceaux reçus (fichier déplacé), validés à la fin de la tâche.
    private var receivedPending = Set<Int>()
    private var rangeRefused = false
    private var userSuspended = true
    private var cancelled = false
    private var assembling = false
    private var finished = false
    /// Limite apprise du serveur (429 / 503).
    private var serverLimit: Int?
    private var limitProbeWork: DispatchWorkItem?
    private var lastReported: Int64 = 0

    init(id: String, generation: String, url: URL, referer: String, total: Int64,
         segments: [OfflineSegment], session: URLSession, partsDir: URL, destination: URL) {
        self.id = id
        self.generation = generation
        self.url = url
        self.referer = referer
        self.total = total
        self.segments = segments
        self.session = session
        self.partsDir = partsDir
        self.destination = destination
        try? FileManager.default.createDirectory(at: partsDir, withIntermediateDirectories: true)
        lastReported = downloadedBytes
    }

    // MARK: Plan & description des tâches

    static func plan(total: Int64, connections: Int) -> [OfflineSegment] {
        var count = Int((total + targetSegmentSize - 1) / targetSegmentSize)
        count = min(count, maxSegments)
        // Au moins un morceau par connexion (morceaux d'au moins 2 Mo).
        let byConnections = min(max(1, connections), Int(max(1, total / (2 * 1024 * 1024))))
        count = max(1, max(count, byConnections))
        // Taille multiple d'un bloc chiffré : chaque morceau se chiffre indépendamment.
        let block = Int64(MediaVault.blockSize)
        let raw = (total + Int64(count) - 1) / Int64(count)
        let size = max(block, ((raw + block - 1) / block) * block)
        var out: [OfflineSegment] = []
        var start: Int64 = 0
        var i = 0
        while start < total {
            let end = min(total - 1, start + size - 1)
            out.append(OfflineSegment(index: i, start: start, end: end, done: false))
            start = end + 1
            i += 1
        }
        return out
    }

    static func newGeneration() -> String {
        String(UUID().uuidString.prefix(8))
    }

    static func taskDescription(id: String, generation: String, index: Int) -> String {
        "\(id)#seg:\(generation):\(index)"
    }

    /// `"<id>#seg:<gen>:<index>"` → (id, gen, index).
    static func parse(_ description: String?) -> (id: String, generation: String, index: Int)? {
        guard let d = description, let r = d.range(of: "#seg:", options: .backwards) else { return nil }
        let id = String(d[..<r.lowerBound])
        let rest = d[r.upperBound...].split(separator: ":")
        guard rest.count == 2, let idx = Int(rest[1]), !id.isEmpty else { return nil }
        return (id, String(rest[0]), idx)
    }

    static func partURL(in dir: URL, index: Int) -> URL { dir.appendingPathComponent("\(index).part") }
    static func resumeURL(in dir: URL, index: Int) -> URL { dir.appendingPathComponent("\(index).resume") }

    /// Supprime les données de reprise des morceaux (inutilisables avec un nouveau lien).
    static func removeChunkResumeData(in dir: URL) {
        guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for f in items where f.pathExtension == "resume" { try? FileManager.default.removeItem(at: f) }
    }

    /// Vérifie que les morceaux marqués « terminés » sont bien sur le disque, à la bonne taille.
    static func validated(_ segments: [OfflineSegment], in dir: URL) -> [OfflineSegment] {
        segments.map { s in
            guard s.done else { return s }
            var c = s
            let size = (try? FileManager.default.attributesOfItem(atPath: partURL(in: dir, index: s.index).path)[.size] as? NSNumber)?.int64Value ?? -1
            if size != MediaVault.rawSize(plain: s.length) { c.done = false }
            return c
        }
    }

    /// Chiffre un morceau reçu (fichier temporaire de la session) vers `<index>.part`.
    @discardableResult
    static func storeEncryptedPart(from location: URL, segment s: OfflineSegment, in dir: URL) -> Bool {
        let size = (try? FileManager.default.attributesOfItem(atPath: location.path)[.size] as? NSNumber)?.int64Value ?? -1
        guard size == s.length else { return false }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = partURL(in: dir, index: s.index)
        do {
            try MediaVault.encryptRaw(from: location, to: dest, firstBlock: s.start / Int64(MediaVault.blockSize))
            try? FileManager.default.removeItem(at: location)
            return true
        } catch {
            try? FileManager.default.removeItem(at: dest)
            return false
        }
    }

    // MARK: Sonde

    private static var probeSession: URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 12
        cfg.httpCookieAcceptPolicy = .never
        cfg.httpShouldSetCookies = false
        TorService.apply(to: cfg, route: .download)
        return URLSession(configuration: cfg)
    }

    /// Taille totale si le serveur accepte les plages (réponse 206 + Content-Range), sinon nil.
    static func probe(url: URL, referer: String, completion: @escaping (Int64?) -> Void) {
        var req = URLRequest(url: url)
        req.setValue(NativeMediaResourceLoader.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(referer, forHTTPHeaderField: "Referer")
        req.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        req.timeoutInterval = 8
        probeSession.dataTask(with: req) { _, resp, err in
            var total: Int64?
            if err == nil, let http = resp as? HTTPURLResponse, http.statusCode == 206,
               let cr = http.value(forHTTPHeaderField: "Content-Range"),
               let slash = cr.lastIndex(of: "/") {
                let n = Int64(cr[cr.index(after: slash)...].trimmingCharacters(in: .whitespaces)) ?? 0
                if n > 0 { total = n }
            }
            DispatchQueue.main.async { completion(total) }
        }.resume()
    }

    // MARK: État

    var state: URLSessionTask.State {
        if cancelled { return .canceling }
        if finished { return .completed }
        if assembling { return .running }
        return userSuspended ? .suspended : .running
    }

    var downloadedBytes: Int64 {
        var sum: Int64 = 0
        for s in segments {
            if s.done || receivedPending.contains(s.index) { sum += s.length } else { sum += min(s.length, written[s.index] ?? 0) }
        }
        return sum
    }

    /// Connexions qui reçoivent des données en ce moment.
    var activeConnections: Int {
        chunkTasks.values.filter { $0.state == .running }.count
    }

    var remainingSegments: Int { segments.filter { !$0.done }.count }

    // MARK: Contrôle

    func resume() {
        guard !cancelled, !finished else { return }
        userSuspended = false
        pump()
    }

    func suspend() {
        guard !cancelled, !finished, !assembling else { return }
        userSuspended = true
        for t in chunkTasks.values where t.state == .running { t.suspend() }
    }

    func cancel() {
        guard !cancelled else { return }
        cancelled = true
        limitProbeWork?.cancel()
        for t in chunkTasks.values { t.cancel() }
        chunkTasks.removeAll()
    }

    /// Avant que l'app passe en arrière-plan : toutes les tâches restantes sont créées et
    /// confiées à iOS, qui les enchaîne seul même si l'app est suspendue (une tâche créée
    /// pendant que l'app est en arrière-plan serait retardée par le système).
    func prepareForBackground() {
        guard !cancelled, !finished, !assembling, !userSuspended else { return }
        for s in segments where !s.done && chunkTasks[s.index] == nil && !receivedPending.contains(s.index) {
            startTask(for: s)
        }
        for t in chunkTasks.values where t.state == .suspended { t.resume() }
    }

    /// Adopte une tâche encore vivante après un redémarrage de l'app.
    func adopt(_ task: URLSessionDownloadTask, index: Int) {
        guard segments.indices.contains(index), !segments[index].done else { task.cancel(); return }
        chunkTasks[index] = task
        task.priority = priority
        if task.state == .running { userSuspended = false }
        // L'état réel (en cours / suspendu) est ensuite décidé par `reconcile`.
    }

    /// Démarre / suspend les morceaux pour respecter le nombre de connexions voulu.
    func pump() {
        guard !cancelled, !finished, !assembling else { return }
        if segments.allSatisfy({ $0.done }) {
            assemble()
            return
        }
        guard !userSuspended else {
            for t in chunkTasks.values where t.state == .running { t.suspend() }
            return
        }
        let limit = max(1, min(maxParallel, serverLimit ?? Int.max))
        var running = chunkTasks.values.filter { $0.state == .running }.count
        if running > limit {
            for (_, t) in chunkTasks.sorted(by: { $0.key > $1.key }) where running > limit && t.state == .running {
                t.suspend()
                running -= 1
            }
        }
        for (_, t) in chunkTasks.sorted(by: { $0.key < $1.key }) where running < limit && t.state == .suspended {
            t.resume()
            running += 1
        }
        for s in segments where running < limit {
            guard !s.done, chunkTasks[s.index] == nil, !waitingRetry.contains(s.index),
                  !receivedPending.contains(s.index) else { continue }
            startTask(for: s)
            running += 1
        }
    }

    private func startTask(for s: OfflineSegment) {
        let resumeFile = Self.resumeURL(in: partsDir, index: s.index)
        let task: URLSessionDownloadTask
        if let data = try? Data(contentsOf: resumeFile) {
            try? FileManager.default.removeItem(at: resumeFile)
            task = session.downloadTask(withResumeData: data)
        } else {
            var req = URLRequest(url: url)
            req.setValue(NativeMediaResourceLoader.defaultUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue(referer, forHTTPHeaderField: "Referer")
            req.setValue("bytes=\(s.start)-\(s.end)", forHTTPHeaderField: "Range")
            req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            req.timeoutInterval = 20
            task = session.downloadTask(with: req)
        }
        task.taskDescription = Self.taskDescription(id: id, generation: generation, index: s.index)
        task.priority = priority
        chunkTasks[s.index] = task
        if written[s.index] == nil { written[s.index] = 0 }
        task.resume()
    }

    // MARK: Événements des tâches (thread principal)

    func chunkDidWrite(index: Int, task: URLSessionTask, bytesWritten: Int64, totalWritten: Int64) {
        guard chunkTasks[index] === task, !cancelled else { return }
        written[index] = totalWritten
        report()
    }

    /// Doit déplacer le fichier temporaire avant la fin de l'appel.
    func chunkDidFinish(index: Int, task: URLSessionDownloadTask, location: URL) {
        guard chunkTasks[index] === task, !cancelled, segments.indices.contains(index) else { return }
        let seg = segments[index]
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200 && !(seg.start == 0 && seg.end == total - 1) {
            rangeRefused = true
            return
        }
        guard status == 206 || status == 200 else { return }
        if Self.storeEncryptedPart(from: location, segment: seg, in: partsDir) {
            receivedPending.insert(index)
        }
    }

    func chunkDidComplete(index: Int, task: URLSessionTask, error: NSError?) {
        guard chunkTasks[index] === task else { return }
        chunkTasks.removeValue(forKey: index)
        guard !cancelled, !finished else { return }

        if rangeRefused {
            fail(NSError(domain: Self.errorDomain, code: Self.rangeUnsupportedCode,
                         userInfo: [NSLocalizedDescriptionKey: "Le serveur refuse le téléchargement par morceaux"]), http: 200)
            return
        }

        if receivedPending.remove(index) != nil, error == nil {
            segments[index].done = true
            retries[index] = 0
            written[index] = nil
            delegate?.segmentedTransferSegmentsChanged(self)
            report()
            pump()
            return
        }

        let http = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        if let rd = error?.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            try? rd.write(to: Self.resumeURL(in: partsDir, index: index), options: .atomic)
        } else {
            written[index] = 0
        }

        // Limite du serveur : moins de connexions, puis on réessaie d'en ajouter plus tard.
        if http == 429 || http == 503 {
            let working = max(1, activeConnections)
            serverLimit = max(1, min(working, (serverLimit ?? maxParallel) - 1))
            scheduleLimitProbe()
            retryLater(index, delay: 3)
            return
        }

        let nsError = error ?? NSError(domain: NSURLErrorDomain, code: NSURLErrorBadServerResponse)
        switch OfflineDownloadManager.classify(nsError, http: http) {
        case .fatal, .expiredLink:
            fail(nsError, http: http)
        case .transient(_, let immediate):
            let n = (retries[index] ?? 0) + 1
            retries[index] = n
            guard n <= Self.maxRetriesPerSegment else {
                fail(nsError, http: http)
                return
            }
            let base = immediate ? 0.3 : min(30, 0.5 * pow(2, Double(n - 1)))
            retryLater(index, delay: base + Double.random(in: 0...(base * 0.5)))
        }
    }

    private func retryLater(_ index: Int, delay: TimeInterval) {
        waitingRetry.insert(index)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self else { return }
            self.waitingRetry.remove(index)
            self.pump()
        }
    }

    private func scheduleLimitProbe() {
        limitProbeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, let l = self.serverLimit else { return }
            self.serverLimit = l + 1 >= self.maxParallel ? nil : l + 1
            self.pump()
            if self.serverLimit != nil { self.scheduleLimitProbe() }
        }
        limitProbeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: work)
    }

    private func fail(_ error: NSError, http: Int) {
        guard !cancelled, !finished else { return }
        // On arrête tout, en gardant ce qui peut l'être (morceaux finis + données de reprise).
        cancelled = true
        limitProbeWork?.cancel()
        let others = chunkTasks
        chunkTasks.removeAll()
        let dir = partsDir
        for (i, t) in others {
            t.cancel(byProducingResumeData: { data in
                if let data = data { try? data.write(to: SegmentedTransfer.resumeURL(in: dir, index: i), options: .atomic) }
            })
        }
        delegate?.segmentedTransfer(self, didFailWith: error, http: http)
    }

    private func report() {
        let d = downloadedBytes
        let delta = max(0, d - lastReported)
        lastReported = d
        delegate?.segmentedTransfer(self, downloaded: d, total: total, delta: delta)
    }

    // MARK: Assemblage

    private func assemble() {
        guard !assembling, !finished, !cancelled else { return }
        assembling = true
        let parts = segments.sorted { $0.index < $1.index }
        let dir = partsDir
        let dest = destination
        let total = self.total
        var bgTask = UIBackgroundTaskIdentifier.invalid
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "assemble-\(id)") {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let fm = FileManager.default
            var missing: [Int] = []
            for s in parts {
                let size = (try? fm.attributesOfItem(atPath: SegmentedTransfer.partURL(in: dir, index: s.index).path)[.size] as? NSNumber)?.int64Value ?? -1
                if size != MediaVault.rawSize(plain: s.length) { missing.append(s.index) }
            }
            var ok = missing.isEmpty
            if ok {
                try? fm.removeItem(at: dest)
                ok = fm.createFile(atPath: dest.path, contents: MediaVault.header(kind: .mp4, plainSize: total))
                if ok, let out = try? FileHandle(forWritingTo: dest) {
                    _ = try? out.seekToEnd()   // après l'en-tête du coffre
                    let block = 4 * 1024 * 1024
                    outer: for s in parts {
                        let p = SegmentedTransfer.partURL(in: dir, index: s.index)
                        guard let input = try? FileHandle(forReadingFrom: p) else { ok = false; break }
                        while true {
                            let chunk: Data
                            do {
                                chunk = try autoreleasepool { try input.read(upToCount: block) } ?? Data()
                            } catch { ok = false; break outer }
                            if chunk.isEmpty { break }
                            do { try out.write(contentsOf: chunk) } catch { ok = false; break outer }
                        }
                        try? input.close()
                        try? fm.removeItem(at: p)   // marge disque = un seul morceau
                    }
                    try? out.synchronize()
                    try? out.close()
                } else {
                    ok = false
                }
                let finalSize = (try? fm.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.int64Value ?? -1
                if finalSize != MediaVault.fileSize(plain: total) { ok = false }
            }
            DispatchQueue.main.async {
                defer {
                    if bgTask != .invalid { UIApplication.shared.endBackgroundTask(bgTask); bgTask = .invalid }
                }
                guard let self = self, !self.cancelled else { return }
                self.assembling = false
                if ok {
                    try? fm.removeItem(at: dir)
                    self.finished = true
                    self.delegate?.segmentedTransfer(self, didFinishAt: dest)
                } else if !missing.isEmpty {
                    // Morceaux absents ou abîmés : on ne retélécharge que ceux-là.
                    for i in missing where self.segments.indices.contains(i) { self.segments[i].done = false }
                    self.delegate?.segmentedTransferSegmentsChanged(self)
                    self.pump()
                } else {
                    try? fm.removeItem(at: dest)
                    for i in self.segments.indices { self.segments[i].done = false }
                    try? fm.removeItem(at: dir)
                    self.delegate?.segmentedTransferSegmentsChanged(self)
                    self.fail(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError,
                                      userInfo: [NSLocalizedDescriptionKey: "Assemblage impossible"]), http: 0)
                }
            }
        }
    }
}
