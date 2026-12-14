//
//  VPNGuard_V41.swift
//  calcul'ette
//
//  V41 (bêta) :
//    - `NetworkStatus`   : état de la connexion (NWPathMonitor) — hors ligne, données mobiles…
//    - `VPNDetector`     : détecte si un VPN EXTERNE est actif (Mullvad, NordVPN, Proton VPN,
//                          Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard,
//                          OpenVPN Connect, IKEv2…) via les interfaces tunnel (utun/ipsec/ppp/tun/tap).
//    - `VPNGuard`        : la vérification se fait en arrière-plan dès l'ouverture (même avant le
//                          déverrouillage) ; si le VPN est déconnecté, l'alerte s'affiche juste APRÈS
//                          le déverrouillage. VPN connecté → aucun message.
//                          Prévient aussi si le VPN se coupe pendant l'utilisation.
//    - `TopBannerCenter` : bandeaux en haut de l'écran (VPN, hors ligne, téléchargement terminé…).
//

import UIKit
import Network
import Darwin

extension Notification.Name {
    static let didChangeNetworkStatus = Notification.Name("didChangeNetworkStatus_V41")
    static let didUpdateVPNStatus = Notification.Name("didUpdateVPNStatus_V41")
}

// MARK: - Connexion réseau

final class NetworkStatus {
    static let shared = NetworkStatus()

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "v41.network.monitor")
    private var started = false

    private(set) var isConnected = true
    private(set) var isExpensive = false
    private(set) var isCellular = false
    private(set) var hasReceivedFirstUpdate = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            let expensive = path.isExpensive
            let cellular = path.usesInterfaceType(.cellular) && !path.usesInterfaceType(.wifi)
            DispatchQueue.main.async {
                guard let self = self else { return }
                let changed = !self.hasReceivedFirstUpdate
                    || self.isConnected != connected
                    || self.isExpensive != expensive
                    || self.isCellular != cellular
                self.isConnected = connected
                self.isExpensive = expensive
                self.isCellular = cellular
                self.hasReceivedFirstUpdate = true
                // On notifie aussi sans changement visible : un VPN qui (dé)connecte modifie le chemin.
                NotificationCenter.default.post(name: .didChangeNetworkStatus, object: changed)
            }
        }
        monitor.start(queue: queue)
    }
}

// MARK: - Détection du VPN externe

struct VPNStatus {
    let isActive: Bool
    let interface: String?
    let address: String?
    let checkedAt: Date

    var shortDescription: String {
        guard isActive else { return "Déconnecté" }
        if let i = interface { return "Connecté · \(i)" }
        return "Connecté"
    }
}

enum VPNDetector {
    private static let tunnelPrefixes = ["utun", "ipsec", "ppp", "tun", "tap", "wg"]

