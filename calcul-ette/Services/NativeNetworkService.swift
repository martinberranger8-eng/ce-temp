//
//  NativeNetworkService.swift
//  calcul'ette
//
//  V28: Native replacement for Alamofire - zero dependencies
//

import Foundation
import UIKit
import Network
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
// MARK: - Réseau Tor (4.5.3) — client Tor embarqué, REMPLACE le VPN : tout le trafic y passe
// Patterns validés par OnionBrowser 3.5 (TorManager.swift) : SocksPort auto + écoute réelle
// interrogée au contrôleur, réutilisation du client via TorThread.activeThread, proxy
// NWEndpoint iOS 17+.
// 4.5.7 — cause racine de TOUS les échecs « _GenericObjCError 0 » depuis 4.5.0 trouvée dans
// TORController.m (v409.15.1) : les initialisateurs appellent [self connect:nil] LUI-MÊME
// (lignes 58/73), donc un connect() explicite ensuite tombe sur « if (_channel) return NO; »
// qui ne renseigne AUCUNE erreur → Foundation._GenericObjCError erreur 0. On n'appelle plus
// JAMAIS connect() : chaque essai crée un contrôleur NEUF et isConnected fait foi.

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

    private static let modeKey = "torMode_V45"
    private static let progressBannerID = "tor-progress"
    private static let okBannerID = "tor-progress-ok"
    private static let failBannerID = "tor-progress-fail"

    private(set) var mode: Mode = .off
    private(set) var state: State = .off
    /// Port SOCKS réellement ouvert par tor (choisi par le système via « SocksPort auto »).
    private(set) var socksPort: Int?
    private(set) var torLogTail: [String] = []
    private var lastShownPct = -1
    private var lastProxyReady = false
    private var circuitsWereEstablished = false

    private static var activeProxy: [AnyHashable: Any]?
    private static var activeProxyConfigurations: [Any]?
    private static var proxyReady = false

    private var thread: TorThread?
    private var controller: TorController?
    private var configuration: TorConfiguration?
    private var progressObserver: Any?
    private var circuitObserver: Any?
    private var attachInFlight = false
    private var guardTimer: DispatchSourceTimer?
    private var guardDeadline = DispatchTime.now()
    private var guardHups = 0
    private var restartPending = false

    /// Session partagée réacheminée (compte, scraping ponctuel, vignettes hors ligne…).
    private(set) var sharedSession: URLSession = URLSession(configuration: TorService.sharedConfig())

    static let shared = TorService()

    private init() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(onTorStateChanged), name: .torStateChanged, object: nil)
        // Le leurre calculatrice ne doit rien montrer : on masque la bannière dès le verrouillage
        // et on la réaffiche au déverrouillage si Tor se connecte toujours.
        nc.addObserver(self, selector: #selector(onAppLockChanged), name: .didEngageAppLock, object: nil)
        nc.addObserver(self, selector: #selector(onAppLockChanged), name: .didUnlockApp, object: nil)
    }

    @objc private func onTorStateChanged() {
        syncProxySession()
        presentStateBanner()
    }

    @objc private func onAppLockChanged() {
        if AppLockManager.shared.isLocked {
            TopBannerCenter.shared.dismiss(id: TorService.progressBannerID)
            TopBannerCenter.shared.dismiss(id: TorService.okBannerID)
            TopBannerCenter.shared.dismiss(id: TorService.failBannerID)
        } else {
            presentStateBanner()
        }
    }

    /// Ne reconstruit la session partagée QUE quand la disponibilité du proxy change
    /// (les événements BOOTSTRAP arrivent très souvent : éviter de recréer la session à chaque fois).
    private func syncProxySession() {
        let ready = TorService.proxyReady
        guard ready != lastProxyReady else { return }
        lastProxyReady = ready
        let old = sharedSession
        sharedSession = URLSession(configuration: TorService.sharedConfig())
        old.finishTasksAndInvalidate()
    }

    private static func sharedConfig() -> URLSessionConfiguration {
        let cfg = URLSessionConfiguration.default
        apply(to: cfg, route: .api)
        return cfg
    }

    // MARK: Routage des sessions

    /// Tor activé = TOUT le trafic avant-plan via le proxy SOCKS5 local.
    /// Les noms d'hôte transitent par le proxy : la résolution DNS est faite par Tor.
    /// (Les sessions d'arrière-plan iOS ignorent le proxy : téléchargements hors ligne en direct.)
    static func apply(to config: URLSessionConfiguration, route: Route) {
        let m = Mode(rawValue: UserDefaults.standard.string(forKey: modeKey) ?? "") ?? .off
        guard m == .on, proxyReady else { return }
        if #available(iOS 17.0, *), let cfgs = activeProxyConfigurations as? [ProxyConfiguration] {
            config.proxyConfigurations = cfgs
        }
        if let proxy = activeProxy {
            config.connectionProxyDictionary = proxy
        }
    }

    /// Construit le proxy SOCKS5 vers l'écoute réelle de tor.
    private static func socksProxyDictionary(port: Int) -> [AnyHashable: Any] {
        // Valeurs des constantes CFNetwork (non exposées en Swift) :
        // kCFStreamPropertySOCKSProxyHost / Port / Version + kCFStreamSocketSOCKSVersion5
        [
            "kCFStreamPropertySOCKSProxyHost" as AnyHashable: "127.0.0.1",
            "kCFStreamPropertySOCKSProxyPort" as AnyHashable: port,
            "kCFStreamPropertySOCKSProxyVersion" as AnyHashable: "kCFStreamSocketSOCKSVersion5"
        ]
    }

    @available(iOS 17.0, *)
    private static func socksProxyConfigurations(port: Int) -> [ProxyConfiguration]? {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else { return nil }
        let endpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)
        return [ProxyConfiguration(socksv5Proxy: endpoint)]
    }

    // MARK: Bannière de progression (jamais dans le leurre calculatrice)

    private func presentStateBanner() {
        guard !AppLockManager.shared.isLocked else { return }
        switch state {
        case .bootstrapping(let pct):
            // Pas trop de clignotements : on rafraîchit la bannière tous les ~20 % (+ le départ).
            let step = (pct / 20) * 20
            guard lastShownPct < 0 || step != lastShownPct else { return }
            lastShownPct = step
            TopBannerCenter.shared.dismiss(id: TorService.failBannerID)
            TopBannerCenter.shared.show(
                id: TorService.progressBannerID,
                style: .info,
                title: "Connexion à Tor — \(pct) %",
                message: "Tor remplace le VPN : tout le trafic de l'app passera par le réseau dès la connexion. Le premier démarrage peut prendre 1 à 3 minutes.",
                actions: [],
                autoHide: nil
            )
        case .ready:
            lastShownPct = -1
            TopBannerCenter.shared.dismiss(id: TorService.progressBannerID)
            TopBannerCenter.shared.dismiss(id: TorService.failBannerID)
            TopBannerCenter.shared.show(
                id: TorService.okBannerID,
                style: .success,
                title: "Tor connecté ✓",
                message: "Tout le trafic de l'app passe désormais par le réseau Tor.",
                actions: [],
                autoHide: 3
            )
        case .failed:
            lastShownPct = -1
            TopBannerCenter.shared.dismiss(id: TorService.progressBannerID)
            TopBannerCenter.shared.show(
                id: TorService.failBannerID,
                style: .warning,
                title: "Tor : échec de connexion",
                message: "Diagnostic complet (avec copie du rapport) dans Réglages › VPN externe › État de Tor.",
                actions: [],
                autoHide: 7
            )
        default:
            lastShownPct = -1
            TopBannerCenter.shared.dismiss(id: TorService.progressBannerID)
            TopBannerCenter.shared.dismiss(id: TorService.failBannerID)
            TopBannerCenter.shared.dismiss(id: TorService.okBannerID)
        }
    }

    // MARK: Cycle de vie

    func startupIfNeeded() {
        let stored = Mode(rawValue: UserDefaults.standard.string(forKey: TorService.modeKey) ?? "") ?? .off
        mode = stored
        if stored == .off {
            TorService.activeProxy = nil
            TorService.activeProxyConfigurations = nil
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
            // Désactivation : on coupe le routage immédiatement mais on LAISSE le client Tor
            // tourner en arrière-plan (réactivation instantanée, et évite tout double démarrage).
            TorService.activeProxy = nil
            TorService.activeProxyConfigurations = nil
            TorService.proxyReady = false
            state = .off
            NotificationCenter.default.post(name: .torStateChanged, object: nil)
        } else {
            if thread != nil, thread?.isExecuting == true, circuitsWereEstablished,
               let port = socksPort {
                // Client déjà chaud (n'importe quelle instance vivante) : réactiver le routage.
                TorService.activateProxy(port: port)
                state = .ready
                NotificationCenter.default.post(name: .torStateChanged, object: nil)
            } else {
                startTor()
            }
        }
    }

    private static func activateProxy(port: Int) {
        activeProxy = socksProxyDictionary(port: port)
        if #available(iOS 17.0, *) {
            activeProxyConfigurations = socksProxyConfigurations(port: port)
        } else {
            activeProxyConfigurations = nil
        }
        proxyReady = true
    }

    /// Arrêt complet + redémarrage du client Tor (bouton « Relancer Tor »).
    func restartTor() {
        guard !restartPending else { return }
        restartPending = true
        stopTor()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self = self else { return }
            self.restartPending = false
            guard self.mode != .off else { return }
            self.startTor()
        }
    }

    /// Nouveaux circuits Tor (sortie différente), sans couper le client.
    func newIdentity() {
        controller?.resetConnection { _ in }
    }

    private func startTor() {
        guard !restartPending else { return }

        // Un client Tor tourne déjà dans ce processus (application relancée dans
        // LiveContainer, rebascule Off/On…) : on le RÉUTILISE au lieu d'en lancer un
        // second — un second bind du port ferait mourir tor (exit) et donc l'app.
        if let existing = thread, existing.isExecuting {
            attachController()
            return
        }
        if let active = TorThread.active, active.isExecuting {
            // Thread démarré par une instance précédente du même processus.
            thread = active
            attachController()
            return
        }

        TorService.proxyReady = false
        TorService.activeProxy = nil
        TorService.activeProxyConfigurations = nil
        torLogTail = []
        lastShownPct = -1
        socksPort = nil
        state = .idle
        NotificationCenter.default.post(name: .torStateChanged, object: nil)

        let conf = TorConfiguration()
        conf.ignoreMissingTorrc = true
        conf.cookieAuthentication = true
        conf.autoControlPort = true
        conf.clientOnly = true
        conf.avoidDiskWrites = true
        // IMPORTANT : chemin SANS espace. Un espace dans les chemins passés à tor rend
        // sa configuration invalide → tor appelle exit() et tue le processus.
        conf.dataDirectory = TorService.dataDirectory()
        conf.clientAuthDirectory = TorService.authDirectory()
        let logURL = TorService.dataDirectory().appendingPathComponent("tor.log")
        try? FileManager.default.removeItem(at: logURL)
        // SocksPort « auto » (comme OnionBrowser) : le système choisit un port libre.
        // Un port FIXE ferait mourir tor si l'écoute existe déjà (relance dans le même
        // processus LiveContainer) → crash. Le port réel est interrogé au contrôleur.
        conf.options = [
            "SocksPort": "auto",
            "Log": "notice file \(logURL.path)",
            "LogMessageDomains": "1",
            "SafeLogging": "1"
        ]
        configuration = conf

        let t = TorThread(configuration: conf)
        thread = t
        t.start()

        attachController()
        startGuard()
    }

    private func stopTor() {
        stopGuard()
        attachInFlight = false
        if let obs = progressObserver { controller?.removeObserver(obs) }
        if let obs = circuitObserver { controller?.removeObserver(obs) }
        progressObserver = nil
        circuitObserver = nil
        // TORController.disconnect envoie SIGNAL SHUTDOWN à tor avant de fermer le canal.
        controller?.disconnect()
        controller = nil
        thread?.cancel()
        thread = nil
        configuration = nil
        TorService.activeProxy = nil
        TorService.activeProxyConfigurations = nil
        TorService.proxyReady = false
        socksPort = nil
        circuitsWereEstablished = false
        state = .off
        NotificationCenter.default.post(name: .torStateChanged, object: nil)
    }

    private func notifyState() {
        NotificationCenter.default.post(name: .torStateChanged, object: nil)
    }

    /// Dossier de données Tor : `Library/TorData` (sans espace, persistant, hors « Fichiers »).
    private static func dataDirectory() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("TorData", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        return dir
    }

    private static func authDirectory() -> URL {
        let dir = dataDirectory().appendingPathComponent("ClientAuth", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        return dir
    }

    // MARK: Contrôle Tor

    /// Connexion au port de contrôle — TOUJOURS en arrière-plan (jamais de sleep sur le main).
    ///
    /// ⚠️ LE POD CONNECTE LUI-MÊME DÈS L'INIT : TORController.m (v409.15.1, lignes 58/73)
    /// appelle `[self connect:nil]` dans initWithSocketURL: et initWithSocketHost:port:
    /// (donc aussi initWithControlPortFile:). Un appel explicite à connect() ensuite tombe
    /// sur « if (_channel) return NO; » qui ne renseigne AUCUNE erreur → en Swift :
    /// Foundation._GenericObjCError erreur 0. C'était LA cause de tous les échecs
    /// 4.5.0→4.5.6 (le journal montrait bien « New control connection opened » : c'était la
    /// connexion de l'INIT, et notre connectWithRetries retentait 3 fois sur ce contrôleur
    /// déjà connecté). → On ne fait plus JAMAIS appel à connect() : chaque essai crée un
    /// contrôleur NEUF (son init tente la connexion) et isConnected fait foi.
    private func attachController() {
        guard !attachInFlight else { return }
        attachInFlight = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            // L'endpoint est RE-LU à chaque essai : le port du journal (courent — tor.log
            // est recréé à chaque démarrage) prime sur le fichier (qui peut être périmé
            // d'une exécution précédente) ; un port périmé ne coûte donc que 0,5 s.
            var connected: TorController?
            for _ in 0 ..< 60 { // 30 s : le listener apparaît en < 1 s, marge large
                guard self.mode != .off, !self.restartPending else {
                    self.finishAttach()
                    return
                }
                if let endpoint = TorService.readControlEndpoint(from: self.configuration?.controlPortFile) {
                    let c: TorController
                    switch endpoint {
                    case .tcp(let host, let port):
                        c = TorController(socketHost: host, port: port)
                    case .unixSocket(let url):
                        c = TorController(socketURL: url)
                    }
                    if c.isConnected { // la connexion TCP a été faite par l'init du pod
                        connected = c
                        break
                    }
                }
                Thread.sleep(forTimeInterval: 0.5)
            }
            guard let c = connected else {
                let raw = self.configuration?.controlPortFile
                    .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
                    .map { String($0.prefix(80)) } ?? "(absent)"
                DispatchQueue.main.async {
                    self.handleStartupFailure(reason: "connexion au port de contrôle impossible après 30 s (fichier: \(raw))")
                }
                return
            }
            DispatchQueue.main.async { self.controller = c }

            // Le cookie peut apparaître BIEN après le listener (appareil lent, premier
            // lancement) : jusqu'à 10 s d'essais. TORConfiguration.cookie relit le fichier
            // control_auth_cookie à chaque appel ; lecture directe du même chemin en filet.
            var cookie: Data?
            var cookieBytes = 0
            let cookieFileURL = TorService.dataDirectory().appendingPathComponent("control_auth_cookie")
            for _ in 0 ..< 20 {
                guard self.mode != .off, !self.restartPending else {
                    self.finishAttach()
                    return
                }
                cookie = self.configuration?.cookie
                if cookie == nil || cookie!.isEmpty {
                    cookie = try? Data(contentsOf: cookieFileURL)
                }
                if let ck = cookie, !ck.isEmpty {
                    cookieBytes = ck.count
                    break
                }
                Thread.sleep(forTimeInterval: 0.5)
            }
            guard let cookie = cookie, !cookie.isEmpty else {
                DispatchQueue.main.async {
                    self.handleStartupFailure(reason: "cookie de contrôle illisible après 10 s (fichier control_auth_cookie absent du dossier Tor)")
                }
                return
            }
            c.authenticate(with: cookie) { [weak self] success, _ in
                guard let self = self else { return }
                guard success else {
                    DispatchQueue.main.async {
                        self.handleStartupFailure(reason: "authentification au port de contrôle refusée (cookie lu : \(cookieBytes) octets)")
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
                    DispatchQueue.main.async { self.markReady(controller: c) }
                })
                DispatchQueue.main.async {
                    self.finishAttach()
                    self.state = .bootstrapping(0)
                    self.notifyState()
                    self.startGuard()
                }
            }
        }
    }

    private func finishAttach() {
        attachInFlight = false
    }

    /// Lecture et VALIDATION du point de contrôle (le framework parse sans valider : un
    /// fichier vide produisait un contrôleur sans hôte/port).
    /// 1) LE JOURNAL D'ABORD : « Control listener listening on port X » — garanti de la
    ///    session COURANTE puisque tor.log est supprimé avant chaque démarrage.
    /// 2) Le fichier écrit par tor ensuite : « PORT=127.0.0.1:57070 » / « UNIX_PORT=/chemin »,
    ///    validé (port UInt16 > 0) — il peut être périmé d'une exécution précédente.
    static func readControlEndpoint(from file: URL?) -> ControlEndpoint? {
        // 1) Journal : port réel de la session courante.
        for line in readLogTail(maxLines: 200).reversed() {
            if let range = line.range(of: "Control listener listening on port ") {
                let digits = line[range.upperBound...].prefix { $0.isNumber }
                if let port = UInt16(digits), port > 0 {
                    return .tcp("127.0.0.1", port)
                }
            }
        }
        // 2) Fichier de contrôle, validé.
        if let file = file, let content = try? String(contentsOf: file, encoding: .utf8) {
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                if let unixRange = trimmed.range(of: "UNIX_PORT=") {
                    let path = String(trimmed[unixRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !path.isEmpty {
                        return .unixSocket(URL(fileURLWithPath: path))
                    }
                }
                if let portRange = trimmed.range(of: "PORT=") {
                    let addr = trimmed[portRange.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                    let parts = addr.split(separator: ":")
                    if let last = parts.last, let port = UInt16(last), port > 0 {
                        let host = String(parts.first ?? "127.0.0.1")
                        return .tcp(host.isEmpty ? "127.0.0.1" : host, port)
                    }
                }
            }
        }
        return nil
    }

    enum ControlEndpoint {
        case tcp(String, UInt16)
        case unixSocket(URL)
    }

    private func handleStartupFailure(reason: String) {
        // Tout arrêter NET : avant 4.5.7, le garde-fou continuait de tourner après l'échec
        // et ré-affichait le bandeau toutes les 30 s (« bandeaux sans arrêt »), et le
        // contrôleur restait retenu — toute nouvelle tentative était un no-op silencieux
        // (d'où « obligé de relancer l'app »).
        stopGuard()
        attachInFlight = false
        if let c = controller {
            if let obs = progressObserver { c.removeObserver(obs) }
            if let obs = circuitObserver { c.removeObserver(obs) }
        }
        progressObserver = nil
        circuitObserver = nil
        controller = nil
        torLogTail = TorService.readLogTail()
        // Garder la RAISON de l'échec (l'étape exacte) : la dernière ligne du journal
        // n'est pas forcément la cause (souvent un simple « control connection opened »).
        state = .failed(reason)
        notifyState()
    }

    // (4.5.7) L'ancien attachController(endpoint:) + connectWithRetries sont supprimés :
    // ils rappelaient connect() sur un contrôleur que l'INIT du pod avait déjà connecté
    // (« if (_channel) return NO; » sans NSError → _GenericObjCError 0 ×3). Voir
    // attachController() ci-dessus : plus aucun appel à connect() nulle part.

    private func markReady(controller c: TorController) {
        guard !TorService.proxyReady else { return }
        // Port SOCKS réel choisi par tor (« SocksPort auto ») : il est dans le journal —
        // « Opened Socks listener on 127.0.0.1:XXXXX » (format garanti par tor).
        resolveSocksPort(attempt: 0)
    }

    private func resolveSocksPort(attempt: Int) {
        var port: Int?
        let log = TorService.readLogTail(maxLines: 200)
        for line in log.reversed() {
            if let range = line.range(of: "Opened Socks listener on 127.0.0.1:") {
                let digits = line[range.upperBound...].prefix { $0.isNumber }
                if let p = Int(digits), p > 0 {
                    port = p
                    break
                }
            }
        }
        if let resolved = port {
            self.socksPort = resolved
            self.circuitsWereEstablished = true
            TorService.activateProxy(port: resolved)
            self.stopGuard()
            self.state = .ready
            self.notifyState()
            return
        }
        if attempt >= 10 {
            handleStartupFailure(reason: "écoute SOCKS introuvable dans le journal")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.resolveSocksPort(attempt: attempt + 1)
        }
    }

    // MARK: Garde-fou anti-blocage (HUP si le bootstrap stagne, échec après 2 HUP)

    private func startGuard() {
        stopGuard()
        guardDeadline = DispatchTime.now() + 30
        guardHups = 0
        let src = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        src.schedule(deadline: .now() + 3, repeating: 3)
        src.setEventHandler { [weak self] in
            guard let self = self else { return }
            if self.state.isHealthy {
                DispatchQueue.main.async { self.stopGuard() }
                return
            }
            guard DispatchTime.now() > self.guardDeadline else { return }
            switch self.state {
            case .bootstrapping:
                // Bootstrap en cours : relance interne (HUP) si rien ne progresse.
                if self.controller != nil, !self.restartPending {
                    if self.guardHups >= 4 {
                        DispatchQueue.main.async {
                            self.handleStartupFailure(reason: "bootstrap bloqué (aucun progrès après 4 relances internes, ~2,5 min)")
                        }
                        return
                    }
                    self.controller?.setConfForKey("DisableNetwork", withValue: "1")
                    self.controller?.setConfForKey("DisableNetwork", withValue: "0")
                    self.guardHups += 1
                    self.guardDeadline = DispatchTime.now() + 30
                }
            case .failed:
                // Échec acté : le garde-fou se coupe — avant 4.5.7 il tournait encore
                // après l'échec et ré-affichait le bandeau toutes les 30 s.
                DispatchQueue.main.async { self.stopGuard() }
            default:
                break // .idle (attach en cours, borné et auto-signalé) / .off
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

    static func readLogTail(maxLines: Int = 60) -> [String] {
        let logURL = dataDirectory().appendingPathComponent("tor.log")
        guard let raw = try? String(contentsOf: logURL, encoding: .utf8) else { return [] }
        let lines = raw.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return Array(lines.suffix(maxLines))
    }

    var diagnosticText: String {
        var lines: [String] = []
        lines.append("Mode : \(mode.label)")
        lines.append("État : \(state.label)")
        if case .failed(let reason) = state {
            lines.append("Étape en échec : \(reason)")
        }
        let portDesc = socksPort.map { "127.0.0.1:\($0) — \(TorService.proxyReady ? "actif" : "inactif")" } ?? "(non résolu)"
        lines.append("Proxy SOCKS5 local : \(portDesc)")
        lines.append("Client Tor : \(thread?.isExecuting == true ? "en vie" : "arrêté")")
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
