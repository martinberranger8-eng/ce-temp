//
//  NativeMediaResourceLoader_V43.swift
//  calcul'ette
//
//  V43.1 : délais raccourcis (15 s sans réponse au lieu de 30 s).
//
//  V33: Reliable 100% native playback with two strategies:
//    1. Direct AVURLAsset with `AVURLAssetHTTPHeaderFieldsKey` + cookies + UA
//       (native CoreMedia C++ byte-range & HLS engine, zero proxy buffering).
//    2. Spec-compliant streaming `AVAssetResourceLoaderDelegate` fallback:
//       - Sets `contentInformationRequest.contentType` to a real UTI
//         (`AVFileType.mp4.rawValue` = "public.mpeg-4", NEVER MIME "video/mp4")
//       - Streams bytes incrementally via `URLSessionDataDelegate` (`didReceive data`)
//       - Honors full `requestedLength` and open-ended `requestsAllDataToEndOfResource`
//         ranges without the V31/V32 2 MB truncation + premature `finishLoading()` bug.
//

import AVFoundation
import Foundation
import UniformTypeIdentifiers

final class NativeMediaResourceLoader: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate {
    static let scheme = "calculettemedia"
    static let defaultUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1"

    private final class ActiveLoad {
        let loadingRequest: AVAssetResourceLoadingRequest
        let sourceURL: URL
        let task: URLSessionDataTask

        init(loadingRequest: AVAssetResourceLoadingRequest, sourceURL: URL, task: URLSessionDataTask) {
            self.loadingRequest = loadingRequest
            self.sourceURL = sourceURL
            self.task = task
        }
    }

    private let referer: String
    private let loaderQueue = DispatchQueue(label: "calcul-ette.media.loader.v33")
    private var session: URLSession?
    private var loadsByTaskID: [Int: ActiveLoad] = [:]
    private var taskByRequestID: [ObjectIdentifier: URLSessionDataTask] = [:]

    private let stateLock = NSLock()
    private var failureText: String?
    private var statusCode: Int?

    var lastFailure: String? {
        stateLock.lock(); defer { stateLock.unlock() }
        return failureText
    }

    var lastHTTPStatus: Int? {
        stateLock.lock(); defer { stateLock.unlock() }
        return statusCode
    }

    init(referer: String = "https://www.pornhub.com/") {
        self.referer = referer
        super.init()

        let delegateQueue = OperationQueue()
        delegateQueue.name = "calcul-ette.media.loader.session.v33"
        delegateQueue.maxConcurrentOperationCount = 1
        delegateQueue.underlyingQueue = loaderQueue

        let config = URLSessionConfiguration.default
        config.httpCookieStorage = .shared
        config.httpShouldSetCookies = true
        config.httpMaximumConnectionsPerHost = 6
        config.timeoutIntervalForRequest = 15
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        TorService.apply(to: config, route: .media)
        self.session = URLSession(configuration: config, delegate: self, delegateQueue: delegateQueue)
    }

    func invalidate() {
        loaderQueue.async { [weak self] in
            guard let self = self else { return }
            self.loadsByTaskID.removeAll()
            self.taskByRequestID.removeAll()
            self.session?.invalidateAndCancel()
            self.session = nil
        }
    }

    // MARK: - Factory helpers

    /// Strategy 1: Native CoreMedia HTTP client with Referer, Origin, User-Agent and shared cookies.
    static func directPlayerItem(for sourceURL: URL, referer: String = "https://www.pornhub.com/") -> AVPlayerItem {
        let origin: String = {
            if let comps = URLComponents(url: URL(string: referer) ?? sourceURL, resolvingAgainstBaseURL: false),
               let scheme = comps.scheme, let host = comps.host {
                return "\(scheme)://\(host)"
            }
            return "https://www.pornhub.com"
        }()

        let headers: [String: String] = [
            "Referer": referer,
            "Origin": origin,
            "User-Agent": defaultUserAgent
        ]

        var options: [String: Any] = [
            "AVURLAssetHTTPHeaderFieldsKey": headers
        ]
        if #available(iOS 16.0, *) {
            options[AVURLAssetHTTPUserAgentKey] = defaultUserAgent
        }
        if let cookies = HTTPCookieStorage.shared.cookies, !cookies.isEmpty {
            options[AVURLAssetHTTPCookiesKey] = cookies
        }

