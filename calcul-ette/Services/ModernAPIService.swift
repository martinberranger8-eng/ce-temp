//
//  ModernAPIService_V43.swift
//  calcul'ette
//
//  V43.1 : délais réseau raccourcis (20 s au lieu de 35 s ; page vidéo 12 s, liste des flux 10 s).
//
//  V36:
//    - Full `phub.js` `subscribeAjax` parity (`data-subscribe-url` / `data-unsubscribe-url`
//      via POST + token fallbacks across Pornstars, Models, Channels, Users, and Watch pages).
//    - Extracts video Uploader/Creator + verified Star slugs from `/view_video.php`.
//    - Fixes Watch History (`Historique`) false `sessionExpired` on `?page=N` HTTP 404.
//    - Honors `AppSettings.shared.preferredVideoQuality` & `onlyHDByDefault`.
//
//  calcul'ette
//
//  V35: 100% Native async service — zero WebKit dependencies, zero site screens.
//  Upgrades over V34:
//    1. Subscriptions (`accountSubscriptions`): parallel multi-tab fetch across
//       `/users/<u>/subscriptions`, `/users/<u>/pornstar_subscriptions`, and
//       `/users/<u>/channel_subscriptions` (clean unpaginated URLs on page 1),
//       `/subscriptions` video-feed creator fallback, canonical deduplication,
//       and instant sync with `AccountSession` on subscribe/unsubscribe.
//    2. Crisp 480x270 16:9 native thumbnails on Home (`trendingSections`) and
//       Search (`searchVideos`) instead of letterboxed 320x240 Webmasters thumbs,
//       plus 640x360 HD `posterURL` extraction on `VideoDetail`.
//

import Foundation

enum ModernAPIError: Error, LocalizedError {
    case invalidURL
    case noData
    case httpStatus(Int)
    case sessionExpired
    case decoding(Error)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "URL invalide"
        case .noData: return "Aucune donnée reçue"
        case .httpStatus(let c): return "Erreur HTTP \(c)"
        case .sessionExpired: return "Session expirée — reconnectez-vous dans l'onglet Compte."
        case .decoding(let e): return "Décodage : \(e.localizedDescription)"
        }
    }
}

final class ModernAPIService {
    static let shared = ModernAPIService()

    private var base: String { AccountSession.shared.activeBaseURL }
    private let fallbackBase = "https://www.pornhub.com"
    private let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1"

    private var femaleStarsCache: [ProfileResult]?
    private var maleStarNames: Set<String> = []
    private var categoriesCache: [(id: Int, name: String)]?

    private init() {
        AccountSession.shared.ensureFreshCookies()
        NotificationCenter.default.addObserver(forName: .torStateChanged, object: nil, queue: .main) { [weak self] _ in
            self?.rebuildAnonymousSession()
        }
    }

    // MARK: - Networking

    private func request(path: String, query: [String: String] = [:], customBase: String? = nil) -> URLRequest? {
        let root = customBase ?? base
        let cleanPath = path.hasPrefix("/") ? path : "/" + path
        var comps = URLComponents(string: root + cleanPath)
        if !query.isEmpty {
            let existing = comps?.queryItems ?? []
            comps?.queryItems = existing + query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = comps?.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/html;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.timeoutInterval = 20
        return req
    }

    private func request(absoluteURL string: String) -> URLRequest? {
        var normalized = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.hasPrefix("http://") {
            normalized = "https://" + String(normalized.dropFirst(7))
        } else if normalized.hasPrefix("/") {
            normalized = base + normalized
        }
        guard let url = URL(string: normalized) else { return nil }
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/html;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.timeoutInterval = 20
        return req
    }

    private var anonymousSession: URLSession = ModernAPIService.makeAnonymousSession()

    private static func makeAnonymousSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.httpCookieStorage = nil
        cfg.timeoutIntervalForRequest = 20
        TorService.apply(to: cfg, route: .api)
        return URLSession(configuration: cfg)
    }

    private func rebuildAnonymousSession() {
        let old = anonymousSession
        anonymousSession = ModernAPIService.makeAnonymousSession()
        old.finishTasksAndInvalidate()
    }

    /// Performs an HTTP GET completely isolated from the user's logged-in account cookies
    /// (sending only age-gate cookies) so inspecting a video sheet (`VideoDetailViewController`)
    /// NEVER triggers Pornhub's server-side Watch History (`/users/<u>/videos/recent`).
    private func anonymousDataWithResponse(with baseReq: URLRequest) async throws -> (Data, HTTPURLResponse?) {
        var req = baseReq
        req.httpShouldHandleCookies = false
        req.setValue("accessAgeDisclaimerPH=1; accessPH=1", forHTTPHeaderField: "Cookie")
        return try await withCheckedThrowingContinuation { cont in
            anonymousSession.dataTask(with: req) { data, resp, err in
                if let err = err { cont.resume(throwing: err); return }
                guard let data = data else { cont.resume(throwing: ModernAPIError.noData); return }
                let http = resp as? HTTPURLResponse
                if let http = http, http.statusCode >= 400 {
                    cont.resume(throwing: ModernAPIError.httpStatus(http.statusCode))
                    return
                }
                cont.resume(returning: (data, http))
            }.resume()
        }
    }

    private func dataWithResponse(with req: URLRequest) async throws -> (Data, HTTPURLResponse?) {
        try await withCheckedThrowingContinuation { cont in
            TorService.shared.sharedSession.dataTask(with: req) { data, resp, err in
                if let err = err { cont.resume(throwing: err); return }
                guard let data = data else { cont.resume(throwing: ModernAPIError.noData); return }
                let http = resp as? HTTPURLResponse
                if let host = http?.url?.host, host.hasSuffix("pornhub.com") {
                    AccountSession.shared.activeHost = host
                }
                if let http = http, http.statusCode >= 400 {
                    cont.resume(throwing: ModernAPIError.httpStatus(http.statusCode))
                    return
                }
                cont.resume(returning: (data, http))
            }.resume()
        }
    }

    private func data(with req: URLRequest) async throws -> Data {
        try await dataWithResponse(with: req).0
    }

    // MARK: - Straight-only guard

    private func isBanned(_ text: String?) -> Bool {
        guard let text = text?.lowercased(), !text.isEmpty else { return false }
        let words = ["gay", "trans", "shemale", "sissy", "bisexual", "twink", "ladyboy", "femboy"]
        return words.contains { text.contains($0) }
    }

    private func isStraight(_ video: Video) -> Bool {
        guard (video.segment ?? "").lowercased() == "straight" else { return false }
        if isBanned(video.title) { return false }
        if let cats = video.categories, cats.contains(where: { isBanned($0.category) }) { return false }
        if let tags = video.tags, tags.contains(where: { isBanned($0.tag_name) }) { return false }
        return true
    }

    private func isFemaleProfileName(_ name: String) -> Bool {
        !maleStarNames.contains(name.lowercased()) && !isBanned(name)
    }

    func isVideoAllowed(_ video: Video) -> Bool {
        isStraight(video)
    }

    // MARK: - Session verification helper

    private func htmlIndicatesLoggedIn(_ html: String) -> Bool {
        if html.contains("\"liu\":true") || html.contains("\"liu\":1") { return true }
        if firstCapture(pattern: "var\\s+liuIdOrNull\\s*=\\s*\"([^\"]+)\"", in: html) != nil { return true }
        if html.contains("id=\"headerProfileMenu\"") || html.contains("/user/logout") { return true }
        if AccountSession.shared.extractAuthenticatedUsername(from: html) != nil { return true }
        return false
    }

    private func htmlExplicitlyLoggedOut(_ html: String) -> Bool {
        if html.contains("\"liu\":false") || html.contains("var liuIdOrNull = null") {
            return !htmlIndicatesLoggedIn(html)
        }
        return false
    }

    // MARK: - Video Search (480x270 16:9 Native HTML Primary + Webmasters Fallback)

