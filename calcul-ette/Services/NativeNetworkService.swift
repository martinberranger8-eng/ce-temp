//
//  NativeNetworkService.swift
//  calcul'ette
//
//  V28: Native replacement for Alamofire - zero dependencies
//

import Foundation
import UIKit
import Tor

enum NetworkError: Error, LocalizedError {
    case invalidURL
    case noData
    case httpStatus(Int)
    case decoding(Error)
    case encoding(Error)
    
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid URL"
        case .noData: return "No data received"
        case .httpStatus(let code): return "HTTP Error: \(code)"
        case .decoding(let e): return "Decoding error: \(e.localizedDescription)"
        case .encoding(let e): return "Encoding error: \(e.localizedDescription)"
        }
    }
}

final class NativeNetworkService {
    static let shared = NativeNetworkService()
    
    private var session: URLSession { TorService.shared.sharedSession }
    private let defaultHeaders: [String: String]
    
    private init() {
        self.defaultHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1",
            "Accept": "application/json, text/html;q=0.9, */*;q=0.8"
        ]
    }
    
    func request(_ url: URL, method: String = "GET", headers: [String: String] = [:], body: Data? = nil) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.allHTTPHeaderFields = defaultHeaders.merging(headers) { _, new in new }
        request.httpBody = body
        
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw NetworkError.invalidURL
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw NetworkError.httpStatus(httpResponse.statusCode)
        }
        return (data, httpResponse)
    }
    
    func get(_ url: URL, headers: [String: String] = [:]) async throws -> Data {
        let (data, _) = try await request(url, method: "GET", headers: headers)
        return data
    }
    
    func post(_ url: URL, body: [String: String], headers: [String: String] = [:]) async throws -> Data {
        let formBody = body.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        let bodyData = formBody.data(using: .utf8)
        var combinedHeaders = headers
        combinedHeaders["Content-Type"] = "application/x-www-form-urlencoded; charset=UTF-8"
        let (data, _) = try await request(url, method: "POST", headers: combinedHeaders, body: bodyData)
        return data
    }
    
    func downloadImage(from url: URL) async throws -> UIImage? {
        let (data, response) = try await session.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode),
              let image = UIImage(data: data) else {
            return nil
        }
        return image
    }
}

extension String {
    func formEncoded() -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.~"))
        return self.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}
// MARK: - Réseau Tor (4.5.1) — client Tor embarqué, REMPLACE le VPN : tout le trafic y passe

extension Notification.Name {
    static let torStateChanged = Notification.Name("torStateChanged_V45")
}

final class TorService {

    enum Mode: String, CaseIterable {
        case off
        case on

        var label: String {
            switch self {
            case .off: return "Désactivé"
            case .on: return "Activé"
            }
        }

        var detail: String {
            switch self {
            case .off:
                return "Aucun trafic via Tor · la protection repose sur un VPN externe"
            case .on:
                return "Tout le trafic de l'app passe par Tor (remplace le VPN) · les téléchargements hors ligne restent en direct (limite iOS)"
            }
        }
    }

    enum State: Equatable {
        case off
        case idle
        case bootstrapping(Int)
        case ready
        case failed(String)

        var label: String {
            switch self {
            case .off: return "Désactivé"
            case .idle: return "Démarrage du client Tor…"
            case .bootstrapping(let pct): return "Connexion au réseau Tor… \(pct) %"
            case .ready: return "Connecté au réseau Tor ✓ (trafic protégé)"
            case .failed(let reason): return "Échec : \(reason)"
            }
        }

        var isHealthy: Bool {
            if case .ready = self { return true }
            return false
        }
    }

    /// Quels flux peuvent être routés (tout passe par Tor quand le mode est activé).
    enum Route {
        case api        // scraping, métadonnées, compte, traductions
        case image      // miniatures
        case media      // segments vidéo HLS / MP4
        case download   // sondes et téléchargements avant-plan
    }

    static let socksPort: Int = 39050
    private static let modeKey = "torMode_V45"

    private(set) var mode: Mode = .off
    private(set) var state: State = .off
    private(set) var torLogTail: [String] = []

    private static var activeProxy: [AnyHashable: Any]?
    private static var proxyReady = false

    private var thread: TorThread?
    private var controller: TorController?
    private var configuration: TorConfiguration?
    private var progressObserver: Any?
    private var circuitObserver: Any?
    private var pollWork: DispatchWorkItem?
    private var pollCount = 0
    private var guardTimer: DispatchSourceTimer?
    private var guardDeadline = DispatchTime.now()
    private var retryDone = false

    /// Session partagée réacheminée (compte, scraping ponctuel, vignettes hors ligne…).
    private(set) var sharedSession: URLSession = URLSession(configuration: TorService.sharedConfig())

