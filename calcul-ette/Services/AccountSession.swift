//
//  AccountSession_V36.swift
//  calcul'ette
//
//  V35: Rock-solid 100% native authentication, persistent session vault, and
//  per-account subscription sync cache so subscribed Stars/Models/Channels/Users
//  stay instantaneously synchronized with Pornhub server sub-tabs.
//

import Foundation
import Security

extension Notification.Name {
    static let didUpdateAccountSession = Notification.Name("didUpdateAccountSession")
    static let didUpdateAccountFavorites = Notification.Name("didUpdateAccountFavorites")
    static let didUpdateAccountPlaylists = Notification.Name("didUpdateAccountPlaylists")
    static let didUpdateAccountSubscriptions = Notification.Name("didUpdateAccountSubscriptions")
}

final class AccountSession {
    static let shared = AccountSession()

    struct TwoFactorChallenge {
        let email: String
        let token2: String
        let authyId: String
        let authyIdHashed: String
        let xsrfToken: String
        let authURL: URL
        let referer: String
    }

    enum LoginOutcome {
        case success
        case twoFactorRequired(TwoFactorChallenge)
        case failure(String)
    }

    private let loggedInKey = "accountLoggedIn"
    private let usernameKey = "accountUsername"
    private let autocompleteTokenKey = "autocompleteToken"
    private let activeHostKey = "accountActiveHost_V34"
    private let cookieBackupDefaultsKey = "persistedPornhubCookies_V34"
    private let syncedSubsPrefix = "accountSyncedSubs_V35_"
    private let removedSubsPrefix = "accountRemovedSubs_V35_"
    private let serverSlugsPrefix = "accountServerSubSlugs_V36_"

    // Preserve V34 Keychain service identifiers so upgrading from V34 -> V35 keeps the session logged in!
    private let keychainCredsService = "com.anonymousdev-1.calcul-ette.credentials.v34"
    private let keychainCookiesService = "com.anonymousdev-1.calcul-ette.cookies.v34"
    private let keychainAccountName = "primary"

    let userAgent = AppIdentity.userAgent   // 4.6.1 : UA = iOS réel de l'appareil (anti-bot)

    private let cookieLock = NSLock()
    private let subsLock = NSLock()

    private actor ReloginGate {
        private var currentTask: Task<Bool, Never>?

        func run(_ operation: @escaping () async -> Bool) async -> Bool {
            if let existing = currentTask {
                return await existing.value
            }
            let task = Task { await operation() }
            currentTask = task
            let result = await task.value
            currentTask = nil
            return result
        }
    }
    private let reloginGate = ReloginGate()

    var isLoggedIn: Bool {
        get { UserDefaults.standard.bool(forKey: loggedInKey) }
        set { UserDefaults.standard.set(newValue, forKey: loggedInKey) }
    }

    var accountUsername: String {
        get { UserDefaults.standard.string(forKey: usernameKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: usernameKey) }
    }

    var autocompleteToken: String? {
        get { UserDefaults.standard.string(forKey: autocompleteTokenKey) }
        set { UserDefaults.standard.set(newValue, forKey: autocompleteTokenKey) }
    }

    var activeHost: String {
        get {
            let stored = UserDefaults.standard.string(forKey: activeHostKey) ?? ""
            return stored.isEmpty ? "www.pornhub.com" : stored
        }
        set {
            let cleaned = newValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if cleaned.hasSuffix("pornhub.com") {
                UserDefaults.standard.set(cleaned, forKey: activeHostKey)
            }
        }
    }

    var activeBaseURL: String {
        "https://\(activeHost)"
    }

    func videoURL(for videoID: String) -> String {
        "https://www.pornhub.com/view_video.php?viewkey=\(videoID)"
    }

    private init() {
        HTTPCookieStorage.shared.cookieAcceptPolicy = .always
        restorePersistedCookies()
        ensureAgeCookies()
    }

    // MARK: - V35: Canonical Subscription Sync Cache

    static func canonicalProfileKey(path: String, kind: ProfileKind, fallbackName: String = "") -> String {
        let lowerPath = path.lowercased()
        let prefix: String
        if lowerPath.contains("/channel") || kind == .channels {
            prefix = "ch"
        } else if lowerPath.contains("/pornstar/") || kind == .pornstars {
            prefix = "ps"
        } else {
            prefix = "md"
        }

        if let regex = try? NSRegularExpression(pattern: "/(?:pornstar|model|channels?|users?)/([A-Za-z0-9_.-]+)", options: [.caseInsensitive]) {
            let ns = path as NSString
            if let match = regex.firstMatch(in: path, range: NSRange(location: 0, length: ns.length)),
               match.numberOfRanges > 1,
               match.range(at: 1).location != NSNotFound {
                let slug = ns.substring(with: match.range(at: 1)).lowercased()
                if !slug.isEmpty && slug != "videos_overview" && slug != "search" && slug != "discover" {
                    return "\(prefix):\(slug)"
                }
            }
        }

        let cleanName = fallbackName
            .lowercased()
            .folding(options: .diacriticInsensitive, locale: .current)
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return "\(prefix):\(cleanName.isEmpty ? UUID().uuidString.lowercased() : cleanName)"
    }

