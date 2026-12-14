//
//  HLSCacheProxy_V43.swift
//  calcul'ette
//
//  V43.1 : délais raccourcis (playlist 10 s, segments 15 s sans réponse).
//
//  V40: Pré-téléchargement en tampon pour les connexions faibles.
//
//  Mini-serveur HTTP local (127.0.0.1, Network.framework) placé entre AVPlayer et le CDN :
//    • les playlists HLS sont réécrites pour que chaque segment passe par le proxy ;
//    • chaque segment est stocké sur disque (cache LRU plafonné, 1 Go max) ;
//    • dès qu'un segment est demandé, les segments suivants sont téléchargés en avance
//      (2 en parallèle) jusqu'à remplir le budget choisi dans les Paramètres ;
//    • `warmUp(_:)` précharge les premiers segments des prochains Shorties.
//  En cas de souci, les lecteurs retombent automatiquement sur l'URL directe.
//

import CryptoKit
import Foundation
import Network

final class HLSCacheProxy {
    static let shared = HLSCacheProxy()

    private let queue = DispatchQueue(label: "calculette.hlsproxy.v40", qos: .userInitiated)
    private var listener: NWListener?
    private var isStarting = false

    private let portLock = NSLock()
    private var _port: UInt16 = 0
    private var port: UInt16 {
        get { portLock.lock(); defer { portLock.unlock() }; return _port }
        set { portLock.lock(); _port = newValue; portLock.unlock() }
    }

    private var session: URLSession
    private let cacheDir: URL
    private let userAgent = NativeMediaResourceLoader.defaultUserAgent

    // MARK: queue-confined state
    private var diskIndex: [String: (size: Int, access: Date)] = [:]
    private var diskUsage: Int = 0
    private var didLoadIndex = false

    private var inflightWaiters: [String: [(Data?, String?) -> Void]] = [:]
    private var inflightTasks: [String: URLSessionDataTask] = [:]
    private var prefetchKeys = Set<String>()

    private var playlistCache: [String: (text: String, date: Date)] = [:]
    private var playlistSegments: [String: [URL]] = [:]
    private var segmentLocation: [String: (playlist: String, index: Int)] = [:]
    private var lastIndexForPlaylist: [String: Int] = [:]
    private var currentPlaylist: String?
    private var averageSegmentSize: Int = 1_800_000
    private let maxConcurrentPrefetch = 2
    private let maxWarmUpSegments = 2