    static let shared = TorService()

    private init() {
        NotificationCenter.default.addObserver(self, selector: #selector(onTorStateChanged), name: .torStateChanged, object: nil)
    }

    @objc private func onTorStateChanged() {
        rebuildSharedSession()
    }

    private static func sharedConfig() -> URLSessionConfiguration {
        let cfg = URLSessionConfiguration.default
        apply(to: cfg, route: .api)
        return cfg
    }

    private func rebuildSharedSession() {
        let old = sharedSession
        sharedSession = URLSession(configuration: TorService.sharedConfig())
        old.finishTasksAndInvalidate()
    }

    // MARK: Routage des sessions

    /// Tor activé = TOUT le trafic avant-plan via le proxy SOCKS5 local.
    /// Les noms d'hôte transitent par le proxy : la résolution DNS est faite par Tor.
    /// (Les sessions d'arrière-plan iOS ignorent le proxy : téléchargements hors ligne en direct.)
    static func apply(to config: URLSessionConfiguration, route: Route) {
        let m = Mode(rawValue: UserDefaults.standard.string(forKey: modeKey) ?? "") ?? .off
        guard m == .on, proxyReady, let proxy = activeProxy else { return }
        config.connectionProxyDictionary = proxy
    }

    private static func socksProxyDictionary() -> [AnyHashable: Any] {
        // Valeurs des constantes CFNetwork (non exposées en Swift) :
        // kCFStreamPropertySOCKSProxyHost / Port / Version + kCFStreamSocketSOCKSVersion5
        [
            "kCFStreamPropertySOCKSProxyHost" as AnyHashable: "127.0.0.1",
            "kCFStreamPropertySOCKSProxyPort" as AnyHashable: socksPort,
            "kCFStreamPropertySOCKSProxyVersion" as AnyHashable: "kCFStreamSocketSOCKSVersion5"
        ]
    }

    // MARK: Cycle de vie

    func startupIfNeeded() {
        let stored = Mode(rawValue: UserDefaults.standard.string(forKey: TorService.modeKey) ?? "") ?? .off
        mode = stored
        if stored == .off {
            TorService.activeProxy = nil
            TorService.proxyReady = false
            state = .off
            NotificationCenter.default.post(name: .torStateChanged, object: nil)
        } else {
            startTor()
        }
    }

    func setMode(_ newMode: Mode) {
        mode = newMode
        UserDefaults.standard.set(newMode.rawValue, forKey: TorService.modeKey)
        if newMode == .off {
            stopTor()
        } else {
            retryDone = false
            startTor()
        }
        NotificationCenter.default.post(name: .torStateChanged, object: nil)
    }

    /// Arrêt + redémarrage complet du client Tor.
    func restartTor() {
        stopTor()
        retryDone = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self = self, self.mode != .off else { return }
            self.startTor()
        }
    }

    /// Nouveaux circuits Tor (sortie différente), sans couper le client.
    func newIdentity() {
        controller?.resetConnection { _ in }
    }

    private func startTor() {
        guard thread == nil else { return } // déjà démarré
        TorService.proxyReady = false
        TorService.activeProxy = nil
        torLogTail = []
        state = .idle
        NotificationCenter.default.post(name: .torStateChanged, object: nil)

        let dir = TorService.dataDirectory()
        let logURL = dir.appendingPathComponent("tor.log")
        try? FileManager.default.removeItem(at: logURL)

        let conf = TorConfiguration()
        conf.ignoreMissingTorrc = true
        conf.cookieAuthentication = true
        conf.autoControlPort = true
        conf.clientOnly = true
        conf.avoidDiskWrites = true
        conf.dataDirectory = dir
        conf.logfile = logURL
        conf.options["SocksPort"] = "127.0.0.1:\(TorService.socksPort)"
        conf.options["Log"] = "notice file \(logURL.path)"
        configuration = conf

        let t = TorThread(configuration: conf)
        thread = t
        t.start()

        pollCount = 0
        scheduleControlPortPoll()
        startGuard()
    }

    private func stopTor() {
        stopGuard()
        pollWork?.cancel()
        pollWork = nil
        if let obs = progressObserver { controller?.removeObserver(obs) }
        if let obs = circuitObserver { controller?.removeObserver(obs) }
        progressObserver = nil
        circuitObserver = nil
        controller?.disconnect()
        controller = nil
        thread?.cancel()
        thread = nil
        configuration = nil
        TorService.activeProxy = nil
        TorService.proxyReady = false
        state = .off
        NotificationCenter.default.post(name: .torStateChanged, object: nil)
    }

    private func notifyState() {
        NotificationCenter.default.post(name: .torStateChanged, object: nil)
    }

    private static func dataDirectory() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("Tor", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        return dir
    }

    // MARK: Contrôle Tor