        let asset = AVURLAsset(url: sourceURL, options: options)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 10
        return item
    }

    /// Strategy 2: Streaming AVAssetResourceLoaderDelegate over custom scheme.
    static func playerItem(for sourceURL: URL, referer: String = "https://www.pornhub.com/") -> (AVPlayerItem, NativeMediaResourceLoader) {
        let loader = NativeMediaResourceLoader(referer: referer)
        var components = URLComponents(url: sourceURL, resolvingAgainstBaseURL: false)
        components?.scheme = scheme
        guard let wrappedURL = components?.url else {
            return (AVPlayerItem(url: sourceURL), loader)
        }
        let asset = AVURLAsset(url: wrappedURL)
        asset.resourceLoader.setDelegate(loader, queue: loader.loaderQueue)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 10
        return (item, loader)
    }

    // MARK: - AVAssetResourceLoaderDelegate

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard let session = session,
              let wrappedURL = loadingRequest.request.url,
              var components = URLComponents(url: wrappedURL, resolvingAgainstBaseURL: false),
              components.scheme == NativeMediaResourceLoader.scheme else { return false }
        components.scheme = "https"
        guard let sourceURL = components.url else { return false }

        var request = URLRequest(url: sourceURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue("https://www.pornhub.com", forHTTPHeaderField: "Origin")
        request.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")

        let isPlaylist = sourceURL.path.lowercased().hasSuffix(".m3u8")
        if !isPlaylist, let dataRequest = loadingRequest.dataRequest {
            let startOffset: Int64 = dataRequest.currentOffset > 0
                ? dataRequest.currentOffset
                : dataRequest.requestedOffset

            if loadingRequest.contentInformationRequest != nil && dataRequest.requestedLength <= 2 && !dataRequest.requestsAllDataToEndOfResource {
                let length = max(1, dataRequest.requestedLength)
                let endOffset = startOffset + Int64(length) - 1
                request.setValue("bytes=\(startOffset)-\(endOffset)", forHTTPHeaderField: "Range")
            } else if dataRequest.requestsAllDataToEndOfResource {
                request.setValue("bytes=\(startOffset)-", forHTTPHeaderField: "Range")
            } else if dataRequest.requestedLength > 0 {
                let endOffset = dataRequest.requestedOffset + Int64(dataRequest.requestedLength) - 1
                request.setValue("bytes=\(startOffset)-\(endOffset)", forHTTPHeaderField: "Range")
            }
        }

        let task = session.dataTask(with: request)
        let reqID = ObjectIdentifier(loadingRequest)
        loadsByTaskID[task.taskIdentifier] = ActiveLoad(loadingRequest: loadingRequest, sourceURL: sourceURL, task: task)
        taskByRequestID[reqID] = task
        task.resume()
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        let reqID = ObjectIdentifier(loadingRequest)
        if let task = taskByRequestID.removeValue(forKey: reqID) {
            loadsByTaskID.removeValue(forKey: task.taskIdentifier)
            task.cancel()
        }
    }

    // MARK: - URLSessionDataDelegate

    func urlSession(_ session: URLSession,
                    dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let active = loadsByTaskID[dataTask.taskIdentifier] else {
            completionHandler(.cancel)
            return
        }
        if active.loadingRequest.isCancelled {
            removeActiveLoad(for: dataTask)
            completionHandler(.cancel)
            return
        }

        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            let message = "HTTP \(status)"
            setFailure(message, status: status)
            removeActiveLoad(for: dataTask)
            active.loadingRequest.finishLoading(
                with: NSError(domain: "NativeMediaResourceLoader",
                              code: status,
                              userInfo: [NSLocalizedDescriptionKey: message])
            )
            completionHandler(.cancel)
            return
        }

        if let info = active.loadingRequest.contentInformationRequest {
            let isM3U8 = active.sourceURL.path.lowercased().hasSuffix(".m3u8")
            info.contentType = Self.resolvedUTI(mimeType: http.mimeType, isM3U8: isM3U8)
            info.isByteRangeAccessSupported = !isM3U8
            let total = Self.totalLength(from: http)
            if total > 0 {
                info.contentLength = total
            }
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let active = loadsByTaskID[dataTask.taskIdentifier],
              !active.loadingRequest.isCancelled else { return }
        active.loadingRequest.dataRequest?.respond(with: data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let active = loadsByTaskID.removeValue(forKey: task.taskIdentifier) else { return }
        let reqID = ObjectIdentifier(active.loadingRequest)
        taskByRequestID.removeValue(forKey: reqID)

        guard !active.loadingRequest.isCancelled else { return }
        if let error = error {
            let nsErr = error as NSError
            if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
                return
            }
            setFailure(error.localizedDescription, status: nil)
            active.loadingRequest.finishLoading(with: error)
        } else {
            active.loadingRequest.finishLoading()
        }
    }

    // MARK: - Helpers

    private func removeActiveLoad(for task: URLSessionTask) {
        if let active = loadsByTaskID.removeValue(forKey: task.taskIdentifier) {
            taskByRequestID.removeValue(forKey: ObjectIdentifier(active.loadingRequest))
        }
    }

    private func setFailure(_ text: String, status: Int?) {
        stateLock.lock()
        failureText = text
        statusCode = status
        stateLock.unlock()
    }

    /// AVAssetResourceLoadingContentInformationRequest.contentType requires a UTI
    /// ("public.mpeg-4"), never an HTTP MIME type ("video/mp4").
    private static func resolvedUTI(mimeType: String?, isM3U8: Bool) -> String {
        if isM3U8 {
            return UTType.m3uPlaylist.identifier
        }
        if let mime = mimeType?.lowercased() {
            if mime.contains("mp4") {
                return AVFileType.mp4.rawValue
            }
            if mime.contains("mpegurl") {
                return UTType.m3uPlaylist.identifier
            }
            if let ut = UTType(mimeType: mime), !ut.identifier.contains("/") {
                return ut.identifier
            }
        }
        return AVFileType.mp4.rawValue
    }

    private static func totalLength(from response: HTTPURLResponse) -> Int64 {
        for (key, value) in response.allHeaderFields {
            guard String(describing: key).lowercased() == "content-range",
                  let text = value as? String,
                  let totalPart = text.split(separator: "/").last else { continue }
            let cleaned = totalPart.trimmingCharacters(in: .whitespaces)
            if let parsed = Int64(cleaned), parsed > 0 {
                return parsed
            }
        }
        let expected = response.expectedContentLength
        return expected > 0 ? expected : 0
    }
}