    private static func makeConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = 4
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 180
        config.httpShouldSetCookies = false
        config.waitsForConnectivity = false
        TorService.apply(to: config, route: .media)
        return config
    }

    private func rebuildSession() {
        let old = session
        session = URLSession(configuration: Self.makeConfiguration())
        old.finishTasksAndInvalidate()
    }

    private init() {
        session = URLSession(configuration: Self.makeConfiguration())

        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        cacheDir = base.appendingPathComponent("VideoPrebuffer_V40", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        NotificationCenter.default.addObserver(
            forName: .torStateChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.rebuildSession()
        }
    }

    // MARK: - Public API

    var isEnabled: Bool { AppSettings.shared.prebufferLimit.bytes > 0 }

    private var limitBytes: Int { AppSettings.shared.prebufferLimit.bytes }

    func start() {
        queue.async { [weak self] in
            self?.startOnQueue()
        }
    }

    /// URL locale à donner à AVPlayer, ou `nil` si le proxy est indisponible/désactivé.
    func proxiedURL(for upstream: URL) -> URL? {
        guard isEnabled else { return nil }
        let p = port
        guard p > 0 else {
            start()
            return nil
        }
        let lower = upstream.absoluteString.lowercased()
        guard lower.hasPrefix("http"), lower.contains(".m3u8") else { return nil }
        return makeProxyURL(kind: "p", upstream: upstream, port: p)
    }

    /// Précharge la playlist et les premiers segments (prochains Shorties).
    func warmUp(_ upstream: URL) {
        guard isEnabled else { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            self.loadIndexIfNeeded()
            self.resolveMediaPlaylist(from: upstream, depth: 0) { [weak self] mediaKey in
                guard let self = self, let key = mediaKey, let segs = self.playlistSegments[key] else { return }
                for u in segs.prefix(self.maxWarmUpSegments) {
                    let k = self.cacheKey(for: u)
                    if self.diskIndex[k] != nil || self.inflightTasks[k] != nil { continue }
                    self.prefetchKeys.insert(k)
                    self.fetchSegment(u, key: k, priority: URLSessionTask.lowPriority) { _, _ in }
                }
            }
        }
    }

    func currentCacheBytes(completion: @escaping (Int) -> Void) {
        queue.async { [weak self] in
            guard let self = self else { completion(0); return }
            self.loadIndexIfNeeded()
            let v = self.diskUsage
            DispatchQueue.main.async { completion(v) }
        }
    }

    func clearCache(completion: (() -> Void)? = nil) {
        queue.async { [weak self] in
            guard let self = self else { return }
            for (_, t) in self.inflightTasks { t.cancel() }
            self.inflightTasks.removeAll()
            self.inflightWaiters.removeAll()
            self.prefetchKeys.removeAll()
            try? FileManager.default.removeItem(at: self.cacheDir)
            try? FileManager.default.createDirectory(at: self.cacheDir, withIntermediateDirectories: true)
            self.diskIndex.removeAll()
            self.diskUsage = 0
            DispatchQueue.main.async { completion?() }
        }
    }

    func applyLimitChange() {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.loadIndexIfNeeded()
            self.evictIfNeeded()
            if self.limitBytes == 0 {
                for (k, t) in self.inflightTasks where self.prefetchKeys.contains(k) { t.cancel() }
            }
        }
    }

    // MARK: - Listener

    private func startOnQueue() {
        loadIndexIfNeeded()
        guard listener == nil, !isStarting else { return }
        isStarting = true

        let params = NWParameters.tcp
        params.acceptLocalOnly = true
        params.allowLocalEndpointReuse = true
        params.requiredInterfaceType = .loopback

        guard let l = try? NWListener(using: params, on: .any) else {
            isStarting = false
            return
        }
        l.stateUpdateHandler = { [weak self, weak l] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                self.isStarting = false
                self.port = l?.port?.rawValue ?? 0
            case .failed, .cancelled:
                self.isStarting = false
                self.port = 0
                self.listener?.cancel()
                self.listener = nil
                if case .failed = state {
                    self.queue.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.startOnQueue() }
                }
            default:
                break
            }
        }
        l.newConnectionHandler = { [weak self] conn in
            self?.accept(conn)
        }
        listener = l
        l.start(queue: queue)
    }

    private func accept(_ conn: NWConnection) {
        conn.start(queue: queue)
        receiveHeader(conn, buffer: Data())
    }

    private func receiveHeader(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self = self else { conn.cancel(); return }
            var buf = buffer
            if let d = data { buf.append(d) }
            if let r = buf.range(of: Data([13, 10, 13, 10])) {
                let head = String(data: buf.subdata(in: 0..<r.lowerBound), encoding: .utf8) ?? ""
                self.route(head, conn)
            } else if isComplete || error != nil || buf.count > 128 * 1024 {
                conn.cancel()
            } else {
                self.receiveHeader(conn, buffer: buf)
            }
        }
    }

    private func route(_ head: String, _ conn: NWConnection) {
        let lines = head.components(separatedBy: "\r\n")
        let parts = (lines.first ?? "").split(separator: " ")
        guard parts.count >= 2 else { respond(conn, status: 400, type: "text/plain", body: Data(), isHead: false); return }
        let method = String(parts[0]).uppercased()
        let isHead = method == "HEAD"
        let path = String(parts[1])

        var rangeHeader: String?
        for line in lines.dropFirst() {
            let lower = line.lowercased()
            if lower.hasPrefix("range:") {
                rangeHeader = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
            }
        }

        let comps = path.split(separator: "/").map(String.init)
        guard comps.count >= 2, let upstream = decodeUpstream(comps[1]) else {
            respond(conn, status: 404, type: "text/plain", body: Data(), isHead: isHead)
            return
        }

        if comps[0] == "p" {
            servePlaylist(upstream, conn: conn, isHead: isHead)
        } else {
            serveSegment(upstream, conn: conn, isHead: isHead, range: rangeHeader)
        }
    }

    // MARK: - Playlists

    private func fetchPlaylistText(_ upstream: URL, completion: @escaping (String?) -> Void) {
        let key = upstream.absoluteString
        if let cached = playlistCache[key], Date().timeIntervalSince(cached.date) < 600 {
            completion(cached.text)
            return
        }
        var req = URLRequest(url: upstream)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://fr.pornhub.com/", forHTTPHeaderField: "Referer")
        req.timeoutInterval = 10
        let task = session.dataTask(with: req) { [weak self] data, response, _ in
            guard let self = self else { return }
            self.queue.async {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard let d = data, (200..<300).contains(status),
                      let text = String(data: d, encoding: .utf8), text.contains("#EXTM3U") else {
                    completion(nil)
                    return
                }
                self.playlistCache[key] = (text, Date())
                if self.playlistCache.count > 80 {
                    let oldest = self.playlistCache.sorted { $0.value.date < $1.value.date }.prefix(30)
                    for (k, _) in oldest { self.playlistCache.removeValue(forKey: k) }
                }
                completion(text)
            }
        }
        task.priority = URLSessionTask.highPriority
        task.resume()
    }

    /// Parcourt master -> media playlist et enregistre la liste des segments.
    private func resolveMediaPlaylist(from upstream: URL, depth: Int, completion: @escaping (String?) -> Void) {
        guard depth < 3 else { completion(nil); return }
        fetchPlaylistText(upstream) { [weak self] text in
            guard let self = self, let text = text else { completion(nil); return }
            if text.contains("#EXTINF") {
                self.registerMediaPlaylist(text, upstream: upstream)
                completion(upstream.absoluteString)
                return
            }
            let variants = self.uriLines(in: text).compactMap { URL(string: $0, relativeTo: upstream)?.absoluteURL }
            guard let first = variants.first else { completion(nil); return }
            self.resolveMediaPlaylist(from: first, depth: depth + 1, completion: completion)
        }
    }

    private func uriLines(in text: String) -> [String] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    private func registerMediaPlaylist(_ text: String, upstream: URL) {
        let key = upstream.absoluteString
        if playlistSegments[key] != nil { return }
        let segs = uriLines(in: text).compactMap { URL(string: $0, relativeTo: upstream)?.absoluteURL }
        playlistSegments[key] = segs
        for (i, u) in segs.enumerated() {
            segmentLocation[cacheKey(for: u)] = (key, i)
        }
        if playlistSegments.count > 40, let victim = playlistSegments.keys.first(where: { $0 != currentPlaylist && $0 != key }) {
            if let old = playlistSegments.removeValue(forKey: victim) {
                for u in old { segmentLocation.removeValue(forKey: cacheKey(for: u)) }
            }
            lastIndexForPlaylist.removeValue(forKey: victim)
        }
    }

    private func servePlaylist(_ upstream: URL, conn: NWConnection, isHead: Bool) {
        fetchPlaylistText(upstream) { [weak self] text in
            guard let self = self else { conn.cancel(); return }
            guard let text = text else {
                self.respond(conn, status: 502, type: "text/plain", body: Data(), isHead: isHead)
                return
            }
            let p = self.port
            let isMedia = text.contains("#EXTINF")
            if isMedia {
                self.registerMediaPlaylist(text, upstream: upstream)
                self.currentPlaylist = upstream.absoluteString
                if self.lastIndexForPlaylist[upstream.absoluteString] == nil {
                    self.lastIndexForPlaylist[upstream.absoluteString] = -1
                }
                self.schedulePrefetch()
            }
            let rewritten = self.rewrite(text, upstream: upstream, isMedia: isMedia, port: p)
            self.respond(conn, status: 200, type: "application/vnd.apple.mpegurl", body: Data(rewritten.utf8), isHead: isHead)
        }
    }

    private func rewrite(_ text: String, upstream: URL, isMedia: Bool, port: UInt16) -> String {
        var out: [String] = []
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { out.append(""); continue }
            if line.hasPrefix("#") {
                if line.contains("URI=\"") {
                    let isPlaylistRef = line.hasPrefix("#EXT-X-MEDIA") || line.hasPrefix("#EXT-X-I-FRAME-STREAM-INF")
                    out.append(rewriteURIAttribute(line, upstream: upstream, kind: isPlaylistRef ? "p" : "s", port: port))
                } else {
                    out.append(line)
                }
                continue
            }
            guard let abs = URL(string: line, relativeTo: upstream)?.absoluteURL else { out.append(line); continue }
            let isPlaylist = !isMedia || abs.path.lowercased().hasSuffix(".m3u8")
            out.append(makeProxyURL(kind: isPlaylist ? "p" : "s", upstream: abs, port: port).absoluteString)
        }
        return out.joined(separator: "\n")
    }

    private func rewriteURIAttribute(_ line: String, upstream: URL, kind: String, port: UInt16) -> String {
        guard let start = line.range(of: "URI=\"") else { return line }
        let rest = line[start.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return line }
        let uri = String(rest[..<end])
        guard let abs = URL(string: uri, relativeTo: upstream)?.absoluteURL else { return line }
        let proxied = makeProxyURL(kind: kind, upstream: abs, port: port).absoluteString
        return String(line[..<start.upperBound]) + proxied + String(rest[end...])
    }

    // MARK: - Segments

    private func serveSegment(_ upstream: URL, conn: NWConnection, isHead: Bool, range: String?) {
        let key = cacheKey(for: upstream)
        noteSegmentRequested(key)
        let type = contentType(for: upstream)

        if let data = readCached(key) {
            respondWithRange(conn, data: data, type: type, range: range, isHead: isHead)
            schedulePrefetch()
            return
        }
        fetchSegment(upstream, key: key, priority: URLSessionTask.highPriority) { [weak self] data, _ in
            guard let self = self else { conn.cancel(); return }
            if let data = data {
                self.respondWithRange(conn, data: data, type: type, range: range, isHead: isHead)
            } else {
                self.respond(conn, status: 502, type: "text/plain", body: Data(), isHead: isHead)
            }
        }
        schedulePrefetch()
    }

    private func noteSegmentRequested(_ key: String) {
        guard let loc = segmentLocation[key] else { return }
        currentPlaylist = loc.playlist
        lastIndexForPlaylist[loc.playlist] = loc.index
    }

    private func fetchSegment(_ upstream: URL, key: String, priority: Float, completion: @escaping (Data?, String?) -> Void) {
        if inflightTasks[key] != nil {
            inflightWaiters[key, default: []].append(completion)
            if priority > URLSessionTask.defaultPriority {
                inflightTasks[key]?.priority = priority
                prefetchKeys.remove(key)
            }
            return
        }
        inflightWaiters[key] = [completion]
        if priority > URLSessionTask.defaultPriority { prefetchKeys.remove(key) }

        var req = URLRequest(url: upstream)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://fr.pornhub.com/", forHTTPHeaderField: "Referer")
        req.timeoutInterval = 15
        let task = session.dataTask(with: req) { [weak self] data, response, error in
            guard let self = self else { return }
            self.queue.async {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let ok = error == nil && (200..<300).contains(status) && (data?.isEmpty == false)
                let waiters = self.inflightWaiters.removeValue(forKey: key) ?? []
                self.inflightTasks.removeValue(forKey: key)
                self.prefetchKeys.remove(key)
                if ok, let d = data {
                    self.store(d, key: key)
                    self.averageSegmentSize = (self.averageSegmentSize * 7 + d.count) / 8
                    for w in waiters { w(d, nil) }
                } else {
                    let msg = error?.localizedDescription ?? "HTTP \(status)"
                    for w in waiters { w(nil, msg) }
                }
                self.schedulePrefetch()
            }
        }
        task.priority = priority
        inflightTasks[key] = task
        task.resume()
    }

    private func schedulePrefetch() {
        let budget = limitBytes
        guard budget > 0, let pk = currentPlaylist, let segs = playlistSegments[pk], !segs.isEmpty else { return }
        var active = prefetchKeys.filter { inflightTasks[$0] != nil }.count
        guard active < maxConcurrentPrefetch else { return }

        let start = max(0, (lastIndexForPlaylist[pk] ?? -1) + 1)
        var ahead = 0
        var i = start
        while i < segs.count, ahead < budget, active < maxConcurrentPrefetch {
            let u = segs[i]
            let k = cacheKey(for: u)
            if let entry = diskIndex[k] {
                ahead += entry.size
            } else if inflightTasks[k] != nil {
                ahead += averageSegmentSize
            } else {
                prefetchKeys.insert(k)
                active += 1
                ahead += averageSegmentSize
                fetchSegment(u, key: k, priority: URLSessionTask.lowPriority) { _, _ in }
            }
            i += 1
        }
    }

    // MARK: - Disk cache

    private func loadIndexIfNeeded() {
        guard !didLoadIndex else { return }
        didLoadIndex = true
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: keys) else { return }
        var total = 0
        for f in files {
            let vals = try? f.resourceValues(forKeys: Set(keys))
            let size = vals?.fileSize ?? 0
            let date = vals?.contentModificationDate ?? Date.distantPast
            diskIndex[f.lastPathComponent] = (size, date)
            total += size
        }
        diskUsage = total
        evictIfNeeded()
    }

    private func fileURL(for key: String) -> URL {
        cacheDir.appendingPathComponent(key)
    }

    private func readCached(_ key: String) -> Data? {
        guard diskIndex[key] != nil else { return nil }
        let url = fileURL(for: key)
        // V43.3 : le cache de pré-téléchargement est chiffré sur le disque.
        guard let stored = try? Data(contentsOf: url, options: .mappedIfSafe), !stored.isEmpty,
              let data = MediaVault.isSealed(stored) ? MediaVault.open(stored) : stored, !data.isEmpty else {
            if let e = diskIndex.removeValue(forKey: key) { diskUsage -= e.size }
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        let now = Date()
        diskIndex[key] = (data.count, now)
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
        return data
    }

    private func store(_ data: Data, key: String) {
        guard limitBytes > 0 else { return }
        let url = fileURL(for: key)
        do {
            guard let sealed = MediaVault.seal(data) else { return }
            try sealed.write(to: url, options: .atomic)
            if let old = diskIndex[key] { diskUsage -= old.size }
            diskIndex[key] = (data.count, Date())
            diskUsage += data.count
            evictIfNeeded()
        } catch {
            // Disque plein : on vide la moitié la plus ancienne du cache.
            evict(toTarget: diskUsage / 2)
        }
    }

    private func evictIfNeeded() {
        let cap = limitBytes
        if diskUsage > cap { evict(toTarget: cap) }
    }

    private func evict(toTarget target: Int) {
        guard diskUsage > target else { return }
        let protectedKeys: Set<String> = {
            guard let pk = currentPlaylist, let segs = playlistSegments[pk] else { return [] }
            let idx = min(segs.count, max(0, lastIndexForPlaylist[pk] ?? 0))
            let upper = min(segs.count, idx + 3)
            guard idx < upper else { return [] }
            return Set(segs[idx..<upper].map { cacheKey(for: $0) })
        }()
        let sorted = diskIndex.sorted { $0.value.access < $1.value.access }
        for (k, v) in sorted {
            if diskUsage <= target { break }
            if protectedKeys.contains(k) && target > 0 { continue }
            try? FileManager.default.removeItem(at: fileURL(for: k))
            diskIndex.removeValue(forKey: k)
            diskUsage -= v.size
        }
        if diskUsage < 0 { diskUsage = 0 }
    }

    /// Clé stable : ignore la signature CDN (qui change à chaque chargement de page).
    private func cacheKey(for url: URL) -> String {
        var basis = url.absoluteString
        if let r = url.path.range(of: "/videos/") {
            basis = (url.host ?? "") + String(url.path[r.lowerBound...])
        } else if let r = url.path.range(of: "/hls/") {
            basis = String(url.path[r.lowerBound...])
        }
        let digest = SHA256.hash(data: Data(basis.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - URL encoding helpers

    private func makeProxyURL(kind: String, upstream: URL, port: UInt16) -> URL {
        let b64 = Data(upstream.absoluteString.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let ext = kind == "p" ? "index.m3u8" : ("seg." + fileExtension(for: upstream))
        return URL(string: "http://127.0.0.1:\(port)/\(kind)/\(b64)/\(ext)")!
    }

    private func decodeUpstream(_ token: String) -> URL? {
        var s = token.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        guard let d = Data(base64Encoded: s), let str = String(data: d, encoding: .utf8) else { return nil }
        return URL(string: str)
    }

    private func fileExtension(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        return ext.isEmpty ? "ts" : ext
    }

    private func contentType(for url: URL) -> String {
        switch fileExtension(for: url) {
        case "ts": return "video/mp2t"
        case "m4s", "mp4", "m4v": return "video/mp4"
        case "aac": return "audio/aac"
        case "m4a": return "audio/mp4"
        case "vtt": return "text/vtt"
        default: return "application/octet-stream"
        }
    }

    // MARK: - HTTP responses

    private func respondWithRange(_ conn: NWConnection, data: Data, type: String, range: String?, isHead: Bool) {
        let total = data.count
        if let range = range, range.lowercased().hasPrefix("bytes="), total > 0 {
            let spec = range.dropFirst(6).split(separator: ",").first.map(String.init) ?? ""
            let bounds = spec.split(separator: "-", omittingEmptySubsequences: false).map { String($0).trimmingCharacters(in: .whitespaces) }
            var start = 0
            var end = total - 1
            if bounds.count == 2 {
                if bounds[0].isEmpty, let suffix = Int(bounds[1]) {
                    start = max(0, total - suffix)
                } else {
                    start = Int(bounds[0]) ?? 0
                    if let e = Int(bounds[1]) { end = min(e, total - 1) }
                }
            }
            if start <= end, start < total {
                let slice = data.subdata(in: start..<(end + 1))
                let extra = "Content-Range: bytes \(start)-\(end)/\(total)\r\n"
                respond(conn, status: 206, type: type, body: slice, isHead: isHead, extraHeaders: extra)
                return
            }
            respond(conn, status: 416, type: type, body: Data(), isHead: isHead, extraHeaders: "Content-Range: bytes */\(total)\r\n")
            return
        }
        respond(conn, status: 200, type: type, body: data, isHead: isHead)
    }

    private func respond(_ conn: NWConnection, status: Int, type: String, body: Data, isHead: Bool, extraHeaders: String = "") {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 206: reason = "Partial Content"
        case 400: reason = "Bad Request"
        case 404: reason = "Not Found"
        case 416: reason = "Range Not Satisfiable"
        default: reason = "Bad Gateway"
        }
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        head += "Content-Type: \(type)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Accept-Ranges: bytes\r\n"
        head += "Cache-Control: no-cache\r\n"
        head += extraHeaders
        head += "Connection: close\r\n\r\n"
        var payload = Data(head.utf8)
        if !isHead { payload.append(body) }
        conn.send(content: payload, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }
}