    static func normalizedSubscription(_ profile: ProfileResult) -> ProfileResult {
        let key = canonicalProfileKey(path: profile.path, kind: profile.kind, fallbackName: profile.name)
        return ProfileResult(
            id: key,
            name: profile.name,
            kind: profile.kind,
            avatarURL: profile.avatarURL,
            videoCountText: profile.videoCountText,
            viewsText: profile.viewsText,
            path: profile.path
        )
    }

    static func profileSlug(for profile: ProfileResult) -> String {
        for candidate in [profile.path, profile.id] {
            if let regex = try? NSRegularExpression(pattern: "/(?:pornstar|model|channels?|users?)/([A-Za-z0-9_.-]+)", options: [.caseInsensitive]) {
                let ns = candidate as NSString
                if let m = regex.firstMatch(in: candidate, range: NSRange(location: 0, length: ns.length)),
                   m.numberOfRanges > 1,
                   m.range(at: 1).location != NSNotFound {
                    let slug = ns.substring(with: m.range(at: 1)).lowercased()
                    if !slug.isEmpty && slug != "videos_overview" && slug != "search" && slug != "discover" {
                        return slug
                    }
                }
            }
            if let colonIdx = candidate.firstIndex(of: ":") {
                let after = String(candidate[candidate.index(after: colonIdx)...]).lowercased()
                if !after.isEmpty && !after.contains("/") {
                    return after
                }
            }
        }
        return profile.name
            .lowercased()
            .folding(options: .diacriticInsensitive, locale: .current)
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    func knownSubscriptionState(for profile: ProfileResult, username: String? = nil) -> Bool? {
        guard isLoggedIn else { return nil }
        let owner = ((username ?? accountUsername).isEmpty ? "default" : (username ?? accountUsername)).lowercased()
        let addedKey = syncedSubsPrefix + owner
        let removedKey = removedSubsPrefix + owner
        let serverSlugsKey = serverSlugsPrefix + owner

        let normalized = Self.normalizedSubscription(profile)
        let slug = Self.profileSlug(for: profile)
        let slugToken = "slug:\(slug)"

        subsLock.lock()
        defer { subsLock.unlock() }

        let removed = Set(UserDefaults.standard.stringArray(forKey: removedKey) ?? [])
        if removed.contains(normalized.id) || (!slug.isEmpty && removed.contains(slugToken)) {
            return false
        }

        if let data = UserDefaults.standard.data(forKey: addedKey),
           let saved = try? JSONDecoder().decode([ProfileResult].self, from: data) {
            if saved.contains(where: { $0.id == normalized.id || (!slug.isEmpty && Self.profileSlug(for: $0) == slug) }) {
                return true
            }
        }

        let serverSlugs = Set(UserDefaults.standard.stringArray(forKey: serverSlugsKey) ?? [])
        if !slug.isEmpty && serverSlugs.contains(slug) {
            return true
        }
        return nil
    }

    func recordSubscriptionChange(_ profile: ProfileResult, isSubscribed: Bool, username: String? = nil) {
        let owner = ((username ?? accountUsername).isEmpty ? "default" : (username ?? accountUsername)).lowercased()
        let normalized = Self.normalizedSubscription(profile)
        let slug = Self.profileSlug(for: profile)
        let slugToken = "slug:\(slug)"
        let addedKey = syncedSubsPrefix + owner
        let removedKey = removedSubsPrefix + owner
        let serverSlugsKey = serverSlugsPrefix + owner

        subsLock.lock()
        defer { subsLock.unlock() }

        var saved: [ProfileResult] = {
            guard let data = UserDefaults.standard.data(forKey: addedKey),
                  let items = try? JSONDecoder().decode([ProfileResult].self, from: data) else { return [] }
            return items
        }()
        var removed = Set(UserDefaults.standard.stringArray(forKey: removedKey) ?? [])
        var serverSlugs = Set(UserDefaults.standard.stringArray(forKey: serverSlugsKey) ?? [])

        if isSubscribed {
            removed.remove(normalized.id)
            if !slug.isEmpty {
                removed.remove(slugToken)
                for prefix in ["ps:", "md:", "ch:"] { removed.remove(prefix + slug) }
                serverSlugs.insert(slug)
            }
            if let idx = saved.firstIndex(where: { $0.id == normalized.id || (!slug.isEmpty && Self.profileSlug(for: $0) == slug) }) {
                let existing = saved[idx]
                saved[idx] = ProfileResult(
                    id: normalized.id,
                    name: normalized.name.isEmpty ? existing.name : normalized.name,
                    kind: normalized.kind,
                    avatarURL: (normalized.avatarURL?.isEmpty == false) ? normalized.avatarURL : existing.avatarURL,
                    videoCountText: normalized.videoCountText ?? existing.videoCountText,
                    viewsText: normalized.viewsText ?? existing.viewsText,
                    path: normalized.path.isEmpty ? existing.path : normalized.path
                )
            } else {
                saved.insert(normalized, at: 0)
            }
        } else {
            saved.removeAll { $0.id == normalized.id || (!slug.isEmpty && Self.profileSlug(for: $0) == slug) }
            removed.insert(normalized.id)
            if !slug.isEmpty {
                removed.insert(slugToken)
                serverSlugs.remove(slug)
            }
        }

        if let encoded = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(encoded, forKey: addedKey)
        }
        UserDefaults.standard.set(Array(removed), forKey: removedKey)
        UserDefaults.standard.set(Array(serverSlugs), forKey: serverSlugsKey)
    }