    static func current() -> VPNStatus {
        // 1. Interfaces « scopées » du système (méthode classique)
        var scopedKeys: [String] = []
        if let unmanaged = CFNetworkCopySystemProxySettings(),
           let dict = unmanaged.takeRetainedValue() as? [String: Any],
           let scoped = dict["__SCOPED__"] as? [String: Any] {
            scopedKeys = Array(scoped.keys)
        }

        // 2. Interfaces tunnel avec une vraie adresse
        var candidates: [(name: String, address: String, isV4: Bool)] = []
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr {
            var ptr: UnsafeMutablePointer<ifaddrs>? = first
            while let p = ptr {
                defer { ptr = p.pointee.ifa_next }
                let flags = Int32(p.pointee.ifa_flags)
                guard (flags & IFF_UP) != 0, let sa = p.pointee.ifa_addr else { continue }
                let name = String(cString: p.pointee.ifa_name)
                guard tunnelPrefixes.contains(where: { name.hasPrefix($0) }) else { continue }
                let family = Int32(sa.pointee.sa_family)
                guard family == AF_INET || family == AF_INET6 else { continue }
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let len = socklen_t(family == AF_INET ? MemoryLayout<sockaddr_in>.size : MemoryLayout<sockaddr_in6>.size)
                guard getnameinfo(sa, len, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
                let addr = String(cString: host)
                let lower = addr.lowercased()
                if lower.hasPrefix("fe80") || lower == "::1" || addr.hasPrefix("127.") || addr.hasPrefix("169.254.") { continue }
                candidates.append((name, addr, family == AF_INET))
            }
            freeifaddrs(ifaddrPtr)
        }

        func isScoped(_ name: String) -> Bool {
            scopedKeys.contains { $0 == name || $0.hasPrefix(name) }
        }

        // utun / tun / tap / ppp / wg avec IPv4 → VPN (WireGuard, OpenVPN, NordLynx…)
        if let c = candidates.first(where: { $0.isV4 && !$0.name.hasPrefix("ipsec") }) {
            return VPNStatus(isActive: true, interface: c.name, address: c.address, checkedAt: Date())
        }
        // ipsec (IKEv2) seulement s'il est aussi déclaré par le système (évite les appels Wi-Fi)
        if let c = candidates.first(where: { $0.name.hasPrefix("ipsec") && isScoped($0.name) }) {
            return VPNStatus(isActive: true, interface: c.name, address: c.address, checkedAt: Date())
        }
        // Tunnel IPv6 uniquement : on exige la déclaration système
        if let c = candidates.first(where: { !$0.isV4 && isScoped($0.name) }) {
            return VPNStatus(isActive: true, interface: c.name, address: c.address, checkedAt: Date())
        }
        // Méthode classique : tap / tun / ppp / ipsec déclarés
        if let key = scopedKeys.first(where: { k in ["tap", "tun", "ppp", "ipsec"].contains { k.hasPrefix($0) } }) {
            return VPNStatus(isActive: true, interface: key, address: nil, checkedAt: Date())
        }
        return VPNStatus(isActive: false, interface: nil, address: nil, checkedAt: Date())
    }
}

// MARK: - Garde VPN

final class VPNGuard: NSObject {
    static let shared = VPNGuard()

    enum Reason { case launch, foreground, networkChange, manual }

    private(set) var lastStatus: VPNStatus?
    private var pendingWarning = false
    private var pendingIsDrop = false
    private var started = false
    private var lastWarningShownAt: Date?

    private static let bannerID = "vpn-warning"

    private override init() { super.init() }

    func start() {
        guard !started else { return }
        started = true
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(onForeground), name: UIApplication.willEnterForegroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(onUnlock), name: .didUnlockApp, object: nil)
        nc.addObserver(self, selector: #selector(onNetworkChange), name: .didChangeNetworkStatus, object: nil)
        nc.addObserver(self, selector: #selector(onLock), name: .didEngageAppLock, object: nil)
        evaluate(reason: .launch)
    }

    @objc private func onForeground() { evaluate(reason: .foreground) }
    @objc private func onUnlock() { presentPendingIfPossible(delay: 0.45) }
    @objc private func onLock() { TopBannerCenter.shared.dismiss(id: Self.bannerID, animated: false) }

    private var networkDebounce: DispatchWorkItem?
    @objc private func onNetworkChange() {
        networkDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.evaluate(reason: .networkChange) }
        networkDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    /// Lance une vérification en arrière-plan.
    func evaluate(reason: Reason, completion: ((VPNStatus) -> Void)? = nil) {
        DispatchQueue.global(qos: .userInitiated).async {
            let st = VPNDetector.current()
            DispatchQueue.main.async { [weak self] in
                self?.handle(st, reason: reason)
                completion?(st)
            }
        }
    }

    private func handle(_ st: VPNStatus, reason: Reason) {
        let previous = lastStatus
        lastStatus = st
        NotificationCenter.default.post(name: .didUpdateVPNStatus, object: nil)

        if st.isActive {
            pendingWarning = false
            if TopBannerCenter.shared.isShowing(id: Self.bannerID) {
                TopBannerCenter.shared.dismiss(id: Self.bannerID)
                TopBannerCenter.shared.show(id: "vpn-ok", style: .success, title: "VPN connecté",
                                            message: "Votre connexion passe de nouveau par le VPN.",
                                            actions: [], autoHide: 2.5)
            }
            return
        }

        switch reason {
        case .launch, .foreground:
            guard AppSettings.shared.vpnCheckOnLaunch else { return }
            pendingWarning = true
            pendingIsDrop = false
            presentPendingIfPossible(delay: reason == .launch ? 0.9 : 0.6)
        case .networkChange:
            guard AppSettings.shared.vpnAlertOnDrop, previous?.isActive == true else { return }
            pendingWarning = true
            pendingIsDrop = true
            presentPendingIfPossible(delay: 0.2)
        case .manual:
            break
        }
    }

    private func presentPendingIfPossible(delay: TimeInterval) {
        guard pendingWarning else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, self.pendingWarning else { return }
            // Toujours derrière le verrou : on attend `didUnlockApp`.
            guard !AppLockManager.shared.isLocked else { return }
            guard UIApplication.shared.applicationState != .background else { return }
            // Dernière vérification éclair (le VPN a pu se connecter pendant le déverrouillage).
            let fresh = VPNDetector.current()
            self.lastStatus = fresh
            guard !fresh.isActive else {
                self.pendingWarning = false
                return
            }
            self.pendingWarning = false
            self.lastWarningShownAt = Date()
            self.showWarning(isDrop: self.pendingIsDrop)
        }
    }