    private func scheduleControlPortPoll() {
        pollWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, let conf = self.configuration else { return }
            self.pollWork = nil
            guard self.mode != .off else { return }
            if let file = conf.controlPortFile, FileManager.default.fileExists(atPath: file.path) {
                self.connectController(conf: conf)
                return
            }
            if self.pollCount >= 40 { // 20 s : si le port n'apparaît pas, tor est mort
                self.handleStartupFailure(reason: "le client Tor n'a pas démarré")
                return
            }
            self.pollCount += 1
            self.scheduleControlPortPoll()
        }
        pollWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func handleStartupFailure(reason: String) {
        torLogTail = TorService.readLogTail()
        if !retryDone {
            retryDone = true
            state = .failed("\(reason) — relance automatique…")
            notifyState()
            restartTor()
        } else {
            let detail = torLogTail.last { !$0.isEmpty } ?? reason
            state = .failed(detail)
            notifyState()
        }
    }

    private func connectController(conf: TorConfiguration) {
        guard controller == nil, let file = conf.controlPortFile else { return }
        let c = TorController(controlPortFile: file)
        controller = c
        do {
            try c.connect()
        } catch {
            handleStartupFailure(reason: "port de contrôle (\(error.localizedDescription))")
            return
        }
        guard let cookie = conf.cookie else {
            handleStartupFailure(reason: "cookie de contrôle illisible")
            return
        }
        c.authenticate(with: cookie) { [weak self] success, _ in
            guard let self = self else { return }
            guard success else {
                DispatchQueue.main.async {
                    self.handleStartupFailure(reason: "authentification refusée")
                }
                return
            }
            self.progressObserver = c.addObserver(forStatusEvents: { [weak self] type, _, action, args in
                guard let self = self else { return false }
                if type == "STATUS_CLIENT", action == "BOOTSTRAP", !self.state.isHealthy {
                    let pct = Int(args?["PROGRESS"] ?? "") ?? 0
                    self.state = .bootstrapping(pct)
                    DispatchQueue.main.async { self.notifyState() }
                }
                return true
            })
            self.circuitObserver = c.addObserver(forCircuitEstablished: { [weak self] established in
                guard let self = self else { return }
                guard established else { return }
                DispatchQueue.main.async { self.markReady() }
            })
            DispatchQueue.main.async {
                self.state = .bootstrapping(0)
                self.notifyState()
            }
        }
    }

    private func markReady() {
        guard !TorService.proxyReady else { return }
        TorService.activeProxy = TorService.socksProxyDictionary()
        TorService.proxyReady = true
        stopGuard()
        state = .ready
        notifyState()
    }

    // MARK: Garde-fou anti-blocage (relance DisableNetwork si le bootstrap stagne)

    private func startGuard() {
        stopGuard()
        guardDeadline = DispatchTime.now() + 30
        let src = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        src.schedule(deadline: .now() + 3, repeating: 3)
        src.setEventHandler { [weak self] in
            guard let self = self else { return }
            if self.state.isHealthy {
                DispatchQueue.main.async { self.stopGuard() }
                return
            }
            if DispatchTime.now() > self.guardDeadline, self.controller != nil {
                self.controller?.setConfForKey("DisableNetwork", withValue: "1")
                self.controller?.setConfForKey("DisableNetwork", withValue: "0")
                self.guardDeadline = DispatchTime.now() + 30
            }
        }
        guardTimer = src
        src.resume()
    }

    private func stopGuard() {
        guardTimer?.cancel()
        guardTimer = nil
    }

    // MARK: Diagnostics (visibles dans l'app)

    static func readLogTail(maxLines: Int = 14) -> [String] {
        let dir = dataDirectory()
        let logURL = dir.appendingPathComponent("tor.log")
        guard let raw = try? String(contentsOf: logURL, encoding: .utf8) else { return [] }
        let lines = raw.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return Array(lines.suffix(maxLines))
    }

    var diagnosticText: String {
        var lines: [String] = []
        lines.append("Mode : \(mode.label)")
        lines.append("État : \(state.label)")
        lines.append("Proxy SOCKS5 local : 127.0.0.1:\(TorService.socksPort) — \(TorService.proxyReady ? "actif" : "inactif")")
        if case .failed = state {
            lines.append("Astuce : « Relancer Tor » ci-dessous après avoir vérifié la connexion internet.")
        }
        let tail = torLogTail.isEmpty ? TorService.readLogTail() : torLogTail
        lines.append("")
        if tail.isEmpty {
            lines.append("Journal Tor : (aucune sortie — le client n'a probablement pas pu démarrer)")
        } else {
            lines.append("Journal Tor (dernières lignes) :")
            lines.append(contentsOf: tail)
        }
        return lines.joined(separator: "\n")
    }
}