    func mergeServerSubscriptions(_ serverItems: [ProfileResult], username: String? = nil, includeLocalAdditions: Bool) -> [ProfileResult] {
        let owner = ((username ?? accountUsername).isEmpty ? "default" : (username ?? accountUsername)).lowercased()
        let addedKey = syncedSubsPrefix + owner
        let removedKey = removedSubsPrefix + owner
        let serverSlugsKey = serverSlugsPrefix + owner

        subsLock.lock()
        let saved: [ProfileResult] = {
            guard let data = UserDefaults.standard.data(forKey: addedKey),
                  let items = try? JSONDecoder().decode([ProfileResult].self, from: data) else { return [] }
            return items
        }()
        let removed = Set(UserDefaults.standard.stringArray(forKey: removedKey) ?? [])
        var serverSlugs = Set(UserDefaults.standard.stringArray(forKey: serverSlugsKey) ?? [])
        subsLock.unlock()

        func isRemoved(_ p: ProfileResult) -> Bool {
            let sl = Self.profileSlug(for: p)
            if removed.contains(p.id) { return true }
            if !sl.isEmpty && removed.contains("slug:\(sl)") { return true }
            return false
        }

        let normalizedServer = serverItems.map { Self.normalizedSubscription($0) }
        let serverIDs = Set(normalizedServer.map { $0.id })
        let serverItemSlugs = Set(normalizedServer.map { Self.profileSlug(for: $0) }.filter { !$0.isEmpty })

        var merged: [ProfileResult] = []
        var seen = Set<String>()
        var seenSlugs = Set<String>()

        if includeLocalAdditions {
            for local in saved where !isRemoved(local) {
                let sl = Self.profileSlug(for: local)
                if !serverIDs.contains(local.id) && (sl.isEmpty || !serverItemSlugs.contains(sl)) {
                    if seen.insert(local.id).inserted {
                        if !sl.isEmpty { seenSlugs.insert(sl) }
                        merged.append(local)
                    }
                }
            }
        }

        for item in normalizedServer where !isRemoved(item) {
            let sl = Self.profileSlug(for: item)
            if !sl.isEmpty {
                serverSlugs.insert(sl)
                if !seenSlugs.insert(sl).inserted { continue }
            }
            guard seen.insert(item.id).inserted else { continue }
            if let localMatch = saved.first(where: { $0.id == item.id || (!sl.isEmpty && Self.profileSlug(for: $0) == sl) }) {
                let enriched = ProfileResult(
                    id: item.id,
                    name: item.name.isEmpty ? localMatch.name : item.name,
                    kind: item.kind,
                    avatarURL: (item.avatarURL?.isEmpty == false) ? item.avatarURL : localMatch.avatarURL,
                    videoCountText: item.videoCountText ?? localMatch.videoCountText,
                    viewsText: item.viewsText ?? localMatch.viewsText,
                    path: item.path
                )
                merged.append(enriched)
            } else {
                merged.append(item)
            }
        }

        subsLock.lock()
        UserDefaults.standard.set(Array(serverSlugs), forKey: serverSlugsKey)
        subsLock.unlock()

        return merged
    }

    // MARK: - Launch bootstrap

    func bootstrapOnLaunch() {
        HTTPCookieStorage.shared.cookieAcceptPolicy = .always
        restorePersistedCookies()
        ensureAgeCookies()
        normalizeAndMirrorHTTPCookies()

        guard isLoggedIn else { return }
        if !hasAuthSessionCookie, hasStoredCredentials {
            Task {
                _ = await silentReloginIfPossible()
            }
        } else if accountUsername.isEmpty || accountUsername.contains("@") {
            resolveUsernameFromAuthenticatedPage { _ in }
        }
    }

    var hasAuthSessionCookie: Bool {
        let cookies = HTTPCookieStorage.shared.cookies ?? []
        return cookies.contains { c in
            guard c.domain.lowercased().contains("pornhub") else { return false }
            let n = c.name.lowercased()
            return (n == "il" || n == "ws" || n == "phpsessid") && !c.value.isEmpty
        }
    }

    var hasStoredCredentials: Bool {
        loadCredentialsFromKeychain() != nil
    }

    // MARK: - Cookie Vault (Zero WKWebView races)

    func ensureFreshCookies() {
        HTTPCookieStorage.shared.cookieAcceptPolicy = .always
        ensureAgeCookies()
        let hasPornhubSession = (HTTPCookieStorage.shared.cookies ?? []).contains {
            $0.domain.lowercased().contains("pornhub") && ($0.name == "il" || $0.name == "sessid" || $0.name == "ss")
        }
        if !hasPornhubSession {
            restorePersistedCookies()
        }
        normalizeAndMirrorHTTPCookies()
    }