    private func showWarning(isDrop: Bool) {
        ThemeManager.shared.notificationHaptic(.warning)
        let torMode = TorService.shared.mode
        let torHealthy = TorService.shared.state.isHealthy
        let title: String
        let message: String
        if torHealthy {
            title = isDrop ? "VPN coupé · Tor actif" : "Aucun VPN · Tor actif"
            message = "Le VPN externe est déconnecté, mais le trafic de calcul'ette passe par le réseau Tor."
        } else if torMode != .off {
            title = isDrop ? "VPN coupé · Tor en cours" : "Aucun VPN · Tor en cours"
            message = "Le VPN externe est déconnecté. Tor se connecte : le trafic de calcul'ette sera protégé dès qu'il sera prêt."
        } else {
            title = isDrop ? "VPN coupé" : "VPN déconnecté"
            message = isDrop
                ? "Votre VPN externe vient de se déconnecter. Votre connexion n'est plus protégée."
                : "Aucun VPN externe actif (Mullvad, NordVPN, Proton…). Votre connexion n'est pas protégée."
        }
        var actions: [TopBannerCenter.Action] = [
            TopBannerCenter.Action(title: "Réglages VPN") {
                VPNGuard.openVPNSettings()
            },
            TopBannerCenter.Action(title: "Revérifier") {
                VPNGuard.shared.evaluate(reason: .manual) { st in
                    if st.isActive {
                        TopBannerCenter.shared.dismiss(id: VPNGuard.bannerID)
                        TopBannerCenter.shared.show(id: "vpn-ok", style: .success, title: "VPN connecté",
                                                    message: st.shortDescription, actions: [], autoHide: 2.5)
                    } else {
                        ThemeManager.shared.notificationHaptic(.error)
                    }
                }
            }
        ]
        if torMode == .off {
            actions.append(TopBannerCenter.Action(title: "Activer Tor") {
                TorService.shared.setMode(.hybrid)
                TopBannerCenter.shared.dismiss(id: VPNGuard.bannerID)
                TopBannerCenter.shared.show(id: "tor-starting", style: .info,
                                            title: "Tor démarre…",
                                            message: "Mode hybride : API et métadonnées via Tor dès la connexion au réseau.",
                                            actions: [], autoHide: 4)
            })
        }
        TopBannerCenter.shared.show(
            id: Self.bannerID,
            style: .warning,
            title: title,
            message: message,
            actions: actions,
            autoHide: nil
        )
    }