    func searchVideos(query: String, filters: SearchFilters, page: Int) async throws -> [Video] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)

        // When no strict numeric rating filter is active, prefer native HTML search/browse for crisp 480x270 16:9 thumbnails!
        if filters.minimumRating == 0 {
            if let htmlVideos = try? await searchVideosHTML(term: term, page: page, filters: filters),
               !htmlVideos.isEmpty {
                var filtered = htmlVideos.filter { v in
                    guard isStraight(v) else { return false }
                    if filters.minimumDurationMinutes > 0, durationMinutes(v.duration) < filters.minimumDurationMinutes {
                        return false
                    }
                    return true
                }
                if filters.sort == .longest {
                    filtered.sort { durationMinutes($0.duration) > durationMinutes($1.duration) }
                }
                if !filtered.isEmpty {
                    return filtered
                }
            }
        }

        return try await searchVideosWebmasters(term: term, filters: filters, page: page)
    }

    private func searchVideosWebmasters(term: String, filters: SearchFilters, page: Int) async throws -> [Video] {
        var params = ["page": "\(page)", "orientation": "straight"]
        if !term.isEmpty { params["search"] = term }
        if let cat = filters.category, !cat.isEmpty { params["category"] = cat }
        switch filters.sort {
        case .views: params["ordering"] = "mostviewed"
        case .rating: params["ordering"] = "rating"
        case .newest: params["ordering"] = "newest"
        case .longest: params["ordering"] = "mostviewed"
        case .relevant: break
        }
        guard let req = request(path: "/webmasters/search", query: params, customBase: fallbackBase) else {
            throw ModernAPIError.invalidURL
        }
        let jsonVideos: [Video]
        do {
            let payload = try await self.data(with: req)
            let decoded = try JSONDecoder().decode(VideosResponseModel.self, from: payload).videos
            if decoded.isEmpty, !term.isEmpty {
                jsonVideos = try await searchVideosHTML(term: term, page: page, filters: filters)
            } else {
                jsonVideos = decoded
            }
        } catch {
            let fallback = try? await searchVideosHTML(term: term, page: page, filters: filters)
            guard let found = fallback else { throw error }
            jsonVideos = found
        }
        var videos = jsonVideos.filter { v in
            guard isStraight(v) else { return false }
            if filters.minimumRating > 0, (v.rating ?? 0) < Double(filters.minimumRating) { return false }
            if filters.minimumDurationMinutes > 0, durationMinutes(v.duration) < filters.minimumDurationMinutes { return false }
            if filters.onlyHD {
                let hasHD = v.thumbs?.contains { (Int($0.width ?? "") ?? 0) >= 640 } ?? false
                if !hasHD { return false }
            }
            return true
        }
        if filters.sort == .longest { videos.sort { durationMinutes($0.duration) > durationMinutes($1.duration) } }
        return videos
    }

    private func searchVideosHTML(term: String, page: Int, filters: SearchFilters) async throws -> [Video] {
        AccountSession.shared.ensureFreshCookies()
        var params: [String: String] = [:]
        if page > 1 { params["page"] = "\(page)" }

        let path: String
        if !term.isEmpty {
            path = "/video/search"
            params["search"] = term
            if let category = filters.category, !category.isEmpty {
                params["filter_category"] = category
            }
        } else if let category = filters.category, !category.isEmpty {
            path = "/video/search"
            params["search"] = category
        } else {
            path = "/video"
        }

        switch filters.sort {
        case .views: params["o"] = "mv"
        case .rating: params["o"] = "tr"
        case .newest: params["o"] = "cm"
        case .longest: params["o"] = "lg"
        case .relevant: break
        }
        if filters.onlyHD || AppSettings.shared.onlyHDByDefault {
            params["hd"] = "1"
        }

        guard var pageRequest = request(path: path, query: params) else { throw ModernAPIError.invalidURL }
        pageRequest.setValue(base + "/", forHTTPHeaderField: "Referer")
        let payload = try await data(with: pageRequest)
        let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) ?? ""
        let found = HtmlParserService.shared.parseSearchVideosHTML(html)
        guard !found.isEmpty else { throw ModernAPIError.noData }
        return found
    }

    private func fetchBrowseVideosHTML(path: String, query: [String: String] = [:]) async -> [Video]? {
        AccountSession.shared.ensureFreshCookies()
        var effectiveQuery = query
        if AppSettings.shared.onlyHDByDefault && path == "/video" {
            effectiveQuery["hd"] = "1"
        }
        guard var req = request(path: path, query: effectiveQuery) else { return nil }
        req.setValue(base + "/", forHTTPHeaderField: "Referer")
        guard let payload = try? await data(with: req),
              let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) else {
            return nil
        }
        let parsed = HtmlParserService.shared.parseVideos(html).filter { isStraight($0) }
        return parsed.isEmpty ? nil : parsed
    }

    func profileVideos(name: String, page: Int) async throws -> [Video] {
        try await searchVideos(query: name, filters: SearchFilters(minimumRating: 0), page: page)
    }

    enum ProfileVideoSort: String, CaseIterable {
        case recent
        case mostViewed
        case topRated
        case longest

        var title: String {
            switch self {
            case .recent: return "Récentes"
            case .mostViewed: return "Plus vues"
            case .topRated: return "Mieux notées"
            case .longest: return "Plus longues"
            }
        }

        var iconName: String {
            switch self {
            case .recent: return "clock.fill"
            case .mostViewed: return "flame.fill"
            case .topRated: return "hand.thumbsup.fill"
            case .longest: return "timer"
            }
        }

        static func availableSorts(for kind: ProfileKind, path: String = "") -> [ProfileVideoSort] {
            let lower = path.lowercased()
            if kind == .channels || lower.contains("/channel") {
                return [.recent, .mostViewed, .topRated]
            }
            if lower.contains("/users/") {
                return [.recent]
            }
            return [.recent, .mostViewed, .topRated, .longest]
        }

        func queryParam(isChannel: Bool) -> (String, String)? {
            switch self {
            case .recent:
                return nil
            case .mostViewed:
                return ("o", isChannel ? "vi" : "mv")
            case .topRated:
                return ("o", isChannel ? "ra" : "tr")
            case .longest:
                return isChannel ? nil : ("o", "lg")
            }
        }
    }

    struct ProfilePageResponse {
        let videos: [Video]
        let header: HtmlParserService.RichProfileHeaderMetadata?
        let resolvedKind: ProfileKind
        let resolvedBaseURL: String?
    }

    private static func stripProfileSubpathSuffix(_ rawURL: String) -> String {
        var clean = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if let qIdx = clean.firstIndex(of: "?") {
            clean = String(clean[..<qIdx])
        }
        if let hIdx = clean.firstIndex(of: "#") {
            clean = String(clean[..<hIdx])
        }
        while clean.hasSuffix("/") {
            clean.removeLast()
        }
        let lower = clean.lowercased()
        for suffix in ["/videos/public", "/videos/upload", "/videos/favorites", "/videos"] {
            if lower.hasSuffix(suffix) {
                clean = String(clean.dropLast(suffix.count))
                break
            }
        }
        while clean.hasSuffix("/") {
            clean.removeLast()
        }
        return clean
    }

    private static func buildProfileVideoURL(baseURL: String, subpath: String, page: Int, sort: ProfileVideoSort) -> String {
        let isChannel = baseURL.lowercased().contains("/channel")
        var queryParts: [String] = []
        if let (k, v) = sort.queryParam(isChannel: isChannel) {
            queryParts.append("\(k)=\(v)")
        }
        if page > 1 {
            queryParts.append("page=\(page)")
        }
        let full = baseURL + subpath
        return queryParts.isEmpty ? full : "\(full)?\(queryParts.joined(separator: "&"))"
    }

    func fetchFullProfilePage(for profile: ProfileResult,
                              kind: ProfileKind,
                              page: Int,
                              sort: ProfileVideoSort = .recent) async throws -> ProfilePageResponse {
        AccountSession.shared.ensureFreshCookies()
        let baseCandidates = normalizedProfileURLCandidates(for: profile, kind: kind)
        var bestHeaderOnly: (HtmlParserService.RichProfileHeaderMetadata, ProfileKind, String)?

        for candidate in baseCandidates {
            let cleanBase = Self.stripProfileSubpathSuffix(candidate)
            guard !cleanBase.isEmpty else { continue }
            let lowerBase = cleanBase.lowercased()

            let subpaths: [String]
            if lowerBase.contains("/users/") {
                subpaths = ["/videos/public", "/videos", ""]
            } else if sort != .recent {
                subpaths = ["/videos"]
            } else {
                subpaths = ["/videos", ""]
            }

            for sub in subpaths {
                let vurl = Self.buildProfileVideoURL(baseURL: cleanBase, subpath: sub, page: page, sort: sort)
                guard var req = request(absoluteURL: vurl) else { continue }
                req.setValue(base + "/", forHTTPHeaderField: "Referer")

                guard let (payload, http) = try? await dataWithResponse(with: req) else { continue }
                let statusCode = http?.statusCode ?? 200
                if statusCode >= 400 { continue }

                let finalURLStr = http?.url?.absoluteString ?? vurl
                let finalPath = http?.url?.path.lowercased() ?? ""
                if finalPath == "/pornstars" || finalPath == "/channels" || finalPath == "/models" || finalPath == "/" {
                    continue
                }

                let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) ?? ""
                guard !html.isEmpty else { continue }

                let resolvedBase = Self.stripProfileSubpathSuffix(finalURLStr)
                let lowerResolved = resolvedBase.lowercased()
                let resolvedKind: ProfileKind = lowerResolved.contains("/channel")
                    ? .channels
                    : (lowerResolved.contains("/pornstar/") ? .pornstars : (lowerResolved.contains("/model/") ? .models : kind))

                let header = (page == 1) ? HtmlParserService.shared.extractRichProfileHeaderInfo(from: html) : nil
                let parsed = HtmlParserService.shared.parseProfilePageVideos(html).filter { isStraight($0) }

                if !parsed.isEmpty {
                    return ProfilePageResponse(
                        videos: parsed,
                        header: header,
                        resolvedKind: resolvedKind,
                        resolvedBaseURL: resolvedBase
                    )
                }

                if page == 1, bestHeaderOnly == nil, let h = header,
                   (h.displayName != nil || h.avatarURL != nil || h.coverURL != nil) {
                    bestHeaderOnly = (h, resolvedKind, resolvedBase)
                }
            }
        }

        if page == 1, sort == .recent {
            let fallbackVideos = (try? await profileVideos(name: profile.name, page: page)) ?? []
            if !fallbackVideos.isEmpty || bestHeaderOnly != nil {
                return ProfilePageResponse(
                    videos: fallbackVideos,
                    header: bestHeaderOnly?.0,
                    resolvedKind: bestHeaderOnly?.1 ?? kind,
                    resolvedBaseURL: bestHeaderOnly?.2
                )
            }
        } else if page > 1 {
            return ProfilePageResponse(videos: [], header: nil, resolvedKind: kind, resolvedBaseURL: nil)
        }

        let fallback = try await profileVideos(name: profile.name, page: page)
        return ProfilePageResponse(
            videos: fallback,
            header: bestHeaderOnly?.0,
            resolvedKind: bestHeaderOnly?.1 ?? kind,
            resolvedBaseURL: bestHeaderOnly?.2
        )
    }

    func profileVideos(for profile: ProfileResult, kind: ProfileKind, page: Int) async throws -> [Video] {
        let res = try await fetchFullProfilePage(for: profile, kind: kind, page: page, sort: .recent)
        return res.videos
    }

    private func durationMinutes(_ t: String?) -> Int {
        guard let t = t else { return 0 }
        let p = t.split(separator: ":").compactMap { Int($0) }
        return p.count >= 3 ? (p[0] * 60 + p[1]) : (p.count == 2 ? p[0] : (p.count == 1 ? p[0] : 0))
    }

    func videoDetail(id: String) async throws -> Video? {
        guard let req = request(path: "/webmasters/video_by_id", query: ["id": id], customBase: fallbackBase) else {
            throw ModernAPIError.invalidURL
        }
        let data = try await data(with: req)
        return try JSONDecoder().decode(VideoResult.self, from: data).video
    }

    // MARK: - Stream resolution (multi-candidate MP4 + HLS, redirect-aware)

    struct StreamCandidate {
        let url: URL
        let source: String
        let detail: String
        let referer: String
    }

    struct StreamResolution {
        let candidates: [StreamCandidate]
        let source: String
        let detail: String

        var url: URL? { candidates.first?.url }
    }

    func videoStreamURL(id: String) async -> URL? {
        await resolveStream(id: id).url
    }

    func resolveStream(id: String, recordView: Bool = true) async -> StreamResolution {
        AccountSession.shared.ensureFreshCookies()

        // V41 : `recordView = false` pour les téléchargements hors ligne (aucune vue / aucun historique).
        let page = await videoPage(id: id, recordView: recordView)
        guard let html = page.html else {
            return StreamResolution(candidates: [], source: "none", detail: "Page vidéo : \(page.detail).")
        }

        let pageReferer = page.finalURL?.absoluteString ?? "\(base)/view_video.php?viewkey=\(id)"
        let definitions = Self.mediaDefinitions(in: html)
        var candidates: [StreamCandidate] = []
        var problems: [String] = []

        let mp4Endpoints = definitions
            .filter { (($0["format"] as? String) ?? "").lowercased() == "mp4" }
            .compactMap { $0["videoUrl"] as? String }
            .filter { !$0.isEmpty }

        if let rawEndpoint = mp4Endpoints.first {
            let resolvedEndpointURL: URL? = {
                if rawEndpoint.hasPrefix("http") {
                    return URL(string: rawEndpoint)
                }
                if let basePageURL = page.finalURL ?? URL(string: base) {
                    return URL(string: rawEndpoint, relativeTo: basePageURL)?.absoluteURL
                }
                return URL(string: base + (rawEndpoint.hasPrefix("/") ? rawEndpoint : "/" + rawEndpoint))
            }()

            if let epURL = resolvedEndpointURL, var req = request(absoluteURL: epURL.absoluteString) {
                req.setValue(pageReferer, forHTTPHeaderField: "Referer")
                req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
                req.timeoutInterval = 10
                do {
                    let payload = try await data(with: req)
                    if let items = try? JSONSerialization.jsonObject(with: payload) as? [[String: Any]] {
                        let parsed = items.compactMap { item -> (Int, URL)? in
                            guard let s = item["videoUrl"] as? String, !s.isEmpty,
                                  let u = URL(string: s) else { return nil }
                            return (Self.parseHeight(from: item), u)
                        }
                        let targetHeight = AppSettings.shared.preferredVideoQuality.targetHeight
                        let ordered = parsed.sorted { a, b in
                            let wa = (a.0 <= targetHeight && a.0 > 0) ? 1 : 0
                            let wb = (b.0 <= targetHeight && wb_ok(b.0)) ? 1 : 0
                            if wa != wb { return wa > wb }
                            if wa == 1 { return a.0 > b.0 }
                            return abs(a.0 - targetHeight) < abs(b.0 - targetHeight)
                        }
                        for entry in ordered {
                            candidates.append(StreamCandidate(
                                url: entry.1,
                                source: "mp4",
                                detail: "MP4 \(entry.0)p",
                                referer: pageReferer
                            ))
                        }
                        if candidates.isEmpty { problems.append("get_media: liste vide") }
                    } else {
                        problems.append("get_media: JSON invalide")
                    }
                } catch {
                    problems.append("get_media: \(Self.shortError(error))")
                }
            } else {
                problems.append("get_media: URL invalide")
            }
        } else {
            problems.append("get_media: endpoint absent")
        }

        let hlsItems = definitions
            .filter { (($0["format"] as? String) ?? "").lowercased() == "hls" }
            .compactMap { item -> (Int, URL)? in
                guard let string = item["videoUrl"] as? String, !string.isEmpty,
                      let url = URL(string: string) else { return nil }
                return (Self.parseHeight(from: item), url)
            }
            .sorted { a, b in
                let targetHeight = AppSettings.shared.preferredVideoQuality.targetHeight
                let wa = (a.0 <= targetHeight && a.0 > 0) ? 1 : 0
                let wb = (b.0 <= targetHeight && b.0 > 0) ? 1 : 0
                if wa != wb { return wa > wb }
                if wa == 1 { return a.0 > b.0 }
                return abs(a.0 - targetHeight) < abs(b.0 - targetHeight)
            }

        for entry in hlsItems {
            candidates.append(StreamCandidate(
                url: entry.1,
                source: "hls",
                detail: "HLS \(entry.0)p",
                referer: pageReferer
            ))
        }

        AccountSession.shared.captureCurrentHTTPCookies()

        if let first = candidates.first {
            return StreamResolution(candidates: candidates, source: first.source, detail: first.detail)
        }
        problems.append("HLS: aucun flux")
        return StreamResolution(candidates: [], source: "none", detail: problems.joined(separator: " · "))
    }

    private func wb_ok(_ height: Int) -> Bool { height > 0 }

    private static func parseHeight(from item: [String: Any]) -> Int {
        if let h = item["height"] as? Int { return h }
        if let hs = item["height"] as? String, let h = Int(hs) { return h }
        if let q = item["quality"] as? Int { return q }
        if let qs = item["quality"] as? String, let q = Int(qs) { return q }
        return 0
    }

    private func videoPage(id: String, recordView: Bool = true) async -> (html: String?, finalURL: URL?, detail: String) {
        AccountSession.shared.ensureFreshCookies()
        guard var req = request(path: "/view_video.php", query: ["viewkey": id]) else {
            return (nil, nil, "URL invalide")
        }
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 12
        req.setValue(base + "/", forHTTPHeaderField: "Referer")
        do {
            let (payload, http) = try await dataWithResponse(with: req)
            let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1)
            AccountSession.shared.captureCurrentHTTPCookies()

            // Trigger Pornhub's view-count/watch-history ping ONLY here when stream is actually launched
            if let html = html, recordView, AccountSession.shared.isLoggedIn {
                if let vcRaw = firstCapture(pattern: "\"vcServerUrl\"\\s*:\\s*\"([^\"]+)\"", in: html) {
                    let vcPath = vcRaw.replacingOccurrences(of: "\\/", with: "/").replacingOccurrences(of: "&amp;", with: "&")
                    let originURL = http?.url ?? URL(string: base)!
                    if let pingURL = URL(string: vcPath, relativeTo: originURL)?.absoluteURL,
                       var pingReq = request(absoluteURL: pingURL.absoluteString) {
                        pingReq.setValue(originURL.absoluteString, forHTTPHeaderField: "Referer")
                        Task.detached { [weak self] in
                            _ = try? await self?.dataWithResponse(with: pingReq)
                            await MainActor.run {
                                NotificationCenter.default.post(name: .didUpdateWatchHistory, object: nil)
                            }
                        }
                    }
                } else {
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .didUpdateWatchHistory, object: nil)
                    }
                }
            }

            return (html, http?.url, "HTTP 200")
        } catch {
            return (nil, nil, Self.shortError(error))
        }
    }

    private static func mediaDefinitions(in html: String) -> [[String: Any]] {
        guard let arrayText = Self.jsonArray(after: "\"mediaDefinitions\":", in: html),
              let arrayData = arrayText.data(using: .utf8),
              let items = try? JSONSerialization.jsonObject(with: arrayData) as? [[String: Any]] else { return [] }
        return items
    }

    private static func shortError(_ error: Error) -> String {
        if let api = error as? ModernAPIError { return api.errorDescription ?? api.localizedDescription }
        return (error as NSError).localizedDescription
    }

    private static func jsonArray(after marker: String, in text: String) -> String? {
        guard let range = text.range(of: marker) else { return nil }
        var depth = 0
        var started = false
        var out = ""
        var inString = false
        var escaped = false
        for ch in text[range.upperBound...] {
            if inString {
                out.append(ch)
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
                continue
            }
            if ch == "\"" { inString = true; out.append(ch); continue }
            if ch == "[" { depth += 1; started = true; out.append(ch); continue }
            if ch == "]" {
                depth -= 1
                out.append(ch)
                if started && depth == 0 { break }
                continue
            }
            if started { out.append(ch) }
        }
        return started ? out : nil
    }

    // MARK: - Profiles & Popular Directory

    func popularProfiles(kindIndex: Int, page: Int) async throws -> [ProfileResult] {
        AccountSession.shared.ensureFreshCookies()
        if maleStarNames.isEmpty { _ = try? await loadStars() }

        switch kindIndex {
        case 2: // Modèles
            var q = ["performerType": "amateur"]
            if page > 1 { q["page"] = "\(page)" }
            guard let req = request(path: "/pornstars", query: q) else {
                throw ModernAPIError.invalidURL
            }
            let html = String(data: try await data(with: req), encoding: .utf8) ?? ""
            let parsed = HtmlParserService.shared.parsePornstars(html)
                .filter { isFemaleProfileName($0.name) }
                .map { p in
                    ProfileResult(id: p.id, name: p.name, kind: .models,
                                  avatarURL: p.avatarURL, videoCountText: p.videoCountText,
                                  viewsText: p.viewsText, path: p.path)
                }
            if !parsed.isEmpty { return parsed }
            let all = try await loadStars()
            let sliceStart = max(0, (page - 1) * 40)
            guard sliceStart < all.count else { return [] }
            return Array(all[sliceStart..<min(all.count, sliceStart + 40)])

        case 3: // Chaînes
            var q = ["o": "rk"]
            if page > 1 { q["page"] = "\(page)" }
            guard let req = request(path: "/channels", query: q) else {
                throw ModernAPIError.invalidURL
            }
            let html = String(data: try await data(with: req), encoding: .utf8) ?? ""
            return HtmlParserService.shared.parseChannels(html).filter {
                !isBanned($0.name) && !isBanned($0.path)
            }

        default: // Tous (0) ou Stars (1)
            let q = page > 1 ? ["page": "\(page)"] : [:]
            guard let req = request(path: "/pornstars", query: q) else {
                throw ModernAPIError.invalidURL
            }
            let html = String(data: try await data(with: req), encoding: .utf8) ?? ""
            return HtmlParserService.shared.parsePornstars(html).filter { isFemaleProfileName($0.name) }
        }
    }

    func searchProfiles(query: String, kind: ProfileKind, page: Int) async throws -> [ProfileResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        switch kind {
        case .pornstars:
            if maleStarNames.isEmpty { _ = try? await loadStars() }
            guard let req = request(path: "/pornstars/search", query: ["search": q, "page": "\(page)"]) else {
                throw ModernAPIError.invalidURL
            }
            let html = String(data: try await data(with: req), encoding: .utf8) ?? ""
            return HtmlParserService.shared.parsePornstars(html).filter { isFemaleProfileName($0.name) }

        case .channels:
            guard let req = request(path: "/channels/search", query: ["channelSearch": q, "page": "\(page)"]) else {
                throw ModernAPIError.invalidURL
            }
            let html = String(data: try await data(with: req), encoding: .utf8) ?? ""
            return HtmlParserService.shared.parseChannels(html).filter {
                !isBanned($0.name) && !isBanned($0.path)
            }

        case .models:
            let suggestions = try await searchSuggestions(query: q)
            var results: [ProfileResult] = []
            var seen = Set<String>()
            for item in suggestions.models {
                guard isFemaleProfileName(item.name), seen.insert(item.slug).inserted else { continue }
                let cleanSlug = Self.extractProfileSlug(from: item.slug) ?? item.slug
                let path = "\(base)/model/\(cleanSlug)"
                results.append(AccountSession.normalizedSubscription(ProfileResult(
                    id: path,
                    name: item.name,
                    kind: .models,
                    avatarURL: nil,
                    videoCountText: nil,
                    viewsText: nil,
                    path: path
                )))
            }
            if results.isEmpty {
                let stars = try await loadStars()
                results = Array(stars.filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(40))
            }
            return results
        }
    }

    func searchAllProfiles(query: String, page: Int) async -> [ProfileResult] {
        await withTaskGroup(of: [ProfileResult].self) { group in
            for k in [ProfileKind.pornstars, .models, .channels] {
                group.addTask { (try? await self.searchProfiles(query: query, kind: k, page: page)) ?? [] }
            }
            var merged: [ProfileResult] = []
            var seen = Set<String>()
            for await r in group {
                for p in r {
                    guard seen.insert(p.id).inserted else { continue }
                    merged.append(p)
                }
            }
            return merged.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    func loadStars() async throws -> [ProfileResult] {
        if let c = femaleStarsCache { return c }
        guard let req = request(path: "/webmasters/stars_detailed", customBase: fallbackBase) else {
            throw ModernAPIError.invalidURL
        }
        let data = try await data(with: req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let stars = json["stars"] as? [[String: Any]] else { throw ModernAPIError.noData }
        var res: [ProfileResult] = []
        var males = Set<String>()
        for item in stars {
            guard let s = item["star"] as? [String: Any],
                  let rawName = s["star_name"] as? String else { continue }
            let name = rawName.trimmingCharacters(in: CharacterSet(charactersIn: ", ").union(.whitespacesAndNewlines))
            guard !name.isEmpty else { continue }
            let gender = (s["gender"] as? String)?.lowercased()
            if gender == "male" {
                males.insert(name.lowercased())
                continue
            }
            if isBanned(name) { continue }
            let rawURL = (s["star_url"] as? String) ?? ""
            let cleanPath = Self.sanitizeStarURL(rawURL, fallbackName: name)
            let thumb = s["star_thumb"] as? String
            let count = s["videos_count_all"] as? String
            res.append(AccountSession.normalizedSubscription(ProfileResult(
                id: cleanPath,
                name: name,
                kind: .pornstars,
                avatarURL: thumb,
                videoCountText: count.map { "\($0) vidéos" },
                viewsText: nil,
                path: cleanPath
            )))
        }
        maleStarNames = males
        femaleStarsCache = res
        return res
    }

    static func sanitizeStarURL(_ raw: String, fallbackName: String = "") -> String {
        if let comps = URLComponents(string: raw),
           let items = comps.queryItems,
           let slug = items.first(where: { $0.name.lowercased() == "pornstar" })?.value,
           !slug.isEmpty {
            return "https://www.pornhub.com/pornstar/\(slug)"
        }
        if !raw.isEmpty, !raw.contains("videos_overview") {
            if raw.hasPrefix("http://") {
                return "https://" + String(raw.dropFirst(7))
            }
            if raw.hasPrefix("https://") {
                return raw
            }
            if raw.hasPrefix("/") {
                return "https://www.pornhub.com" + raw
            }
        }
        let slug = fallbackName
            .lowercased()
            .folding(options: .diacriticInsensitive, locale: .current)
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return slug.isEmpty ? "https://www.pornhub.com/pornstars" : "https://www.pornhub.com/pornstar/\(slug)"
    }

    static func extractProfileSlug(from text: String) -> String? {
        if let comps = URLComponents(string: text),
           let q = comps.queryItems?.first(where: { $0.name.lowercased() == "pornstar" })?.value,
           !q.isEmpty {
            return q
        }
        if let m = capture("/(?:pornstar|model|channels?|users?)/([A-Za-z0-9_.-]+)", in: text) {
            let lower = m.lowercased()
            if lower != "videos_overview" && lower != "search" && lower != "discover" {
                return m
            }
        }
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        if !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.contains("?"), !trimmed.contains(":") {
            return trimmed
        }
        return nil
    }

    // MARK: - Autocomplete

    func searchSuggestions(query: String) async throws -> SearchSuggestions {
        let t = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return SearchSuggestions() }
        guard let token = await autocompleteToken(),
              let req = request(path: "/api/v1/video/search_autocomplete",
                                query: ["q": t, "alt": "0", "pornstars": "true", "token": token, "orientation": "straight"]) else {
            return await localSuggestions(for: t)
        }
        do {
            let data = try await data(with: req)
            var s = try JSONDecoder().decode(SearchSuggestions.self, from: data)
            s.pornstars = s.pornstars.filter { isFemaleProfileName($0.name) && !isBanned($0.slug) }
            s.models = s.models.filter { isFemaleProfileName($0.name) && !isBanned($0.slug) }
            s.channels = s.channels.filter { !isBanned($0.name) && !isBanned($0.slug) }
            s.queries = s.queries.filter { !isBanned($0) }
            return s
        } catch {
            return await localSuggestions(for: t)
        }
    }

    private func autocompleteToken() async -> String? {
        if let token = AccountSession.shared.autocompleteToken, !token.isEmpty { return token }
        guard let req = request(path: "/") else { return nil }
        guard let data = try? await data(with: req),
              let html = String(data: data, encoding: .utf8),
              let range = html.range(of: "data-autocomplete=\"token=") else { return nil }
        let rest = html[range.upperBound...]
        let end = rest.firstIndex(of: "&") ?? rest.firstIndex(of: "\"")
        guard let end = end else { return nil }
        let token = String(rest[..<end])
        guard !token.isEmpty else { return nil }
        AccountSession.shared.autocompleteToken = token
        return token
    }

    private func localSuggestions(for q: String) async -> SearchSuggestions {
        var s = SearchSuggestions()
        if let stars = try? await loadStars() {
            s.pornstars = Array(stars.filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(10).map {
                SearchSuggestionProfile(slug: $0.path, name: $0.name, rank: nil, id: nil)
            })
        }
        if let cats = try? await categories() {
            s.categorySuggestion = cats.filter { $0.name.localizedCaseInsensitiveContains(q) }.map { $0.name }
        }
        return s
    }

    func categories() async throws -> [(id: Int, name: String)] {
        if let c = categoriesCache { return c }
        guard let req = request(path: "/webmasters/categories", customBase: fallbackBase) else {
            throw ModernAPIError.invalidURL
        }
        let data = try await data(with: req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["categories"] as? [[String: Any]] else { throw ModernAPIError.noData }
        let res = items.compactMap { it -> (Int, String)? in
            guard let n = it["category"] as? String else { return nil }
            if isBanned(n) { return nil }
            return (it["id"] as? Int ?? 0, n)
        }
        categoriesCache = res
        return res
    }

    // MARK: - V35: Home Sections (Crisp 480x270 16:9 Native Thumbnails + Webmasters Fallback)

    func trendingSections() async throws -> [TrendingSection] {
        var secs: [TrendingSection] = []

        async let featuredHTML = fetchBrowseVideosHTML(path: "/")
        async let freshHTML = fetchBrowseVideosHTML(path: "/video", query: ["o": "cm"])
        async let mostHTML = fetchBrowseVideosHTML(path: "/video", query: ["o": "mv"])
        async let amateurHTML = fetchBrowseVideosHTML(path: "/video", query: ["c": "3"])
        async let topHTML = fetchBrowseVideosHTML(path: "/video", query: ["o": "tr"])

        let (featH, freshH, mostH, amatH, topH) = await (featuredHTML, freshHTML, mostHTML, amateurHTML, topHTML)

        if let v = featH, !v.isEmpty {
            secs.append(TrendingSection(title: "À la une", videos: Array(v.prefix(22)), kind: .hot))
        } else if let v = try? await searchVideosWebmasters(term: "", filters: SearchFilters(minimumRating: 0), page: 1), !v.isEmpty {
            secs.append(TrendingSection(title: "À la une", videos: Array(v.prefix(20)), kind: .hot))
        }

        if let v = freshH, !v.isEmpty {
            secs.append(TrendingSection(title: "Nouveautés du jour", videos: Array(v.prefix(22)), kind: .recentlyFeatured))
        } else if let v = try? await searchVideosWebmasters(term: "", filters: SearchFilters(sort: .newest, minimumRating: 0), page: 1), !v.isEmpty {
            secs.append(TrendingSection(title: "Nouveautés du jour", videos: Array(v.prefix(20)), kind: .recentlyFeatured))
        }

        if let v = mostH, !v.isEmpty {
            secs.append(TrendingSection(title: "Les plus vus", videos: Array(v.prefix(22)), kind: .mostViewed))
        } else if let v = try? await searchVideosWebmasters(term: "", filters: SearchFilters(sort: .views, minimumRating: 0), page: 1), !v.isEmpty {
            secs.append(TrendingSection(title: "Les plus vus", videos: Array(v.prefix(20)), kind: .mostViewed))
        }

        if let v = amatH, !v.isEmpty {
            secs.append(TrendingSection(title: "Top amateurs", videos: Array(v.prefix(22)), kind: .topAmateurs))
        } else if let v = try? await searchVideosWebmasters(term: "", filters: SearchFilters(category: "amateur", minimumRating: 0), page: 1), !v.isEmpty {
            secs.append(TrendingSection(title: "Top amateurs", videos: Array(v.prefix(20)), kind: .topAmateurs))
        }

        if let v = topH, !v.isEmpty {
            secs.append(TrendingSection(title: "Les mieux notées", videos: Array(v.prefix(22)), kind: .topChannels))
        } else if let v = try? await searchVideosWebmasters(term: "", filters: SearchFilters(sort: .rating, minimumRating: 80), page: 1), !v.isEmpty {
            secs.append(TrendingSection(title: "Les mieux notées", videos: Array(v.prefix(20)), kind: .topChannels))
        }

        return secs
    }

    // MARK: - Account (Session-Resilient with Auto-Relogin)

    func ensureUsername() async -> String {
        AccountSession.shared.ensureFreshCookies()
        return await resolvedUsername(allowRelogin: true)
    }

    private func resolvedUsername(allowRelogin: Bool) async -> String {
        let stored = AccountSession.shared.accountUsername
        if !stored.isEmpty, !stored.contains("@") {
            return stored
        }
        guard var req = request(path: "/") else { return stored }
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let payload = try? await data(with: req),
           let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) {
            if let extracted = AccountSession.shared.extractAuthenticatedUsername(from: html), !extracted.isEmpty {
                AccountSession.shared.accountUsername = extracted
                AccountSession.shared.captureCurrentHTTPCookies()
                return extracted
            }
            if allowRelogin, AccountSession.shared.isLoggedIn, htmlExplicitlyLoggedOut(html) {
                if await AccountSession.shared.silentReloginIfPossible() {
                    return await resolvedUsername(allowRelogin: false)
                }
            }
        } else if allowRelogin, AccountSession.shared.isLoggedIn {
            if await AccountSession.shared.silentReloginIfPossible() {
                return await resolvedUsername(allowRelogin: false)
            }
        }
        return AccountSession.shared.accountUsername
    }

    private func accountHTML(path: String, allowRelogin: Bool = true) async throws -> String {
        AccountSession.shared.ensureFreshCookies()

        var resolvedPath = path
        if path.contains("{username}") {
            let name = await resolvedUsername(allowRelogin: allowRelogin)
            guard !name.isEmpty, !name.contains("@") else {
                if AccountSession.shared.isLoggedIn {
                    throw ModernAPIError.sessionExpired
                }
                throw ModernAPIError.noData
            }
            resolvedPath = path.replacingOccurrences(of: "{username}", with: name)
        }

        let normalized = resolvedPath.hasPrefix("/") ? resolvedPath : "/" + resolvedPath
        guard var req = request(path: normalized) else { throw ModernAPIError.invalidURL }
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue(base + "/", forHTTPHeaderField: "Referer")

        do {
            let payload = try await data(with: req)
            let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) ?? ""
            AccountSession.shared.captureCurrentHTTPCookies()

            if allowRelogin, AccountSession.shared.isLoggedIn, htmlExplicitlyLoggedOut(html) {
                if await AccountSession.shared.silentReloginIfPossible() {
                    return try await accountHTML(path: path, allowRelogin: false)
                }
            }
            return html
        } catch let ModernAPIError.httpStatus(code) where (code == 404 || code == 401 || code == 403) && AccountSession.shared.isLoggedIn {
            let isPaginatedBeyondFirstPage = normalized.contains("page=") && !normalized.hasSuffix("page=1")
            if code == 404 && isPaginatedBeyondFirstPage {
                return ""
            }
            if allowRelogin, await AccountSession.shared.silentReloginIfPossible() {
                return try await accountHTML(path: path, allowRelogin: false)
            }
            if code == 404 && normalized.contains("/videos/recent") {
                if await isActuallyLoggedOutOnHomePage() {
                    throw ModernAPIError.sessionExpired
                }
                return ""
            }
            if (code == 401 || code == 403) && normalized.contains("/videos/recent") {
                if await isActuallyLoggedOutOnHomePage() {
                    throw ModernAPIError.sessionExpired
                }
            }
            throw ModernAPIError.httpStatus(code)
        }
    }

    private func isActuallyLoggedOutOnHomePage() async -> Bool {
        guard var req = request(path: "/") else { return false }
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let payload = try? await data(with: req),
              let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) else {
            return false
        }
        if let extracted = AccountSession.shared.extractAuthenticatedUsername(from: html), !extracted.isEmpty {
            return false
        }
        if htmlIndicatesLoggedIn(html) {
            return false
        }
        return htmlExplicitlyLoggedOut(html)
    }

    func accountVideos(section: AccountSection, username: String, page: Int) async throws -> [Video] {
        let effectiveUser = (username.isEmpty || username.contains("@")) ? "{username}" : username
        let basePath = section.path(username: effectiveUser, page: page)
        let paths: [String]
        switch section {
        case .favorites:
            paths = (page == 1)
                ? ["users/\(effectiveUser)/videos/favorites", basePath]
                : [basePath]
        case .history:
            paths = (page == 1)
                ? ["users/\(effectiveUser)/videos/recent", "users/\(effectiveUser)/videos/recent?page=\(page)"]
                : ["users/\(effectiveUser)/videos/recent?page=\(page)"]
        default:
            paths = [basePath]
        }

        var lastError: Error?
        var gotValidHTML = false
        for path in paths {
            do {
                let html = try await accountHTML(path: path)
                gotValidHTML = true
                let found = HtmlParserService.shared.parseVideos(html).filter { isStraight($0) }
                if !found.isEmpty { return found }
                let alternate = HtmlParserService.shared.parseSearchVideosHTML(html).filter { isStraight($0) }
                if !alternate.isEmpty { return alternate }
            } catch {
                lastError = error
            }
        }
        if !gotValidHTML, let lastError = lastError { throw lastError }
        return []
    }

    func accountPlaylists(username: String, page: Int) async throws -> [AccountPlaylist] {
        let pageSuffix = page > 1 ? "?page=\(page)" : ""
        let paths = [
            "users/{username}/playlists\(pageSuffix)",
            "users/{username}/playlists/private\(pageSuffix)",
            "users/{username}/playlists/public\(pageSuffix)"
        ]
        var merged: [AccountPlaylist] = []
        var seen = Set<String>()
        var lastError: Error?
        var gotAnyPage = false
        var sawLoggedOutHTML = false

        for path in paths {
            do {
                let html = try await accountHTML(path: path)
                gotAnyPage = true
                if htmlExplicitlyLoggedOut(html) { sawLoggedOutHTML = true }
                let found = HtmlParserService.shared.parsePlaylists(html)
                for p in found where seen.insert(p.id).inserted {
                    merged.append(p)
                }
            } catch {
                lastError = error
            }
        }
        if !merged.isEmpty { return merged }
        if sawLoggedOutHTML, AccountSession.shared.isLoggedIn {
            throw ModernAPIError.sessionExpired
        }
        if !gotAnyPage, let lastError = lastError { throw lastError }
        return []
    }

    // MARK: - V35: Subscriptions (Parallel 3-Tab Fetch + Logged-In Resilient Parsing + Sync Cache)

    func accountSubscriptions(username: String, page: Int) async throws -> [ProfileResult] {
        let resolvedUser = (username.isEmpty || username.contains("@")) ? await ensureUsername() : username
        guard !resolvedUser.isEmpty, !resolvedUser.contains("@") else {
            let localOnly = AccountSession.shared.mergeServerSubscriptions([], username: nil, includeLocalAdditions: page == 1)
            if !localOnly.isEmpty { return localOnly }
            if AccountSession.shared.isLoggedIn { throw ModernAPIError.sessionExpired }
            return []
        }

        let pageSuffix = (page > 1) ? "?page=\(page)" : ""
        let orderedSubPaths: [(Int, String)] = [
            (0, "users/\(resolvedUser)/subscriptions\(pageSuffix)"),
            (1, "users/\(resolvedUser)/pornstar_subscriptions\(pageSuffix)"),
            (2, "users/\(resolvedUser)/channel_subscriptions\(pageSuffix)")
        ]

        struct SubTabOutcome {
            let order: Int
            let items: [ProfileResult]
            let succeeded: Bool
            let loggedOut: Bool
            let error: Error?
        }

        let outcomes: [SubTabOutcome] = await withTaskGroup(of: SubTabOutcome.self) { group in
            for (order, subPath) in orderedSubPaths {
                group.addTask {
                    do {
                        let html = try await self.accountHTML(path: subPath)
                        let loggedOut = self.htmlExplicitlyLoggedOut(html)
                        let parsed = HtmlParserService.shared
                            .parseSubscriptions(html, excludingUsername: resolvedUser)
                            .filter { !self.isBanned($0.name) && !self.isBanned($0.path) }
                        return SubTabOutcome(order: order, items: parsed, succeeded: true, loggedOut: loggedOut, error: nil)
                    } catch {
                        return SubTabOutcome(order: order, items: [], succeeded: false, loggedOut: false, error: error)
                    }
                }
            }
            var collected: [SubTabOutcome] = []
            for await r in group { collected.append(r) }
            return collected.sorted { $0.order < $1.order }
        }

        var merged: [ProfileResult] = []
        var indexByID: [String: Int] = [:]
        var gotAnyPage = false
        var allLoggedOut = true
        var lastError: Error?

        for outcome in outcomes {
            if outcome.succeeded {
                gotAnyPage = true
                if !outcome.loggedOut { allLoggedOut = false }
                for item in outcome.items {
                    if let existingIdx = indexByID[item.id] {
                        let cur = merged[existingIdx]
                        if (cur.avatarURL ?? "").isEmpty, let av = item.avatarURL, !av.isEmpty {
                            merged[existingIdx] = ProfileResult(
                                id: cur.id,
                                name: cur.name,
                                kind: cur.kind,
                                avatarURL: av,
                                videoCountText: cur.videoCountText ?? item.videoCountText,
                                viewsText: cur.viewsText ?? item.viewsText,
                                path: cur.path
                            )
                        }
                    } else {
                        indexByID[item.id] = merged.count
                        merged.append(item)
                    }
                }
            } else if let err = outcome.error {
                lastError = err
            }
        }

        // Secondary fallback on page 1: check `/subscriptions` video feed if profile sub-tabs yielded 0 items
        if page == 1, merged.isEmpty {
            if let feedHTML = try? await accountHTML(path: "subscriptions") {
                gotAnyPage = true
                if !htmlExplicitlyLoggedOut(feedHTML) { allLoggedOut = false }
                let feedCreators = HtmlParserService.shared
                    .parseSubscriptionFeedCreators(feedHTML, excludingUsername: resolvedUser)
                    .filter { !isBanned($0.name) && !isBanned($0.path) }
                for creator in feedCreators where indexByID[creator.id] == nil {
                    indexByID[creator.id] = merged.count
                    merged.append(creator)
                }
            }
        }

        // Merge with per-account local sync store so newly subscribed profiles appear with zero CDN lag
        let synchronized = AccountSession.shared.mergeServerSubscriptions(
            merged,
            username: resolvedUser,
            includeLocalAdditions: page == 1
        )
        if !synchronized.isEmpty {
            return synchronized
        }

        if gotAnyPage, allLoggedOut, AccountSession.shared.isLoggedIn {
            throw ModernAPIError.sessionExpired
        }
        if !gotAnyPage, let lastError = lastError {
            throw lastError
        }
        return []
    }

    // MARK: - Playlist videos

    func playlistVideos(url playlistURL: String) async throws -> [Video] {
        try await fetchPlaylistVideos(url: playlistURL, allowRelogin: true)
    }

    private func fetchPlaylistVideos(url playlistURL: String, allowRelogin: Bool) async throws -> [Video] {
        AccountSession.shared.ensureFreshCookies()

        var cleaned = playlistURL
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "%22", with: "\"")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let innerHref = firstCapture(pattern: "href=\"([^\"]+)\"", in: cleaned) {
            cleaned = innerHref
        }
        cleaned = cleaned.replacingOccurrences(of: "\"", with: "")

        let fallbackVKey = firstCapture(pattern: "#vkey=([^&#\\s]+)", in: cleaned)
            ?? firstCapture(pattern: "viewkey=([^&#\\s]+)", in: cleaned)
        if let hashIndex = cleaned.firstIndex(of: "#") {
            cleaned = String(cleaned[..<hashIndex])
        }

        let key = firstCapture(pattern: "/playlist/([A-Za-z0-9_-]+)", in: cleaned)
            ?? firstCapture(pattern: "[?&]pkey=([A-Za-z0-9_-]+)", in: cleaned)

        var candidateURLs: [String] = []
        if let key = key, !key.isEmpty {
            candidateURLs.append("\(base)/playlist/\(key)")
            if base != "https://fr.pornhub.com" {
                candidateURLs.append("https://fr.pornhub.com/playlist/\(key)")
            }
            if base != "https://www.pornhub.com" {
                candidateURLs.append("https://www.pornhub.com/playlist/\(key)")
            }
            if let vkey = fallbackVKey, !vkey.isEmpty {
                candidateURLs.append("\(base)/view_video.php?viewkey=\(vkey)&pkey=\(key)")
            }
        } else if !cleaned.isEmpty {
            let abs = cleaned.hasPrefix("http") ? cleaned : (base + (cleaned.hasPrefix("/") ? cleaned : "/" + cleaned))
            candidateURLs.append(abs)
        }

        guard !candidateURLs.isEmpty else { throw ModernAPIError.invalidURL }

        var lastError: Error?
        var receivedValidPlaylistPage = false

        for candidate in candidateURLs {
            guard var req = request(absoluteURL: candidate) else { continue }
            req.cachePolicy = .reloadIgnoringLocalCacheData
            let isWatchFallback = candidate.contains("view_video.php")
            req.setValue(base + "/", forHTTPHeaderField: "Referer")
            do {
                let payload = try await data(with: req)
                let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) ?? ""
                AccountSession.shared.captureCurrentHTTPCookies()
                if !isWatchFallback {
                    receivedValidPlaylistPage = true
                }
                let parsedPlaylist = HtmlParserService.shared.parsePlaylistVideos(html).filter { isStraight($0) }
                if !parsedPlaylist.isEmpty { return parsedPlaylist }

                if !isWatchFallback {
                    let parsedStandard = HtmlParserService.shared.parseVideos(html).filter { isStraight($0) }
                    if !parsedStandard.isEmpty { return parsedStandard }
                    let parsedSearch = HtmlParserService.shared.parseSearchVideosHTML(html).filter { isStraight($0) }
                    if !parsedSearch.isEmpty { return parsedSearch }
                }
            } catch {
                lastError = error
            }
        }

        if receivedValidPlaylistPage {
            return []
        }
        if allowRelogin, AccountSession.shared.isLoggedIn {
            if await AccountSession.shared.silentReloginIfPossible() {
                return try await fetchPlaylistVideos(url: playlistURL, allowRelogin: false)
            }
        }
        if let lastError = lastError {
            throw lastError
        }
        return []
    }

    // MARK: - Watch Page Info (`VIDEO_SHOW` + Uploader + Verified Stars + `posterURL` 640x360 HD)

    struct VideoWatchState {
        let isFavourite: Bool
        let isLoggedInOnServer: Bool
        let posterURL: String?
        let uploader: ProfileResult?
        let isUploaderSubscribed: Bool?
        let stars: [ProfileResult]
    }

    private struct VideoPageInfo {
        let html: String
        let videoID: Int
        let token: String
        let vkey: String
        let favoritePath: String
        let isFavourite: Bool
        let isLoggedInOnServer: Bool
        let liuId: String?
        let posterURL: String?
        let uploader: ProfileResult?
        let isUploaderSubscribed: Bool?
        let stars: [ProfileResult]
        let finalURL: URL
        let origin: String
    }

    private func parseWatchPageUploaderAndStars(from html: String, origin: String, isAuthenticated: Bool) -> (uploader: ProfileResult?, isSubscribed: Bool?, stars: [ProfileResult]) {
        var uploader: ProfileResult?
        var uploaderSubState: Bool?

        if let boxMatch = Self.capture("<div[^>]*class=\"[^\"]*\\buserBoxWrapper\\b[^\"]*\"[^>]*>([\\s\\S]{0,3000}?)</div>\\s*</div>\\s*</div>", in: html)
            ?? Self.capture("<div[^>]*class=\"[^\"]*\\buserInfoContainer\\b[^\"]*\"[^>]*>([\\s\\S]{0,1800}?)</div>\\s*</div>", in: html) {
            let searchArea = Self.capture("<div[^>]*class=\"[^\"]*\\buserBoxWrapper\\b[^\"]*\"[^>]*>[\\s\\S]{0,3200}", in: html) ?? boxMatch
            let rawHref = Self.capture("<span[^>]*class=\"[^\"]*usernameWrapper[^\"]*\"[^>]*>[\\s\\S]{0,400}?<a[^>]*href=\"(/(?:model|pornstar|channels?|users?)/[^\"?#]+)\"", in: searchArea)
                ?? Self.capture("<a[^>]*href=\"(/(?:model|pornstar|channels?|users?)/[^\"?#]+)\"", in: searchArea)
            let rawNameHTML = Self.capture("<span[^>]*class=\"[^\"]*usernameWrapper[^\"]*\"[^>]*>[\\s\\S]{0,400}?<a[^>]*>([\\s\\S]*?)</a>", in: searchArea)
            let rawAvatar = Self.capture("<img[^>]*class=\"[^\"]*userAvatar[^\"]*\"[^>]*data-src=\"(https?://[^\"]+)\"", in: searchArea)
                ?? Self.capture("<img[^>]*class=\"[^\"]*userAvatar[^\"]*\"[^>]*src=\"(https?://[^\"]+)\"", in: searchArea)
                ?? Self.capture("<img[^>]*data-src=\"(https?://[^\"]+)\"[^>]*class=\"[^\"]*userAvatar[^\"]*\"", in: searchArea)
                ?? Self.capture("<img[^>]*src=\"(https?://[^\"]+)\"[^>]*class=\"[^\"]*userAvatar[^\"]*\"", in: searchArea)
            let subsCount = Self.capture("<span[^>]*class=\"[^\"]*subscribersCount[^\"]*\"[^>]*>([^<]+)</span>", in: searchArea)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let vidsCount = Self.capture("<span[^>]*class=\"[^\"]*videosCount[^\"]*\"[^>]*>([^<]+)</span>", in: searchArea)?
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if let href = rawHref, !href.isEmpty {
                let cleanName = (rawNameHTML ?? "")
                    .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
                    .replacingOccurrences(of: "&amp;", with: "&")
                    .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let fallbackSlug = href.split(separator: "/").last.map(String.init) ?? "Créateur"
                let finalName = cleanName.isEmpty ? fallbackSlug : cleanName
                let lowerHref = href.lowercased()
                let kind: ProfileKind = lowerHref.contains("/channel") ? .channels : (lowerHref.contains("/pornstar/") ? .pornstars : .models)
                let fullPath = href.hasPrefix("http") ? href : (origin + href)
                let rawProfile = ProfileResult(
                    id: fullPath,
                    name: finalName,
                    kind: kind,
                    avatarURL: rawAvatar?.replacingOccurrences(of: "&amp;", with: "&"),
                    videoCountText: vidsCount,
                    viewsText: subsCount,
                    path: fullPath
                )
                uploader = AccountSession.normalizedSubscription(rawProfile)
            }
        }

        if let ctrl = Self.extractPrimarySubscribeControl(from: html), isAuthenticated && !ctrl.requiresLogin {
            uploaderSubState = ctrl.isSubscribed
        }
        if let up = uploader, let cached = AccountSession.shared.knownSubscriptionState(for: up) {
            if uploaderSubState == nil {
                uploaderSubState = cached
            }
        }

        var stars: [ProfileResult] = []
        var seenSlugs = Set<String>()
        if let uploader = uploader {
            let upSlug = AccountSession.profileSlug(for: uploader)
            if !upSlug.isEmpty { seenSlugs.insert(upSlug) }
        }
        func appendStar(href rawHref: String, innerHTML: String, avatar: String?) {
            let href = rawHref.replacingOccurrences(of: "&amp;", with: "&")
            let name = innerHTML
                .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&#039;", with: "'")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackName = href.split(separator: "/").last.map { String($0).replacingOccurrences(of: "-", with: " ").capitalized } ?? ""
            let finalName = name.isEmpty ? fallbackName : name
            guard !finalName.isEmpty, finalName.count <= 60 else { return }
            let lower = href.lowercased()
            let kind: ProfileKind = lower.contains("/channel")
                ? .channels
                : (lower.contains("/pornstar/") ? .pornstars : .models)
            let fullPath = href.hasPrefix("http") ? href : (origin + href)
            let p = AccountSession.normalizedSubscription(ProfileResult(
                id: fullPath, name: finalName, kind: kind,
                avatarURL: avatar?.replacingOccurrences(of: "&amp;", with: "&"),
                videoCountText: nil, viewsText: nil, path: fullPath
            ))
            let sl = AccountSession.profileSlug(for: p)
            if !sl.isEmpty, seenSlugs.insert(sl).inserted {
                stars.append(p)
            }
        }

        // V40 : bloc « Pornstars » actuel du lecteur (`pornstarsWrapper`) → TOUS les comptes, avec avatars.
        let wrapperBlocks: [String] = {
            guard let rx = try? NSRegularExpression(
                pattern: "<div[^>]*class=\"[^\"]*\\bpornstarsWrapper\\b[^\"]*\"[^>]*>([\\s\\S]{0,12000}?)</div>\\s*</div>",
                options: [.caseInsensitive]
            ) else { return [] }
            let ns = html as NSString
            return rx.matches(in: html, range: NSRange(location: 0, length: ns.length)).compactMap { m in
                m.range(at: 1).location != NSNotFound ? ns.substring(with: m.range(at: 1)) : nil
            }
        }()
        if let linkRx = try? NSRegularExpression(
            pattern: "<a[^>]*href=\"(/(?:pornstar|model|channels?)/[^\"?#]+)\"[^>]*>([\\s\\S]*?)</a>",
            options: [.caseInsensitive]
        ) {
            for block in wrapperBlocks {
                let ns = block as NSString
                for m in linkRx.matches(in: block, range: NSRange(location: 0, length: ns.length)) {
                    let href = ns.substring(with: m.range(at: 1))
                    let inner = ns.substring(with: m.range(at: 2))
                    let avatar = Self.capture("<img[^>]*(?:data-src|src)=\"(https?://[^\"]+)\"", in: inner)
                    appendStar(href: href, innerHTML: inner, avatar: avatar)
                }
            }
        }

        // Liens « data-label="pornstar" » n'importe où sur la page (variante de mise en page).
        if let rx = try? NSRegularExpression(
            pattern: "<a[^>]*data-label=\"pornstar\"[^>]*href=\"(/(?:pornstar|model)/[^\"?#]+)\"[^>]*>([\\s\\S]*?)</a>",
            options: [.caseInsensitive]
        ) {
            let ns = html as NSString
            for m in rx.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
                let inner = ns.substring(with: m.range(at: 2))
                let avatar = Self.capture("<img[^>]*(?:data-src|src)=\"(https?://[^\"]+)\"", in: inner)
                appendStar(href: ns.substring(with: m.range(at: 1)), innerHTML: inner, avatar: avatar)
            }
        }

        // Anciennes classes (rétro-compatibilité).
        if let regex = try? NSRegularExpression(
            pattern: "<a[^>]*href=\"(/(?:pornstar|model)/[A-Za-z0-9_.-]+)\"[^>]*class=\"[^\"]*(?:pstar-list-btn|pornstar_link)[^\"]*\"[^>]*>([\\s\\S]*?)</a>|<a[^>]*class=\"[^\"]*(?:pstar-list-btn|pornstar_link)[^\"]*\"[^>]*href=\"(/(?:pornstar|model)/[A-Za-z0-9_.-]+)\"[^>]*>([\\s\\S]*?)</a>",
            options: [.caseInsensitive]
        ) {
            let ns = html as NSString
            for m in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
                let href = (m.range(at: 1).location != NSNotFound) ? ns.substring(with: m.range(at: 1)) : ns.substring(with: m.range(at: 3))
                let inner = (m.range(at: 2).location != NSNotFound) ? ns.substring(with: m.range(at: 2)) : ns.substring(with: m.range(at: 4))
                appendStar(href: href, innerHTML: inner, avatar: nil)
            }
        }

        return (uploader, uploaderSubState, stars)
    }

    private func fetchWatchPageInfo(for viewKey: String,
                                    sendAuthCookies: Bool = false,
                                    allowRelogin: Bool = true) async -> VideoPageInfo? {
        if sendAuthCookies {
            AccountSession.shared.ensureFreshCookies()
        }
        guard var req = request(path: "/view_video.php", query: ["viewkey": viewKey]) else { return nil }
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue(base + "/", forHTTPHeaderField: "Referer")

        let fetched: (Data, HTTPURLResponse?)?
        if sendAuthCookies {
            fetched = try? await dataWithResponse(with: req)
        } else {
            fetched = try? await anonymousDataWithResponse(with: req)
        }
        guard let (payload, http) = fetched,
              let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) else {
            return nil
        }

        let finalURL = http?.url ?? URL(string: "\(base)/view_video.php?viewkey=\(viewKey)")!
        let originHost = finalURL.host ?? AccountSession.shared.activeHost
        let origin = "https://\(originHost)"

        var videoID: Int?
        var token: String?
        var vkey = viewKey
        var favoritePath = "/video/favourite"
        var isFavourite = false
        var liu = false

        let rawPoster = firstCapture(pattern: "property=\"og:image\"\\s+content=\"(https?://[^\"]+)\"", in: html)
            ?? firstCapture(pattern: "\"image_url\"\\s*:\\s*\"(https?:\\\\/\\\\/[^\"]+)\"", in: html)?.replacingOccurrences(of: "\\/", with: "/")
        let posterURL = rawPoster?.replacingOccurrences(of: "&amp;", with: "&")

        if let vsText = Self.firstJSONAfter("var VIDEO_SHOW =", in: html),
           let vsData = vsText.data(using: .utf8),
           let vs = (try? JSONSerialization.jsonObject(with: vsData)) as? [String: Any] {
            if let id = vs["videoId"] as? Int { videoID = id }
            else if let ids = vs["videoId"] as? String { videoID = Int(ids) }
            token = vs["token"] as? String
            if let vk = vs["vkey"] as? String, !vk.isEmpty { vkey = vk }
            if let fp = vs["favoriteUrl"] as? String, !fp.isEmpty { favoritePath = fp }
            if let favInt = vs["isFavourite"] as? Int { isFavourite = favInt != 0 }
            else if let favBool = vs["isFavourite"] as? Bool { isFavourite = favBool }
            else if let favStr = vs["isFavourite"] as? String { isFavourite = (favStr != "0" && favStr.lowercased() != "false") }
            if let liuBool = vs["liu"] as? Bool { liu = liuBool }
            else if let liuInt = vs["liu"] as? Int { liu = liuInt != 0 }
        } else {
            if let idText = firstCapture(pattern: "\"videoId\"\\s*:\\s*(\\d+)", in: html) {
                videoID = Int(idText)
            }
            token = firstCapture(pattern: "\"token\"\\s*:\\s*\"([^\"]+)\"", in: html)
                ?? csrfToken(from: html)
            if let favText = firstCapture(pattern: "\"isFavourite\"\\s*:\\s*(\\d+)", in: html) {
                isFavourite = favText != "0"
            }
            liu = htmlIndicatesLoggedIn(html)
        }

        let liuId = firstCapture(pattern: "var\\s+liuIdOrNull\\s*=\\s*\"([^\"]+)\"", in: html)
        if liuId != nil { liu = true }

        if sendAuthCookies, allowRelogin, AccountSession.shared.isLoggedIn, !liu {
            if await AccountSession.shared.silentReloginIfPossible() {
                return await fetchWatchPageInfo(for: viewKey, sendAuthCookies: true, allowRelogin: false)
            }
        }

        if sendAuthCookies {
            AccountSession.shared.captureCurrentHTTPCookies()
        }
        let parsedCreator = parseWatchPageUploaderAndStars(from: html, origin: origin, isAuthenticated: sendAuthCookies && liu)
        let resolvedID = videoID ?? 0
        let resolvedToken = token ?? csrfToken(from: html) ?? ""

        let knownSub: Bool? = {
            if sendAuthCookies, let s = parsedCreator.isSubscribed { return s }
            if let up = parsedCreator.uploader {
                return AccountSession.shared.knownSubscriptionState(for: up)
            }
            return nil
        }()

        return VideoPageInfo(
            html: html,
            videoID: resolvedID,
            token: resolvedToken,
            vkey: vkey,
            favoritePath: favoritePath,
            isFavourite: isFavourite,
            isLoggedInOnServer: sendAuthCookies && liu,
            liuId: liuId,
            posterURL: posterURL,
            uploader: parsedCreator.uploader,
            isUploaderSubscribed: knownSub,
            stars: parsedCreator.stars,
            finalURL: finalURL,
            origin: origin
        )
    }

    /// Fetches authenticated CSRF `token` + `liuId` from `/` (NOT `/view_video.php`),
    /// so favoriting or adding a video to a playlist from its fiche never records Watch History!
    private func fetchNonWatchAuthContext(allowRelogin: Bool = true) async -> (token: String, liuId: String?, origin: String, isLoggedIn: Bool)? {
        AccountSession.shared.ensureFreshCookies()
        guard var req = request(path: "/recommended") else { return nil }
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (payload, http) = try? await dataWithResponse(with: req),
              let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) else {
            return nil
        }
        let liuId = firstCapture(pattern: "var\\s+liuIdOrNull\\s*=\\s*\"([^\"]+)\"", in: html)
        let loggedIn = liuId != nil || htmlIndicatesLoggedIn(html)
        if allowRelogin, AccountSession.shared.isLoggedIn, !loggedIn {
            if await AccountSession.shared.silentReloginIfPossible() {
                return await fetchNonWatchAuthContext(allowRelogin: false)
            }
        }
        AccountSession.shared.captureCurrentHTTPCookies()
        guard let tok = csrfToken(from: html)
            ?? firstCapture(pattern: "\"token\"\\s*:\\s*\"(MTc[^\"]+)\"", in: html)
            ?? Self.capture("[?&]token=(MTc[A-Za-z0-9_.-]+)", in: html),
              !tok.isEmpty else {
            return nil
        }
        let host = http?.url?.host ?? AccountSession.shared.activeHost
        return (tok, liuId, "https://\(host)", loggedIn)
    }

    /// V39: Fetches fiche metadata (`posterURL`, `uploader`, `stars`) WITHOUT sending account cookies
    /// to `/view_video.php`, ensuring a video is ONLY added to `Historique` when actually played!
    func videoWatchState(viewKey: String) async -> VideoWatchState? {
        guard let info = await fetchWatchPageInfo(for: viewKey, sendAuthCookies: false, allowRelogin: false) else { return nil }
        return VideoWatchState(
            isFavourite: false,
            isLoggedInOnServer: false,
            posterURL: info.posterURL,
            uploader: info.uploader,
            isUploaderSubscribed: info.isUploaderSubscribed,
            stars: info.stars
        )
    }

    private func postJSON(url: URL,
                          body: [String: Any],
                          origin: String,
                          referer: String,
                          liuId: String?) async throws -> [String: Any] {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.setValue(origin, forHTTPHeaderField: "Origin")
        req.setValue(referer, forHTTPHeaderField: "Referer")
        if let liuId = liuId, !liuId.isEmpty {
            req.setValue(liuId, forHTTPHeaderField: "__m")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let payload = try await data(with: req)
        AccountSession.shared.captureCurrentHTTPCookies()
        return (try? JSONSerialization.jsonObject(with: payload) as? [String: Any]) ?? [:]
    }

    // MARK: - Favorites

    func toggleFavorite(viewKey: String, currentlyFavorited: Bool? = nil) async -> (ok: Bool, added: Bool, message: String) {
        guard let anonInfo = await fetchWatchPageInfo(for: viewKey, sendAuthCookies: false, allowRelogin: false),
              anonInfo.videoID > 0 else {
            return (false, false, "Page vidéo indisponible.")
        }
        guard let authCtx = await fetchNonWatchAuthContext(allowRelogin: true), authCtx.isLoggedIn else {
            return (false, false, "Session expirée — reconnectez-vous dans l'onglet Compte.")
        }

        let priorFav = currentlyFavorited ?? false
        let targetAdd = !priorFav
        let toggle = targetAdd ? "1" : "0"
        guard let favURL = URL(string: anonInfo.favoritePath, relativeTo: URL(string: authCtx.origin))?.absoluteURL else {
            return (false, false, "URL de favori invalide.")
        }

        do {
            let json = try await postJSON(
                url: favURL,
                body: [
                    "toggle": toggle,
                    "id": anonInfo.videoID,
                    "token": authCtx.token,
                    "vkey": anonInfo.vkey
                ],
                origin: authCtx.origin,
                referer: "\(authCtx.origin)/recommended",
                liuId: authCtx.liuId
            )
            if let sBool = json["success"] as? Bool, !sBool {
                return (false, false, (json["message"] as? String) ?? "Le serveur a refusé le favori.")
            }
            if let sStr = json["success"] as? String, sStr.lowercased() == "false" {
                return (false, false, (json["message"] as? String) ?? "Le serveur a refusé le favori.")
            }
            let added: Bool
            if let action = (json["action"] as? String)?.lowercased() {
                added = (action == "remove") ? true : (action == "add" ? false : targetAdd)
            } else {
                added = targetAdd
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .didUpdateAccountFavorites, object: nil)
            }
            return (true, added, added ? "Ajouté aux favoris" : "Retiré des favoris")
        } catch {
            return (false, false, Self.shortError(error))
        }
    }

    // MARK: - Add to Playlist (Watch Later + Custom + Create New Playlist)

    func addVideoToPlaylist(playlistID: String, viewKey: String) async -> (ok: Bool, message: String) {
        guard let anonInfo = await fetchWatchPageInfo(for: viewKey, sendAuthCookies: false, allowRelogin: false),
              anonInfo.videoID > 0 else {
            return (false, "Page vidéo indisponible.")
        }
        guard let authCtx = await fetchNonWatchAuthContext(allowRelogin: true), authCtx.isLoggedIn else {
            return (false, "Session expirée — reconnectez-vous dans l'onglet Compte.")
        }
        let info = VideoPageInfo(
            html: anonInfo.html,
            videoID: anonInfo.videoID,
            token: authCtx.token,
            vkey: anonInfo.vkey,
            favoritePath: anonInfo.favoritePath,
            isFavourite: anonInfo.isFavourite,
            isLoggedInOnServer: true,
            liuId: authCtx.liuId,
            posterURL: anonInfo.posterURL,
            uploader: anonInfo.uploader,
            isUploaderSubscribed: anonInfo.isUploaderSubscribed,
            stars: anonInfo.stars,
            finalURL: URL(string: "\(authCtx.origin)/recommended") ?? anonInfo.finalURL,
            origin: authCtx.origin
        )

        let isWatchLater = playlistID.lowercased() == "watchlater"
        let endpoints: [String]
        let body: [String: Any]

        if isWatchLater {
            endpoints = ["/api/v2/playlist/video_add_watchlater", "/api/v1/playlist/video_add_watchlater"]
            body = ["vid": info.videoID, "token": info.token]
        } else {
            guard let pid = Int(playlistID) else {
                return (false, "Identifiant de playlist invalide.")
            }
            endpoints = ["/api/v2/playlist/video", "/api/v1/playlist/video"]
            body = ["pid": pid, "vid": info.videoID, "token": info.token]
        }

        var lastMessage = "Ajout refusé par le serveur."
        for path in endpoints {
            guard let targetURL = URL(string: info.origin + path) else { continue }
            do {
                let json = try await postJSON(
                    url: targetURL,
                    body: body,
                    origin: info.origin,
                    referer: info.finalURL.absoluteString,
                    liuId: info.liuId
                )
                if let sBool = json["success"] as? Bool, sBool {
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .didUpdateAccountPlaylists, object: nil)
                    }
                    return (true, isWatchLater ? "Ajouté à « À regarder plus tard »" : "Vidéo ajoutée à la playlist")
                }
                if let sStr = json["success"] as? String, !sStr.isEmpty, sStr.uppercased() != "ERROR", sStr.lowercased() != "false" {
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .didUpdateAccountPlaylists, object: nil)
                    }
                    return (true, isWatchLater ? "Ajouté à « À regarder plus tard »" : "Vidéo ajoutée à la playlist")
                }
                if json["video_count"] != nil {
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .didUpdateAccountPlaylists, object: nil)
                    }
                    return (true, isWatchLater ? "Ajouté à « À regarder plus tard »" : "Vidéo ajoutée à la playlist")
                }
                if let msg = json["message"] as? String, !msg.isEmpty {
                    lastMessage = msg
                } else if let toaster = json["toaster"] as? [String: Any], let tmsg = toaster["message"] as? String, !tmsg.isEmpty {
                    lastMessage = tmsg
                }
            } catch {
                lastMessage = Self.shortError(error)
            }
        }
        return (false, lastMessage)
    }

    func createPlaylistAndAddVideo(title: String, isPrivate: Bool, viewKey: String) async -> (ok: Bool, message: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (false, "Veuillez donner un titre à la playlist.") }
        guard let info = await fetchWatchPageInfo(for: viewKey, allowRelogin: true), info.videoID > 0, !info.token.isEmpty else {
            return (false, "Page vidéo ou jeton indisponible.")
        }
        guard info.isLoggedInOnServer else {
            return (false, "Session expirée — reconnectez-vous dans l'onglet Compte.")
        }

        let status = isPrivate ? "private" : "public"
        let formPairs: [(String, String)] = [
            ("title", trimmed),
            ("tags", trimmed.lowercased()),
            ("description", ""),
            ("status", status),
            ("token", info.token)
        ]
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        let encodedBody = formPairs.map { k, v in
            "\(k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&")

        for path in ["/api/v2/playlist/create", "/api/v1/playlist/create"] {
            guard let url = URL(string: info.origin + path) else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.timeoutInterval = 30
            req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            req.setValue(info.origin, forHTTPHeaderField: "Origin")
            req.setValue(info.finalURL.absoluteString, forHTTPHeaderField: "Referer")
            req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            if let liuId = info.liuId, !liuId.isEmpty {
                req.setValue(liuId, forHTTPHeaderField: "__m")
            }
            req.httpBody = encodedBody.data(using: .utf8)

            if let payload = try? await data(with: req),
               let json = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] {
                AccountSession.shared.captureCurrentHTTPCookies()
                var createdID: String?
                if let idInt = json["id"] as? Int { createdID = String(idInt) }
                else if let idStr = json["id"] as? String, !idStr.isEmpty { createdID = idStr }
                else if let dataObj = json["data"] as? [String: Any] {
                    if let idInt = dataObj["id"] as? Int { createdID = String(idInt) }
                    else if let idStr = dataObj["id"] as? String { createdID = idStr }
                }
                if let pid = createdID {
                    return await addVideoToPlaylist(playlistID: pid, viewKey: viewKey)
                }
            }
        }
        return (false, "Impossible de créer la playlist.")
    }

    // MARK: - V36: Native Subscribe / Unsubscribe Engine (100% Parity with `phub.js` `subscribeAjax`)

    struct ProfileSubscribeState {
        let isSubscribed: Bool
        let isAuthenticatedRead: Bool
        let canSubscribe: Bool
        let avatarURL: String?
        let subscribersText: String?
    }

    private struct PrimarySubscribeControl {
        let subscriberID: String
        let userID: String?
        let dataSubscribeURL: String?
        let dataUnsubscribeURL: String?
        let isSubscribed: Bool
        let requiresLogin: Bool
        let isPrivateMember: Bool
        let isUnclaimedLegacyPornstar: Bool
    }

    private struct LoadedProfileSubscribePage {
        let html: String
        let finalURL: URL
        let origin: String
        let actionObj: [String: Any]
        let pageToken: String?
        let control: PrimarySubscribeControl
        let isChannel: Bool
        let isPornstarPath: Bool
        let isLoggedInOnServer: Bool
        let liuId: String?
        let avatarURL: String?
        let subscribersText: String?
    }

    private static func extractAttr(_ name: String, in tag: String) -> String? {
        guard let v = capture("\\b\(NSRegularExpression.escapedPattern(for: name))=\"([^\"]*)\"", in: tag)
            ?? capture("\\b\(NSRegularExpression.escapedPattern(for: name))='([^']*)'", in: tag) else {
            return nil
        }
        return v
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "\\/", with: "/")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractPrimarySubscribeControl(from rawHTML: String) -> PrimarySubscribeControl? {
        let cleaned = rawHTML.replacingOccurrences(
            of: "<div[^>]*class=\"[^\"]*\\bperformerCardSubscribeButton\\b[^\"]*\"[^>]*>[\\s\\S]{0,1400}?</div>\\s*(?:</div>)?",
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )

        guard let wrapperRegex = try? NSRegularExpression(
            pattern: "<div\\b([^>]*class=\"[^\"]*\\bsubscribeButton\\b[^\"]*\"[^>]*)>([\\s\\S]{0,2200}?)</button>",
            options: [.caseInsensitive]
        ) else {
            return nil
        }

        let ns = cleaned as NSString
        let matches = wrapperRegex.matches(in: cleaned, range: NSRange(location: 0, length: ns.length))

        var chosenWrapperAttrs: String?
        var chosenInnerHTML: String?

        for pass in 0..<2 {
            for m in matches {
                let wAttrs = ns.substring(with: m.range(at: 1))
                let inner = ns.substring(with: m.range(at: 2)) + "</button>"
                let wLower = wAttrs.lowercased()
                if wLower.contains("performercardsubscribebutton") { continue }
                let isPreferred = inner.lowercased().contains("data-label=\"subscribe_button\"")
                    || wLower.contains("js-cpp-subscribe-btn")
                    || wLower.contains("ctalistitem")
                    || wLower.contains("videosubscribebutton")
                    || wLower.contains("actionbtn")
                if pass == 0 && !isPreferred { continue }
                if inner.contains("<button") {
                    chosenWrapperAttrs = wAttrs
                    chosenInnerHTML = inner
                    break
                }
            }
            if chosenInnerHTML != nil { break }
        }

        guard let wrapperAttrs = chosenWrapperAttrs,
              let innerHTML = chosenInnerHTML,
              let buttonTag = capture("(<button\\b[^>]*>)", in: innerHTML) else {
            return nil
        }

        let buttonIDFromWrapper = capture("data-button-id=\"subscribe_(\\d+)\"", in: wrapperAttrs)
        let dataID = extractAttr("data-id", in: buttonTag) ?? buttonIDFromWrapper ?? ""
        let userID = extractAttr("data-user-id", in: buttonTag)
        let subURL = extractAttr("data-subscribe-url", in: buttonTag)
        let unsubURL = extractAttr("data-unsubscribe-url", in: buttonTag)
        let loginAttr = extractAttr("data-login", in: buttonTag)
        let subscribedAttr = extractAttr("data-subscribed", in: buttonTag)?.lowercased()
        let iconMode = extractAttr("data-updated-icon-mode", in: buttonTag)?.lowercased()

        guard !dataID.isEmpty || (subURL?.isEmpty == false) || (unsubURL?.isEmpty == false) else {
            return nil
        }

        let wLower = wrapperAttrs.lowercased()
        let requiresLogin = (loginAttr == "1") || wLower.contains("loggedout")
        let isPrivate = wLower.contains("privatemember")

        let classTokens = Set((extractAttr("class", in: wrapperAttrs) ?? "")
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init))
        let unsubSpanVisible = innerHTML.range(of: "class=\"[^\"]*unsubscribeContent(?![^\"]*hidden)[^\"]*\"", options: [.regularExpression, .caseInsensitive]) != nil

        let isSubscribed: Bool = {
            if subscribedAttr == "1" || subscribedAttr == "true" { return true }
            if classTokens.contains("unsubscribe") || classTokens.contains("subscribed") { return true }
            if unsubSpanVisible && !requiresLogin { return true }
            return false
        }()

        let isLegacyPornstar = (iconMode == "legacy") && ((userID ?? "").isEmpty)

        return PrimarySubscribeControl(
            subscriberID: dataID,
            userID: (userID?.isEmpty == false) ? userID : nil,
            dataSubscribeURL: (subURL?.isEmpty == false) ? subURL : nil,
            dataUnsubscribeURL: (unsubURL?.isEmpty == false) ? unsubURL : nil,
            isSubscribed: isSubscribed,
            requiresLogin: requiresLogin,
            isPrivateMember: isPrivate,
            isUnclaimedLegacyPornstar: isLegacyPornstar
        )
    }

    private func extractAnyPageToken(from html: String, actionObj: [String: Any]) -> String? {
        for key in ["subscribeToUserUrl", "subscribeToChannelUrl", "unSubscribeFromUserUrl", "unSubscribeFromChannelUrl"] {
            if let u = actionObj[key] as? String,
               let tok = Self.capture("[?&]token=([^&#\"']+)", in: u), !tok.isEmpty {
                return tok
            }
        }
        if let mp = Self.firstJSONAfter("var MODEL_PROFILE =", in: html),
           let data = mp.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let tok = obj["token"] as? String, !tok.isEmpty {
            return tok
        }
        if let cm = Self.firstJSONAfter("var connectionModalData =", in: html),
           let tok = Self.capture("\"token\"\\s*:\\s*\"([^\"]+)\"", in: cm), !tok.isEmpty {
            return tok
        }
        if let xsrf = Self.capture("id=\"xsrfToken\"[^>]*value=\"([^\"]+)\"", in: html)
            ?? Self.capture("value=\"([^\"]+)\"[^>]*id=\"xsrfToken\"", in: html), !xsrf.isEmpty {
            return xsrf
        }
        return csrfToken(from: html)
            ?? Self.capture("[?&]token=(MTc[A-Za-z0-9_.-]+)", in: html)
    }

    private func normalizedProfileURLCandidates(for profile: ProfileResult, kind: ProfileKind) -> [String] {
        var candidates: [String] = []
        func appendCanonical(_ raw: String) {
            let stripped = Self.stripProfileSubpathSuffix(raw)
            guard !stripped.isEmpty else { return }
            let lower = stripped.lowercased()
            if lower.hasSuffix("/pornstars") || lower.hasSuffix("/models") || lower.hasSuffix("/channels") { return }
            if !candidates.contains(stripped) {
                candidates.append(stripped)
            }
        }

        let rawPath = profile.path.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawPath.isEmpty {
            if rawPath.hasPrefix("http://") || rawPath.hasPrefix("https://") {
                appendCanonical(rawPath)
            } else if rawPath.hasPrefix("/") {
                appendCanonical(base + rawPath)
            } else {
                appendCanonical(Self.sanitizeStarURL(rawPath, fallbackName: profile.name))
            }
        }

        let fallbackSanitized = Self.sanitizeStarURL("", fallbackName: profile.name)
        if let slug = Self.extractProfileSlug(from: rawPath)
            ?? Self.extractProfileSlug(from: profile.id)
            ?? Self.extractProfileSlug(from: fallbackSanitized) {
            let orderedPrefixes: [String]
            if rawPath.lowercased().contains("/users/") {
                orderedPrefixes = ["/users/", "/model/", "/pornstar/", "/channels/"]
            } else {
                switch kind {
                case .channels:
                    orderedPrefixes = ["/channels/", "/model/", "/pornstar/", "/users/"]
                case .pornstars:
                    orderedPrefixes = ["/pornstar/", "/model/", "/users/", "/channels/"]
                case .models:
                    orderedPrefixes = ["/model/", "/pornstar/", "/users/", "/channels/"]
                }
            }
            for prefix in orderedPrefixes {
                appendCanonical(base + prefix + slug)
            }
        }

        return candidates
    }

    private func parseLoadedSubscribePage(html: String, finalURL: URL) -> LoadedProfileSubscribePage? {
        guard let control = Self.extractPrimarySubscribeControl(from: html) else {
            return nil
        }

        var actionObj: [String: Any] = [:]
        if let jsonText = Self.firstJSONAfter("var subscribeActionObj =", in: html),
           let jsonData = jsonText.data(using: .utf8),
           let parsed = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any] {
            actionObj = parsed
        }

        let lowerPath = finalURL.path.lowercased()
        let isChannel = lowerPath.contains("/channel")
        let isPornstarPath = lowerPath.contains("/pornstar/")
        let originHost = finalURL.host ?? AccountSession.shared.activeHost
        let liuId = firstCapture(pattern: "var\\s+liuIdOrNull\\s*=\\s*\"([^\"]+)\"", in: html)
        let loggedIn = htmlIndicatesLoggedIn(html) || liuId != nil || !control.requiresLogin
        let token = extractAnyPageToken(from: html, actionObj: actionObj)
        let headerInfo = HtmlParserService.shared.extractProfileHeaderInfo(from: html)

        return LoadedProfileSubscribePage(
            html: html,
            finalURL: finalURL,
            origin: "https://\(originHost)",
            actionObj: actionObj,
            pageToken: token,
            control: control,
            isChannel: isChannel,
            isPornstarPath: isPornstarPath,
            isLoggedInOnServer: loggedIn,
            liuId: liuId,
            avatarURL: headerInfo.avatarURL,
            subscribersText: headerInfo.subscribersText
        )
    }

    private func loadProfileSubscribePage(for profile: ProfileResult,
                                          kind: ProfileKind,
                                          requireAuth: Bool,
                                          allowRelogin: Bool = true,
                                          watchViewKey: String? = nil) async -> LoadedProfileSubscribePage? {
        AccountSession.shared.ensureFreshCookies()
        let candidates = normalizedProfileURLCandidates(for: profile, kind: kind)

        for candidate in candidates {
            guard var req = request(absoluteURL: candidate) else { continue }
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.setValue(base + "/", forHTTPHeaderField: "Referer")

            guard let (payload, http) = try? await dataWithResponse(with: req),
                  let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) else {
                continue
            }

            let finalURL = http?.url ?? URL(string: candidate)!
            let lowerFinalPath = finalURL.path.lowercased()
            if lowerFinalPath == "/pornstars" || lowerFinalPath == "/channels" || lowerFinalPath == "/models" || lowerFinalPath == "/" {
                continue
            }

            guard let parsed = parseLoadedSubscribePage(html: html, finalURL: finalURL) else {
                continue
            }

            if requireAuth, allowRelogin, AccountSession.shared.isLoggedIn, (!parsed.isLoggedInOnServer || parsed.control.requiresLogin) {
                if await AccountSession.shared.silentReloginIfPossible() {
                    return await loadProfileSubscribePage(
                        for: profile,
                        kind: kind,
                        requireAuth: requireAuth,
                        allowRelogin: false,
                        watchViewKey: watchViewKey
                    )
                }
            }

            AccountSession.shared.captureCurrentHTTPCookies()
            return parsed
        }

        if let vkey = watchViewKey, !vkey.isEmpty,
           let info = await fetchWatchPageInfo(for: vkey, allowRelogin: allowRelogin),
           let watchParsed = parseLoadedSubscribePage(html: info.html, finalURL: info.finalURL) {
            return watchParsed
        }

        return nil
    }

    func profilePageStatus(for profile: ProfileResult, kind: ProfileKind) async -> ProfileSubscribeState? {
        let shouldAuth = AccountSession.shared.isLoggedIn
        guard let loaded = await loadProfileSubscribePage(for: profile, kind: kind, requireAuth: shouldAuth, allowRelogin: shouldAuth) else {
            return nil
        }
        let authenticatedRead = loaded.isLoggedInOnServer && !loaded.control.requiresLogin
        return ProfileSubscribeState(
            isSubscribed: loaded.control.isSubscribed,
            isAuthenticatedRead: authenticatedRead,
            canSubscribe: !loaded.control.isPrivateMember,
            avatarURL: loaded.avatarURL,
            subscribersText: loaded.subscribersText
        )
    }

    func toggleSubscription(profile: ProfileResult,
                            kind: ProfileKind,
                            currentlySubscribed: Bool? = nil,
                            watchViewKey: String? = nil) async -> (ok: Bool, isSubscribed: Bool, message: String) {
        guard let page = await loadProfileSubscribePage(
            for: profile,
            kind: kind,
            requireAuth: true,
            allowRelogin: true,
            watchViewKey: watchViewKey
        ) else {
            return (false, currentlySubscribed ?? false, "Bouton ou jeton d'abonnement introuvable pour ce profil.")
        }

        if page.control.isPrivateMember {
            return (false, currentlySubscribed ?? page.control.isSubscribed, "Ce membre est privé et n'accepte pas d'abonnements.")
        }

        guard page.isLoggedInOnServer && !page.control.requiresLogin else {
            return (false, currentlySubscribed ?? page.control.isSubscribed, "Session expirée — reconnectez-vous dans l'onglet Compte.")
        }

        let priorSubscribed: Bool = {
            if let explicit = currentlySubscribed { return explicit }
            if let cached = AccountSession.shared.knownSubscriptionState(for: profile) { return cached }
            return page.control.isSubscribed
        }()
        let wantSubscribe = !priorSubscribed

        var candidateRequests: [(String, URL)] = []
        func appendCandidate(_ method: String, _ rawPath: String?) {
            guard let raw = rawPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
                  let resolved = URL(string: raw, relativeTo: page.finalURL)?.absoluteURL else { return }
            if !candidateRequests.contains(where: { $0.0 == method && $0.1 == resolved }) {
                candidateRequests.append((method, resolved))
            }
        }

        let directButtonURL = wantSubscribe ? page.control.dataSubscribeURL : page.control.dataUnsubscribeURL
        appendCandidate("POST", directButtonURL)
        appendCandidate("GET", directButtonURL)

        let subID = page.control.subscriberID
        if !subID.isEmpty {
            if page.isChannel {
                let raw = wantSubscribe
                    ? (page.actionObj["subscribeToChannelUrl"] as? String)
                    : (page.actionObj["unSubscribeFromChannelUrl"] as? String)
                if let r = raw, !r.isEmpty {
                    let withID = r + (r.contains("?") ? "&id=\(subID)" : "?id=\(subID)")
                    appendCandidate("POST", withID)
                    appendCandidate("GET", withID)
                }
                if let tok = page.pageToken, !tok.isEmpty {
                    let action = wantSubscribe ? "subscribe_add_json" : "subscribe_remove_json"
                    appendCandidate("POST", "/channel/\(action)?token=\(tok)&id=\(subID)")
                    appendCandidate("GET", "/channel/\(action)?token=\(tok)&id=\(subID)")
                }
            } else {
                if page.isPornstarPath && page.control.isUnclaimedLegacyPornstar, let tok = page.pageToken, !tok.isEmpty {
                    let action = wantSubscribe ? "subscribe_add_json" : "subscribe_remove_json"
                    appendCandidate("POST", "/pornstar/\(action)?token=\(tok)&id=\(subID)")
                    appendCandidate("POST", "/pornstar/\(wantSubscribe ? "subscribe" : "unsubscribe")?token=\(tok)&id=\(subID)")
                }
                let raw = wantSubscribe
                    ? (page.actionObj["subscribeToUserUrl"] as? String)
                    : (page.actionObj["unSubscribeFromUserUrl"] as? String)
                if let r = raw, !r.isEmpty {
                    let withID = r + (r.contains("?") ? "&id=\(subID)" : "?id=\(subID)")
                    appendCandidate("POST", withID)
                    appendCandidate("GET", withID)
                }
                if let tok = page.pageToken, !tok.isEmpty {
                    let action = wantSubscribe ? "subscribe_add_json" : "subscribe_remove_json"
                    appendCandidate("POST", "/user/\(action)?token=\(tok)&id=\(subID)")
                    appendCandidate("GET", "/user/\(action)?token=\(tok)&id=\(subID)")
                }
            }
        }

        guard !candidateRequests.isEmpty else {
            return (false, priorSubscribed, "Lien d'abonnement indisponible pour ce profil.")
        }

        var lastServerMessage = "Le serveur a refusé l'opération."
        for (method, targetURL) in candidateRequests {
            var req = URLRequest(url: targetURL)
            req.httpMethod = method
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.timeoutInterval = 25
            req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
            req.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
            req.setValue(page.origin, forHTTPHeaderField: "Origin")
            req.setValue(page.finalURL.absoluteString, forHTTPHeaderField: "Referer")
            req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            if method == "POST" {
                req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            }
            if let liuId = page.liuId, !liuId.isEmpty {
                req.setValue(liuId, forHTTPHeaderField: "__m")
            }

            do {
                let reply = try await data(with: req)
                AccountSession.shared.captureCurrentHTTPCookies()
                let json = (try? JSONSerialization.jsonObject(with: reply) as? [String: Any]) ?? [:]
                let successStr = (json["success"] as? String)?.uppercased()
                let successBool = json["success"] as? Bool
                let serverMsg = (json["message"] as? String) ?? ""
                let msgLower = serverMsg.lowercased()

                let isAlreadyInDesiredState = (wantSubscribe && (msgLower.contains("already") || msgLower.contains("déjà")))
                    || (!wantSubscribe && (msgLower.contains("not subscribed") || msgLower.contains("plus abonné")))

                if successStr == "PASS" || successBool == true || isAlreadyInDesiredState {
                    let resolvedKind: ProfileKind = page.isChannel
                        ? .channels
                        : (page.isPornstarPath ? .pornstars : kind)
                    let finalProfilePath: String = {
                        if page.finalURL.path.lowercased().contains("/view_video") {
                            return profile.path
                        }
                        return page.finalURL.absoluteString
                    }()
                    let enrichedProfile = ProfileResult(
                        id: profile.id,
                        name: profile.name,
                        kind: resolvedKind,
                        avatarURL: (profile.avatarURL?.isEmpty == false) ? profile.avatarURL : page.avatarURL,
                        videoCountText: profile.videoCountText,
                        viewsText: profile.viewsText ?? page.subscribersText.map { "\($0) abonnés" },
                        path: finalProfilePath
                    )
                    AccountSession.shared.recordSubscriptionChange(enrichedProfile, isSubscribed: wantSubscribe)

                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .didUpdateAccountSubscriptions, object: nil)
                    }
                    return (true, wantSubscribe, wantSubscribe ? "Abonné à \(profile.name)" : "Désabonné de \(profile.name)")
                } else if !serverMsg.isEmpty {
                    lastServerMessage = serverMsg
                }
            } catch {
                lastServerMessage = Self.shortError(error)
            }
        }

        return (false, priorSubscribed, lastServerMessage)
    }

    // MARK: - String / JSON Parsing Helpers

    private func firstCapture(pattern: String, in text: String) -> String? {
        Self.capture(pattern, in: text)
    }

    private func csrfToken(from html: String) -> String? {
        Self.capture("name=\"token\"\\s+value=\"([^\"]+)\"", in: html)
            ?? Self.capture("var token\\s*=\\s*\"([^\"]+)\"", in: html)
    }

    private static func firstJSONAfter(_ marker: String, in text: String) -> String? {
        guard let range = text.range(of: marker) else { return nil }
        var depth = 0
        var started = false
        var inString = false
        var escaped = false
        var out = ""
        for ch in text[range.upperBound...] {
            if inString {
                out.append(ch)
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
                continue
            }
            if ch == "\"" { inString = true; out.append(ch); continue }
            if ch == "{" { depth += 1; started = true; out.append(ch); continue }
            if ch == "}" {
                depth -= 1
                out.append(ch)
                if started && depth == 0 { break }
                continue
            }
            if started { out.append(ch) }
        }
        return started ? out : nil
    }

    private static func capture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1,
              match.range(at: 1).location != NSNotFound else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    // MARK: - V39: Infinite Vertical Recommendations Feed Engine

    enum RecommendationFeedMode: String, CaseIterable {
        case forYou
        case trending
        case mostViewed
        case topRated
        case recent

        var title: String {
            switch self {
            case .forYou: return "Pour toi"
            case .trending: return "Tendances"
            case .mostViewed: return "Populaires"
            case .topRated: return "Mieux notées"
            case .recent: return "Récentes"
            }
        }

        var iconName: String {
            switch self {
            case .forYou: return "sparkles"
            case .trending: return "flame.fill"
            case .mostViewed: return "eye.fill"
            case .topRated: return "hand.thumbsup.fill"
            case .recent: return "clock.fill"
            }
        }
    }

    func fetchRecommendationsPage(mode: RecommendationFeedMode, page: Int) async throws -> [Video] {
        AccountSession.shared.ensureFreshCookies()
        let safePage = max(1, page)

        let candidateEndpoints: [(path: String, query: [String: String])] = {
            switch mode {
            case .forYou:
                if safePage <= 30 {
                    var q: [String: String] = [:]
                    if safePage > 1 { q["page"] = "\(safePage)" }
                    return [
                        ("/recommended", q),
                        ("/video", ["o": "ht", "page": "\(safePage)"])
                    ]
                } else {
                    let rotatedPage = ((safePage - 31) % 40) + 1
                    let bucket = (safePage - 31) % 3
                    switch bucket {
                    case 0: return [("/video", ["o": "ht", "page": "\(rotatedPage)"])]
                    case 1: return [("/video", ["o": "mv", "t": "w", "page": "\(rotatedPage)"])]
                    default: return [("/video", ["o": "tr", "t": "m", "page": "\(rotatedPage)"])]
                    }
                }
            case .trending:
                return [("/video", safePage > 1 ? ["o": "ht", "page": "\(safePage)"] : ["o": "ht"])]
            case .mostViewed:
                return [("/video", safePage > 1 ? ["o": "mv", "t": "w", "page": "\(safePage)"] : ["o": "mv", "t": "w"])]
            case .topRated:
                return [("/video", safePage > 1 ? ["o": "tr", "t": "m", "page": "\(safePage)"] : ["o": "tr", "t": "m"])]
            case .recent:
                return [("/video", safePage > 1 ? ["o": "cm", "page": "\(safePage)"] : ["o": "cm"])]
            }
        }()

        var lastError: Error?
        for ep in candidateEndpoints {
            guard var req = request(path: ep.path, query: ep.query) else { continue }
            req.setValue(base + "/", forHTTPHeaderField: "Referer")
            do {
                let (payload, _) = try await dataWithResponse(with: req)
                let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) ?? ""
                var parsed = HtmlParserService.shared.parseVideos(html).filter { isStraight($0) }
                if parsed.isEmpty {
                    parsed = HtmlParserService.shared.parseSearchVideosHTML(html).filter { isStraight($0) }
                }
                if AppSettings.shared.onlyHDByDefault {
                    let hdFiltered = parsed.filter { ($0.duration ?? "").isEmpty == false }
                    if !hdFiltered.isEmpty { parsed = hdFiltered }
                }
                if !parsed.isEmpty {
                    return parsed
                }
            } catch {
                lastError = error
            }
        }
        if let err = lastError { throw err }
        return []
    }

    // MARK: - V39: Native Shorties Infinite Vertical Engine (`JSON_SHORTIES` + `/shorties/get`)

    struct ShortieItem: Hashable {
        let vkey: String
        let videoIdInt: Int?
        let title: String
        let likeText: String?
        let favoriteText: String?
        let commentCount: Int
        let posterURL: String?
        let creatorName: String
        let creatorAvatarURL: String?
        let creatorProfileURL: String?
        let isVerified: Bool
        let streamURLs: [URL]

        func hash(into hasher: inout Hasher) {
            hasher.combine(vkey)
        }

        static func == (lhs: ShortieItem, rhs: ShortieItem) -> Bool {
            lhs.vkey == rhs.vkey
        }

        var creatorProfile: ProfileResult {
            let rawPath = creatorProfileURL ?? ""
            let lower = rawPath.lowercased()
            let kind: ProfileKind = lower.contains("/channel")
                ? .channels
                : (lower.contains("/pornstar/") ? .pornstars : .models)
            let resolvedPath = rawPath.isEmpty
                ? ModernAPIService.sanitizeStarURL("", fallbackName: creatorName)
                : rawPath
            return AccountSession.normalizedSubscription(ProfileResult(
                id: resolvedPath,
                name: creatorName.isEmpty ? "Créateur" : creatorName,
                kind: kind,
                avatarURL: creatorAvatarURL,
                videoCountText: nil,
                viewsText: nil,
                path: resolvedPath
            ))
        }

        var asVideo: Video {
            Video(
                video_id: vkey,
                title: title,
                duration: "Shortie",
                views: nil,
                rating: nil,
                ratings: nil,
                publish_date: nil,
                thumb: posterURL,
                default_thumb: posterURL,
                thumbs: posterURL.map { [Thumb(size: nil, width: nil, height: nil, src: $0)] },
                tags: nil,
                pornstars: creatorName.isEmpty ? nil : [Pornstar(pornstar_name: creatorName)],
                categories: nil,
                url: "https://fr.pornhub.com/view_video.php?viewkey=\(vkey)",
                segment: nil
            )
        }
    }

    private var shortiesToken: String?
    private var shortiesSeed: String?
    private var shortiesNextOffset: Int = 10

    func fetchShortiesBatch(reset: Bool) async throws -> [ShortieItem] {
        // Use anonymous session for Shorties browsing so swiping Shorties never pollutes main Watch History!
        if reset || shortiesToken == nil {
            guard var req = request(path: "/shorties") else {
                throw ModernAPIError.invalidURL
            }
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.setValue(base + "/", forHTTPHeaderField: "Referer")
            let (payload, _) = try await anonymousDataWithResponse(with: req)
            let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) ?? ""

            shortiesToken = Self.capture("token\\s*=\\s*\"(MTc[^\"]+)\"", in: html)
                ?? Self.capture("\"token\"\\s*:\\s*\"(MTc[^\"]+)\"", in: html)
            shortiesSeed = Self.capture("ddSeed\\s*=\\s*([0-9]+)", in: html)
            if let offStr = Self.capture("ddOffset\\s*=\\s*([0-9]+)", in: html), let off = Int(offStr) {
                shortiesNextOffset = off
            } else {
                shortiesNextOffset = 10
            }

            if let arrText = Self.jsonArray(after: "JSON_SHORTIES = insertAfterNthPosition(", in: html)
                ?? Self.jsonArray(after: "JSON_SHORTIES =", in: html),
               let arrData = arrText.data(using: .utf8),
               let rawItems = (try? JSONSerialization.jsonObject(with: arrData)) as? [[String: Any]] {
                let parsed = parseShortieObjects(rawItems)
                if !parsed.isEmpty {
                    return parsed
                }
            }
        }

        // Fetch next infinite batch from `/shorties/get`
        for attempt in 0..<2 {
            guard let tok = shortiesToken, !tok.isEmpty else {
                if attempt == 0 {
                    shortiesToken = nil
                    return try await fetchShortiesBatch(reset: true)
                }
                return []
            }
            var query: [String: String] = [
                "token": tok,
                "offset": "\(shortiesNextOffset)",
                "orientation": "straight"
            ]
            if let seed = shortiesSeed, !seed.isEmpty {
                query["seed"] = seed
            }
            guard var req = request(path: "/shorties/get", query: query) else {
                throw ModernAPIError.invalidURL
            }
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(tok, forHTTPHeaderField: "X-Request-Token")
            req.setValue(base + "/shorties", forHTTPHeaderField: "Referer")

            do {
                let (payload, _) = try await anonymousDataWithResponse(with: req)
                if let dict = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] {
                    if let newSeed = dict["seed"] as? Int {
                        shortiesSeed = "\(newSeed)"
                    } else if let newSeedStr = dict["seed"] as? String, !newSeedStr.isEmpty {
                        shortiesSeed = newSeedStr
                    }
                    shortiesNextOffset += 5
                    if let rawVids = dict["videos"] as? [[String: Any]] {
                        let parsed = parseShortieObjects(rawVids)
                        if !parsed.isEmpty {
                            return parsed
                        }
                        if (dict["isEmpty"] as? Bool) == true || rawVids.isEmpty {
                            shortiesToken = nil
                            shortiesSeed = nil
                            shortiesNextOffset = 10
                        }
                    }
                }
            } catch {
                // Token may have expired: refresh `/shorties` once seamlessly
                shortiesToken = nil
                if attempt == 0 {
                    return try await fetchShortiesBatch(reset: true)
                }
                throw error
            }
        }
        return []
    }

    private func parseShortieObjects(_ rawItems: [[String: Any]]) -> [ShortieItem] {
        let targetHeight = AppSettings.shared.preferredVideoQuality.targetHeight
        var out: [ShortieItem] = []

        for obj in rawItems {
            let itemType = ((obj["type"] as? String) ?? "video").lowercased()
            if itemType != "video" && !itemType.isEmpty { continue }

            guard let vkey = (obj["vkey"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !vkey.isEmpty else { continue }

            let title = ((obj["videoTitle"] as? String) ?? "Shortie")
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&#039;", with: "'")
                .replacingOccurrences(of: "&quot;", with: "\"")
            let creatorName = ((obj["name"] as? String) ?? "Créateur")
                .replacingOccurrences(of: "&amp;", with: "&")
            let profileUrl = (obj["profileUrl"] as? String)?.replacingOccurrences(of: "\\/", with: "/")
            let metaDesc = obj["metaDescription"] as? String

            if isBanned(title) || isBanned(creatorName) || isBanned(profileUrl) || isBanned(metaDesc) {
                continue
            }

            let videoIdInt: Int? = {
                if let n = obj["videoId"] as? Int { return n }
                if let s = obj["videoId"] as? String { return Int(s) }
                return nil
            }()

            let likeText = obj["likeInfo"] as? String
            let favText = obj["favoriteInfo"] as? String
            let commentCount = (obj["commentCount"] as? Int) ?? 0
            let poster = ((obj["largePreviewUrl"] as? String) ?? (obj["imageUrl"] as? String))?
                .replacingOccurrences(of: "\\/", with: "/")
            let avatar = (obj["avatar"] as? String)?.replacingOccurrences(of: "\\/", with: "/")

            var verified = false
            if let badges = obj["badges"] as? [String: Any] {
                verified = (badges["verified"] as? Bool) ?? false
            }

            var scoredStreams: [(score: Int, url: URL)] = []
            if let defs = obj["mediaDefinitions"] as? [[String: Any]] {
                for def in defs {
                    guard let rawUrl = (def["videoUrl"] as? String)?.replacingOccurrences(of: "\\/", with: "/"),
                          !rawUrl.isEmpty,
                          let u = URL(string: rawUrl) else { continue }
                    let fmt = ((def["format"] as? String) ?? "").lowercased()
                    guard fmt == "hls" || rawUrl.contains(".m3u8") || rawUrl.contains(".mp4") else { continue }

                    let h: Int = {
                        if let qStr = def["quality"] as? String, let q = Int(qStr) { return q }
                        if let qInt = def["quality"] as? Int { return qInt }
                        if let wInt = def["width"] as? Int, let hInt = def["height"] as? Int { return min(wInt, hInt) }
                        return 720
                    }()

                    // Prefer vertical resolution closest to user's preferred quality (720p/1080p)
                    let diff = abs(h - targetHeight)
                    let score = 2000 - diff + (fmt == "hls" ? 50 : 0)
                    scoredStreams.append((score, u))
                }
            }

            scoredStreams.sort { $0.score > $1.score }
            var uniqueURLs: [URL] = []
            var seenU = Set<String>()
            for entry in scoredStreams where seenU.insert(entry.url.absoluteString).inserted {
                uniqueURLs.append(entry.url)
            }
            guard !uniqueURLs.isEmpty else { continue }

            out.append(ShortieItem(
                vkey: vkey,
                videoIdInt: videoIdInt,
                title: title,
                likeText: likeText,
                favoriteText: favText,
                commentCount: commentCount,
                posterURL: poster,
                creatorName: creatorName,
                creatorAvatarURL: avatar,
                creatorProfileURL: profileUrl,
                isVerified: verified,
                streamURLs: uniqueURLs
            ))
        }
        return out
    }
}