    func captureCurrentHTTPCookies() {
        normalizeAndMirrorHTTPCookies()
        persistHTTPCookiesToStorage()
    }

    func ensureAgeCookies() {
        let pairs: [(String, String)] = [
            ("age_verified", "1"),
            ("accessAgeDisclaimerPH", "1"),
            ("accessAgeDisclaimerUK", "1"),
            ("accessPH", "1"),
            ("cookieConsent", "3")
        ]
        let expiry = Date().addingTimeInterval(60 * 60 * 24 * 365 * 3)
        let domains = [".pornhub.com", "www.pornhub.com", "fr.pornhub.com"]
        for domain in domains {
            for (name, value) in pairs {
                let props: [HTTPCookiePropertyKey: Any] = [
                    .domain: domain,
                    .path: "/",
                    .name: name,
                    .value: value,
                    .secure: "TRUE",
                    .expires: expiry
                ]
                if let cookie = HTTPCookie(properties: props) {
                    HTTPCookieStorage.shared.setCookie(cookie)
                }
            }
        }
    }

    private func normalizeAndMirrorHTTPCookies() {
        cookieLock.lock()
        defer { cookieLock.unlock() }

        let storage = HTTPCookieStorage.shared
        let pornhubCookies = (storage.cookies ?? []).filter {
            $0.domain.lowercased().contains("pornhub")
        }
        guard !pornhubCookies.isEmpty else { return }

        let futureExpiry = Date().addingTimeInterval(60 * 60 * 24 * 365 * 5)
        var byName: [String: HTTPCookie] = [:]

        for cookie in pornhubCookies {
            if var props = cookie.properties {
                let needsPersistence = cookie.isSessionOnly || props[.discard] != nil || props[.expires] == nil
                if needsPersistence {
                    props.removeValue(forKey: .discard)
                    props[.expires] = futureExpiry
                    if let upgraded = HTTPCookie(properties: props) {
                        storage.setCookie(upgraded)
                        byName[cookie.name] = upgraded
                        continue
                    }
                }
            }
            if byName[cookie.name] == nil || cookie.domain.lowercased().contains(activeHost) {
                byName[cookie.name] = cookie
            }
        }

        let targetDomains = [".pornhub.com", "www.pornhub.com", "fr.pornhub.com"]
        let existingKeys = Set((storage.cookies ?? []).map { "\($0.domain.lowercased())::\($0.name)" })

        for (_, sourceCookie) in byName {
            if sourceCookie.name == "rp" { continue }
            guard let baseProps = sourceCookie.properties else { continue }
            for targetDomain in targetDomains {
                let key = "\(targetDomain)::\(sourceCookie.name)"
                if existingKeys.contains(key) { continue }
                var props = baseProps
                props[.domain] = targetDomain
                props.removeValue(forKey: .discard)
                if props[.expires] == nil {
                    props[.expires] = futureExpiry
                }
                if let mirrored = HTTPCookie(properties: props) {
                    storage.setCookie(mirrored)
                }
            }
        }
    }

    private func persistHTTPCookiesToStorage() {
        cookieLock.lock()
        defer { cookieLock.unlock() }

        let pornhubCookies = (HTTPCookieStorage.shared.cookies ?? []).filter {
            $0.domain.lowercased().contains("pornhub")
        }
        guard !pornhubCookies.isEmpty else { return }

        let futureExpiry = Date().addingTimeInterval(60 * 60 * 24 * 365 * 5)
        var serialized: [[String: Any]] = []
        for cookie in pornhubCookies {
            guard var rawProps = cookie.properties else { continue }
            rawProps.removeValue(forKey: .discard)
            if rawProps[.expires] == nil {
                rawProps[.expires] = futureExpiry
            }
            var stringKeyed: [String: Any] = [:]
            for (k, v) in rawProps {
                if let url = v as? URL {
                    stringKeyed[k.rawValue] = url.absoluteString
                } else if v is String || v is NSNumber || v is Date || v is Data {
                    stringKeyed[k.rawValue] = v
                } else {
                    stringKeyed[k.rawValue] = String(describing: v)
                }
            }
            serialized.append(stringKeyed)
        }

        guard let data = try? PropertyListSerialization.data(fromPropertyList: serialized, format: .binary, options: 0) else {
            return
        }
        saveKeychainData(data, service: keychainCookiesService, account: keychainAccountName)
        UserDefaults.standard.set(data, forKey: cookieBackupDefaultsKey)
    }

    private func restorePersistedCookies() {
        cookieLock.lock()
        defer { cookieLock.unlock() }

        let data = loadKeychainData(service: keychainCookiesService, account: keychainAccountName)
            ?? UserDefaults.standard.data(forKey: cookieBackupDefaultsKey)
        guard let data = data,
              let array = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [[String: Any]] else {
            return
        }

        let futureExpiry = Date().addingTimeInterval(60 * 60 * 24 * 365 * 5)
        for dict in array {
            var props: [HTTPCookiePropertyKey: Any] = [:]
            for (k, v) in dict {
                props[HTTPCookiePropertyKey(rawValue: k)] = v
            }
            props.removeValue(forKey: .discard)
            if props[.expires] == nil {
                props[.expires] = futureExpiry
            }
            if let cookie = HTTPCookie(properties: props) {
                HTTPCookieStorage.shared.setCookie(cookie)
            }
        }
    }