    /// Ouvre les réglages VPN d'iOS (ou à défaut l'app Réglages).
    static func openVPNSettings() {
        let candidates = ["App-prefs:General&path=VPN", "App-prefs:VPN", "prefs:root=General&path=VPN"]
        func tryOpen(_ idx: Int) {
            guard idx < candidates.count, let url = URL(string: candidates[idx]) else {
                if let s = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(s)
                }
                return
            }
            UIApplication.shared.open(url, options: [:]) { ok in
                if !ok { tryOpen(idx + 1) }
            }
        }
        tryOpen(0)
    }
}

// MARK: - Bandeaux en haut de l'écran

final class TopBannerCenter {
    static let shared = TopBannerCenter()

    enum Style { case warning, info, success, offline }

    struct Action {
        let title: String
        let handler: () -> Void
    }

    private var banners: [String: UIView] = [:]
    private var hideWorkItems: [String: DispatchWorkItem] = [:]

    private init() {}

    func isShowing(id: String) -> Bool { banners[id] != nil }

    private func hostWindow() -> UIWindow? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        return windows.first { $0.windowLevel == .normal && !$0.isHidden && $0.rootViewController != nil }
    }

    func show(id: String, style: Style, title: String, message: String?, actions: [Action], autoHide: TimeInterval?) {
        guard let window = hostWindow() else { return }
        dismiss(id: id, animated: false)
        // Un seul bandeau « éphémère » à la fois en plus des alertes persistantes
        if autoHide != nil {
            for (key, _) in banners where key != id && hideWorkItems[key] != nil {
                dismiss(id: key, animated: false)
            }
        }

        let banner = BannerView(style: style, title: title, message: message, actions: actions) { [weak self] in
            self?.dismiss(id: id)
        }
        banner.translatesAutoresizingMaskIntoConstraints = false
        window.addSubview(banner)

        // Empile sous les bandeaux persistants déjà affichés
        let persistentAbove = banners.values.filter { $0.superview === window }
        let topAnchorView: UIView? = persistentAbove.max { $0.frame.maxY < $1.frame.maxY }

        var cons: [NSLayoutConstraint] = [
            banner.leadingAnchor.constraint(equalTo: window.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            banner.trailingAnchor.constraint(equalTo: window.safeAreaLayoutGuide.trailingAnchor, constant: -12)
        ]
        if let above = topAnchorView {
            cons.append(banner.topAnchor.constraint(equalTo: above.bottomAnchor, constant: 8))
        } else {
            cons.append(banner.topAnchor.constraint(equalTo: window.safeAreaLayoutGuide.topAnchor, constant: 6))
        }
        NSLayoutConstraint.activate(cons)
        banners[id] = banner

        window.layoutIfNeeded()
        banner.transform = CGAffineTransform(translationX: 0, y: -(banner.bounds.height + 60))
        banner.alpha = 0
        UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0.4, options: [.allowUserInteraction]) {
            banner.transform = .identity
            banner.alpha = 1
        }

        if let t = autoHide {
            let work = DispatchWorkItem { [weak self] in self?.dismiss(id: id) }
            hideWorkItems[id] = work
            DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: work)
        }
    }

    func dismiss(id: String, animated: Bool = true) {
        hideWorkItems.removeValue(forKey: id)?.cancel()
        guard let banner = banners.removeValue(forKey: id) else { return }
        guard animated else { banner.removeFromSuperview(); return }
        UIView.animate(withDuration: 0.25, animations: {
            banner.transform = CGAffineTransform(translationX: 0, y: -(banner.bounds.height + 60))
            banner.alpha = 0
        }) { _ in
            banner.removeFromSuperview()
        }
    }
}

private final class BannerView: UIView {
    private let onClose: () -> Void
    private var actions: [TopBannerCenter.Action] = []