    // MARK: - Login (100% Native)

    func login(identifier: String, password: String, completion: @escaping (Bool, String) -> Void) {
        loginWithOutcome(identifier: identifier, password: password) { outcome in
            switch outcome {
            case .success:
                completion(true, "")
            case .twoFactorRequired:
                completion(false, "Validation à deux facteurs requise.")
            case .failure(let msg):
                completion(false, msg)
            }
        }
    }

    func loginWithOutcome(identifier: String, password: String, completion: @escaping (LoginOutcome) -> Void) {
        let trimmedID = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty, !password.isEmpty else {
            DispatchQueue.main.async { completion(.failure("Veuillez saisir votre adresse e-mail et votre mot de passe.")) }
            return
        }
        runLoginAttempt(identifier: trimmedID, password: password) { outcome in
            switch outcome {
            case .success, .twoFactorRequired:
                completion(outcome)
            case .failure:
                // 4.6.1 : UNE seule re-tentative avec une page et un jeton TOUT FRAIS —
                // un jeton consommé/périmé (tentatives répétées, relogin silencieux)
                // produit exactement la même réponse que de mauvais identifiants.
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 1.2) {
                    self.runLoginAttempt(identifier: trimmedID, password: password, completion: completion)
                }
            }
        }
    }

    /// Une tentative brute : page de connexion → jeton → POST /front/authenticate.
    private func runLoginAttempt(identifier: String, password: String, completion: @escaping (LoginOutcome) -> Void) {
        let trimmedID = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty, !password.isEmpty else {
            DispatchQueue.main.async { completion(.failure("Veuillez saisir votre adresse e-mail et votre mot de passe.")) }
            return
        }

        HTTPCookieStorage.shared.cookieAcceptPolicy = .always
        ensureAgeCookies()

        guard let initialLoginURL = URL(string: "https://www.pornhub.com/login") else {
            DispatchQueue.main.async { completion(.failure("URL de connexion invalide.")) }
            return
        }

        var pageReq = URLRequest(url: initialLoginURL)
        pageReq.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        pageReq.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        pageReq.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        pageReq.cachePolicy = .reloadIgnoringLocalCacheData
        pageReq.timeoutInterval = 30

        URLSession.shared.dataTask(with: pageReq) { [weak self] data, response, error in
            guard let self = self else { return }
            guard error == nil,
                  let data = data,
                  let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                self.finishOutcome(.failure("Impossible de joindre le serveur de connexion."), completion)
                return
            }

            let finalLoginURL = (response as? HTTPURLResponse)?.url ?? initialLoginURL
            let host = finalLoginURL.host ?? "fr.pornhub.com"
            self.activeHost = host
            let origin = "https://\(host)"

            if let auto = self.firstGroup("data-autocomplete=\"token=([^&\"']+)", in: html) {
                self.autocompleteToken = auto
            }

            let formFields = self.extractLoginFormFields(from: html)
            let csrfToken = formFields["token"]
                ?? self.firstGroup("\"loginUrl\"\\s*:\\s*\"\\\\/front\\\\/authenticate\"[^}]*\"token\"\\s*:\\s*\"([^\"]+)\"", in: html)
                ?? self.firstGroup("var\\s+LOGIN_PAGE\\s*=\\s*\\{[\\s\\S]*?\"token\"\\s*:\\s*\"([^\"]+)\"", in: html)
                ?? ""

            guard !csrfToken.isEmpty else {
                self.finishOutcome(.failure("Jeton de sécurité introuvable sur la page de connexion."), completion)
                return
            }

            let redirectToken = formFields["redirect"]
                ?? self.firstGroup("\"redirectFieldValue\"\\s*:\\s*\"([^\"]*)\"", in: html)
                ?? ""

            let payload: [(String, String)] = [
                ("redirect", redirectToken),
                ("user_id", formFields["user_id"] ?? ""),
                ("intended_action", formFields["intended_action"] ?? ""),
                ("token", csrfToken),
                ("from", formFields["from"] ?? "pc_login_modal_:login"),
                ("email", trimmedID),
                ("password", password)
            ]

            guard let authURL = URL(string: "\(origin)/front/authenticate") else {
                self.finishOutcome(.failure("URL d'authentification invalide."), completion)
                return
            }

            var authReq = URLRequest(url: authURL)
            authReq.httpMethod = "POST"
            authReq.cachePolicy = .reloadIgnoringLocalCacheData
            authReq.timeoutInterval = 30
            authReq.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            authReq.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            // 4.6.1 : la signature XHR exacte du JavaScript du site (jQuery) — le serveur
            // refuse plus volontiers les POST qui ne ressemblent pas à son propre client.
            authReq.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            authReq.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
            authReq.setValue(self.userAgent, forHTTPHeaderField: "User-Agent")
            authReq.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
            authReq.setValue(origin, forHTTPHeaderField: "Origin")
            authReq.setValue(finalLoginURL.absoluteString, forHTTPHeaderField: "Referer")
            authReq.httpBody = payload.map { "\(self.formEncode($0.0))=\(self.formEncode($0.1))" }.joined(separator: "&").data(using: .utf8)

            URLSession.shared.dataTask(with: authReq) { authData, authResp, authErr in
                guard authErr == nil, let authData = authData else {
                    self.finishOutcome(.failure("La requête d'authentification a échoué."), completion)
                    return
                }

                guard let json = (try? JSONSerialization.jsonObject(with: authData)) as? [String: Any] else {
                    let status = (authResp as? HTTPURLResponse)?.statusCode
                    self.finishOutcome(.failure(status.map { "Réponse inattendue du serveur de connexion (HTTP \($0))." } ?? "Réponse inattendue du serveur de connexion."), completion)
                    return
                }

                let twoStep = Self.boolValue(json["twoStepVerification"])
                if twoStep {
                    let xsrf = self.firstGroup("id=\"xsrfToken\"[^>]*value=\"([^\"]+)\"", in: html) ?? csrfToken
                    let challenge = TwoFactorChallenge(
                        email: (json["email"] as? String) ?? trimmedID,
                        token2: (json["autoLoginParameter"] as? String) ?? "",
                        authyId: Self.stringValue(json["authyId"]),
                        authyIdHashed: (json["authyIdHashed"] as? String) ?? "",
                        xsrfToken: xsrf,
                        authURL: authURL,
                        referer: finalLoginURL.absoluteString
                    )
                    self.finishOutcome(.twoFactorRequired(challenge), completion)
                    return
                }

                let ok = Self.boolValue(json["success"])
                let message = Self.cleanServerMessage((json["message"] as? String) ?? "")
                if !ok {
                    let fallback = message.isEmpty
                        ? (trimmedID.contains("@") ? "Identifiants invalides." : "Utilisez l'adresse e-mail de votre compte (et non le pseudo) pour vous connecter.")
                        : message
                    self.finishOutcome(.failure(fallback), completion)
                    return
                }

                self.completeAuthenticatedSession(
                    json: json,
                    origin: origin,
                    identifier: trimmedID,
                    password: password,
                    completion: completion
                )
            }.resume()
        }.resume()
    }

    func verifyTwoFactor(code: String,
                         challenge: TwoFactorChallenge,
                         identifier: String,
                         password: String,
                         completion: @escaping (LoginOutcome) -> Void) {
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCode.isEmpty else {
            finishOutcome(.failure("Veuillez saisir le code reçu."), completion)
            return
        }

        let origin: String = {
            if let h = challenge.authURL.host { return "https://\(h)" }
            return activeBaseURL
        }()

        let payload: [(String, String)] = [
            ("email", challenge.email),
            ("token2", challenge.token2),
            ("verification_modal", "1"),
            ("authyId", challenge.authyId),
            ("authyIdHashed", challenge.authyIdHashed),
            ("token", challenge.xsrfToken),
            ("verification_code", trimmedCode)
        ]

        var req = URLRequest(url: challenge.authURL)
        req.httpMethod = "POST"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 30
        req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        req.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(origin, forHTTPHeaderField: "Origin")
        req.setValue(challenge.referer, forHTTPHeaderField: "Referer")
        req.httpBody = payload.map { "\(formEncode($0.0))=\(formEncode($0.1))" }.joined(separator: "&").data(using: .utf8)

        URLSession.shared.dataTask(with: req) { [weak self] data, _, err in
            guard let self = self else { return }
            guard err == nil,
                  let data = data,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                self.finishOutcome(.failure("Échec de la vérification du code."), completion)
                return
            }
            guard Self.boolValue(json["success"]) else {
                let msg = Self.cleanServerMessage((json["message"] as? String) ?? "Code invalide.")
                self.finishOutcome(.failure(msg.isEmpty ? "Code invalide." : msg), completion)
                return
            }
            self.completeAuthenticatedSession(
                json: json,
                origin: origin,
                identifier: identifier,
                password: password,
                completion: completion
            )
        }.resume()
    }

    private func completeAuthenticatedSession(json: [String: Any],
                                              origin: String,
                                              identifier: String,
                                              password: String,
                                              completion: @escaping (LoginOutcome) -> Void) {
        saveCredentialsToKeychain(identifier: identifier, password: password)
        isLoggedIn = true

        if let directName = json["username"] as? String, !directName.isEmpty, !directName.contains("@") {
            accountUsername = directName
        }

        let redirectString = (json["redirect"] as? String) ?? ""
        let followURL: URL? = {
            if redirectString.hasPrefix("http") { return URL(string: redirectString) }
            if redirectString.hasPrefix("/") { return URL(string: origin + redirectString) }
            return URL(string: origin + "/")
        }()

        let finalize: (String?) -> Void = { [weak self] pageHTML in
            guard let self = self else { return }
            if let html = pageHTML, let extracted = self.extractAuthenticatedUsername(from: html), !extracted.isEmpty {
                self.accountUsername = extracted
            }
            self.captureCurrentHTTPCookies()

            if self.accountUsername.isEmpty || self.accountUsername.contains("@") {
                self.resolveUsernameFromAuthenticatedPage { _ in
                    self.captureCurrentHTTPCookies()
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .didUpdateAccountSession, object: nil)
                        completion(.success)
                    }
                }
            } else {
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .didUpdateAccountSession, object: nil)
                    completion(.success)
                }
            }
        }

        guard let url = followURL else {
            finalize(nil)
            return
        }

        var followReq = URLRequest(url: url)
        followReq.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        followReq.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        followReq.setValue(origin + "/login", forHTTPHeaderField: "Referer")
        followReq.cachePolicy = .reloadIgnoringLocalCacheData
        followReq.timeoutInterval = 25

        URLSession.shared.dataTask(with: followReq) { [weak self] data, resp, _ in
            if let finalHost = (resp as? HTTPURLResponse)?.url?.host, finalHost.hasSuffix("pornhub.com") {
                self?.activeHost = finalHost
            }
            let html = data.flatMap { String(data: $0, encoding: .utf8) ?? String(data: $0, encoding: .isoLatin1) }
            finalize(html)
        }.resume()
    }

    // MARK: - Connexion via le site (CAPTCHA) — 4.6.0

    /// Adopte une session créée DANS la WebView (le site, avec captcha résolu à la main) :
    /// les cookies web ont déjà été poussés dans HTTPCookieStorage.shared — on vérifie que
    /// la page d'accueil authentifiée donne bien un pseudo, et on marque l'app connectée.
    func adoptWebLoginSession(completion: @escaping (_ ok: Bool, _ username: String) -> Void) {
        ensureFreshCookies()
        resolveUsernameFromAuthenticatedPage { [weak self] username in
            guard let self = self else { return }
            let clean = !username.isEmpty && !username.contains("@")
            if clean {
                self.isLoggedIn = true
                self.captureCurrentHTTPCookies()
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .didUpdateAccountSession, object: nil)
                    completion(true, username)
                }
            } else {
                DispatchQueue.main.async { completion(false, "") }
            }
        }
    }

    // MARK: - Silent Auto-Relogin

    private var silentReloginAttemptedThisSession = false
    private static let silentReloginLastFailKey = "silentReloginLastFail_V461"

    func silentReloginIfPossible() async -> Bool {
        await reloginGate.run { [weak self] in
            guard let self = self,
                  let creds = self.loadCredentialsFromKeychain() else {
                return false
            }
            // 4.6.1 anti-tempête : au plus UNE tentative silencieuse par session d'app,
            // et rien pendant 10 min après un échec — chaque POST « identifiants
            // invalides » aggrave la réputation du compte/IP côté anti-bot.
            guard !self.silentReloginAttemptedThisSession else { return false }
            self.silentReloginAttemptedThisSession = true
            if let lastFail = UserDefaults.standard.object(forKey: Self.silentReloginLastFailKey) as? Date,
               Date().timeIntervalSince(lastFail) < 600 {
                return false
            }
            return await withCheckedContinuation { cont in
                self.loginWithOutcome(identifier: creds.identifier, password: creds.password) { outcome in
                    if case .success = outcome {
                        UserDefaults.standard.removeObject(forKey: AccountSession.silentReloginLastFailKey)
                        cont.resume(returning: true)
                    } else {
                        UserDefaults.standard.set(Date(), forKey: AccountSession.silentReloginLastFailKey)
                        cont.resume(returning: false)
                    }
                }
            }
        }
    }

    // MARK: - Strict Authenticated Username Resolution

    func resolveUsernameFromAuthenticatedPage(completion: @escaping (String) -> Void) {
        ensureFreshCookies()
        guard let url = URL(string: activeBaseURL + "/") else {
            DispatchQueue.main.async { completion(self.accountUsername) }
            return
        }
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 20

        URLSession.shared.dataTask(with: req) { [weak self] data, resp, _ in
            guard let self = self else { return }
            if let host = (resp as? HTTPURLResponse)?.url?.host, host.hasSuffix("pornhub.com") {
                self.activeHost = host
            }
            var resolved = self.accountUsername
            if let data = data,
               let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
               let found = self.extractAuthenticatedUsername(from: html),
               !found.isEmpty {
                resolved = found
                self.accountUsername = found
            }
            self.captureCurrentHTTPCookies()
            DispatchQueue.main.async { completion(resolved) }
        }.resume()
    }

    /// Extracts ONLY the logged-in user's own username (never random video uploader links).
    func extractAuthenticatedUsername(from html: String) -> String? {
        let strictPatterns = [
            "id=\"headerProfileMenu\"[\\s\\S]{0,900}?href=\"/(?:users|model|pornstar)/([A-Za-z0-9_.-]+)\"",
            "class=\"[^\"]*userMenu[^\"]*\"[\\s\\S]{0,1400}?href=\"/(?:users|model|pornstar)/([A-Za-z0-9_.-]+)\"",
            "id=\"profileMenuDropdown\"[\\s\\S]{0,1400}?href=\"/(?:users|model|pornstar)/([A-Za-z0-9_.-]+)\"",
            "id=\"mobileProfileMenu\"[\\s\\S]{0,1400}?href=\"/(?:users|model|pornstar)/([A-Za-z0-9_.-]+)\"",
            "data-username=\"([A-Za-z0-9_.-]+)\"",
            "\"profileUrl\"\\s*:\\s*\"\\\\?/(?:users|model|pornstar)\\\\?/([A-Za-z0-9_.-]+)\"",
            "\"userProfileUrl\"\\s*:\\s*\"\\\\?/(?:users|model|pornstar)\\\\?/([A-Za-z0-9_.-]+)\"",
            "href=\"/users/([A-Za-z0-9_.-]+)/subscriptions\"",
            "href=\"/users/([A-Za-z0-9_.-]+)/videos/favorites\"",
            "href=\"/users/([A-Za-z0-9_.-]+)/videos/recent\"",
            "href=\"/users/([A-Za-z0-9_.-]+)/playlists\""
        ]
        let reserved: Set<String> = ["login", "signup", "discover", "search", "logout", "create_account_select", "model_signup", "videos_overview"]
        for pattern in strictPatterns {
            if let candidate = firstGroup(pattern, in: html),
               !candidate.isEmpty,
               !candidate.contains("@"),
               !reserved.contains(candidate.lowercased()) {
                return candidate
            }
        }
        return nil
    }

    // MARK: - Logout

    func logout(completion: (() -> Void)? = nil) {
        isLoggedIn = false
        accountUsername = ""
        autocompleteToken = nil

        deleteKeychainItem(service: keychainCredsService, account: keychainAccountName)
        deleteKeychainItem(service: keychainCookiesService, account: keychainAccountName)
        UserDefaults.standard.removeObject(forKey: cookieBackupDefaultsKey)

        HTTPCookieStorage.shared.cookies?.forEach { HTTPCookieStorage.shared.deleteCookie($0) }
        ensureAgeCookies()

        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .didUpdateAccountSession, object: nil)
            completion?()
        }
    }

    // MARK: - Form Parsing Helpers

    private func extractLoginFormFields(from html: String) -> [String: String] {
        let scope = firstGroup("<form[^>]*class=\"[^\"]*js-loginForm[^\"]*\"[^>]*>([\\s\\S]*?)</form>", in: html) ?? html
        var fields: [String: String] = [:]
        guard let regex = try? NSRegularExpression(pattern: "<input\\b[^>]*>", options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return fields
        }
        let ns = scope as NSString
        for match in regex.matches(in: scope, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: match.range)
            let inputType = (attribute("type", in: tag) ?? "text").lowercased()
            guard inputType == "hidden",
                  let name = attribute("name", in: tag) else { continue }
            let value = attribute("value", in: tag) ?? ""
            if fields[name] == nil {
                fields[name] = value
            }
        }
        return fields
    }

    private func attribute(_ name: String, in tag: String) -> String? {
        let pattern = "\\b" + NSRegularExpression.escapedPattern(for: name) + "\\s*=\\s*\"([^\"]*)\""
        return firstGroup(pattern, in: tag)
    }

    private func firstGroup(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1,
              m.range(at: 1).location != NSNotFound else {
            return nil
        }
        return ns.substring(with: m.range(at: 1))
    }

    private func formEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    private static func boolValue(_ any: Any?) -> Bool {
        if let b = any as? Bool { return b }
        if let i = any as? Int { return i != 0 }
        if let s = any as? String {
            let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return lower == "1" || lower == "true" || lower == "pass" || lower == "ok"
        }
        return false
    }

    private static func stringValue(_ any: Any?) -> String {
        if let s = any as? String { return s }
        if let i = any as? Int { return String(i) }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    private static func cleanServerMessage(_ raw: String) -> String {
        raw.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func finishOutcome(_ outcome: LoginOutcome, _ completion: @escaping (LoginOutcome) -> Void) {
        DispatchQueue.main.async { completion(outcome) }
    }

    // MARK: - Keychain Helpers (Encrypted OS Storage)

    private func saveCredentialsToKeychain(identifier: String, password: String) {
        let dict: [String: String] = ["id": identifier, "pw": password]
        guard let data = try? JSONEncoder().encode(dict) else { return }
        saveKeychainData(data, service: keychainCredsService, account: keychainAccountName)
    }

    private func loadCredentialsFromKeychain() -> (identifier: String, password: String)? {
        guard let data = loadKeychainData(service: keychainCredsService, account: keychainAccountName),
              let dict = try? JSONDecoder().decode([String: String].self, from: data),
              let id = dict["id"], !id.isEmpty,
              let pw = dict["pw"], !pw.isEmpty else {
            return nil
        }
        return (id, pw)
    }

    private func saveKeychainData(_ data: Data, service: String, account: String) {
        deleteKeychainItem(service: service, account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private func loadKeychainData(service: String, account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess else { return nil }
        return item as? Data
    }

    private func deleteKeychainItem(service: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