    init(style: TopBannerCenter.Style, title: String, message: String?, actions: [TopBannerCenter.Action], onClose: @escaping () -> Void) {
        self.onClose = onClose
        self.actions = actions
        super.init(frame: .zero)

        let tint: UIColor
        let symbol: String
        switch style {
        case .warning: tint = .systemRed; symbol = "shield.slash.fill"
        case .info: tint = ThemeManager.shared.accentColor; symbol = "info.circle.fill"
        case .success: tint = .systemGreen; symbol = "checkmark.circle.fill"
        case .offline: tint = .systemOrange; symbol = "wifi.slash"
        }

        layer.cornerRadius = 18
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 16
        layer.shadowOffset = CGSize(width: 0, height: 6)

        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.layer.cornerRadius = 18
        blur.layer.cornerCurve = .continuous
        blur.clipsToBounds = true
        addSubview(blur)

        let iconBg = UIView()
        iconBg.translatesAutoresizingMaskIntoConstraints = false
        iconBg.backgroundColor = tint
        iconBg.layer.cornerRadius = 10
        iconBg.layer.cornerCurve = .continuous
        let icon = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold)))
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.tintColor = .white
        icon.contentMode = .center
        iconBg.addSubview(icon)

        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 15, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1

        let messageLabel = UILabel()
        messageLabel.text = message
        messageLabel.font = .systemFont(ofSize: 13)
        messageLabel.textColor = .secondaryLabel
        messageLabel.numberOfLines = 3
        messageLabel.isHidden = (message ?? "").isEmpty

        let textStack = UIStackView(arrangedSubviews: [titleLabel, messageLabel])
        textStack.axis = .vertical
        textStack.spacing = 2

        let close = UIButton(type: .system)
        close.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)), for: .normal)
        close.tintColor = .secondaryLabel
        close.translatesAutoresizingMaskIntoConstraints = false
        close.addTarget(self, action: #selector(closeTap), for: .touchUpInside)
        close.accessibilityLabel = "Fermer"

        let topRow = UIStackView(arrangedSubviews: [iconBg, textStack, close])
        topRow.axis = .horizontal
        topRow.alignment = .top
        topRow.spacing = 12

        let vstack = UIStackView(arrangedSubviews: [topRow])
        vstack.axis = .vertical
        vstack.spacing = 10
        vstack.translatesAutoresizingMaskIntoConstraints = false
        blur.contentView.addSubview(vstack)

        if !actions.isEmpty {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 8
            row.distribution = .fillEqually
            for (i, a) in actions.enumerated() {
                var cfg = i == 0 ? UIButton.Configuration.filled() : UIButton.Configuration.tinted()
                cfg.title = a.title
                cfg.cornerStyle = .capsule
                cfg.buttonSize = .small
                cfg.baseBackgroundColor = tint
                cfg.baseForegroundColor = i == 0 ? .white : tint
                let b = UIButton(configuration: cfg)
                b.tag = i
                b.addTarget(self, action: #selector(actionTap(_:)), for: .touchUpInside)
                row.addArrangedSubview(b)
            }
            vstack.addArrangedSubview(row)
        }

        NSLayoutConstraint.activate([
            blur.topAnchor.constraint(equalTo: topAnchor),
            blur.bottomAnchor.constraint(equalTo: bottomAnchor),
            blur.leadingAnchor.constraint(equalTo: leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: trailingAnchor),

            vstack.topAnchor.constraint(equalTo: blur.contentView.topAnchor, constant: 12),
            vstack.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor, constant: -12),
            vstack.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor, constant: 12),
            vstack.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor, constant: -10),

            iconBg.widthAnchor.constraint(equalToConstant: 34),
            iconBg.heightAnchor.constraint(equalToConstant: 34),
            icon.centerXAnchor.constraint(equalTo: iconBg.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: iconBg.centerYAnchor),
            close.widthAnchor.constraint(equalToConstant: 28),
            close.heightAnchor.constraint(equalToConstant: 28)
        ])

        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(closeTap))
        swipe.direction = .up
        addGestureRecognizer(swipe)
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func closeTap() { onClose() }

    @objc private func actionTap(_ sender: UIButton) {
        guard sender.tag < actions.count else { return }
        ThemeManager.shared.haptic(.light)
        actions[sender.tag].handler()
    }
}
