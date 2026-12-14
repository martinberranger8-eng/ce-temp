//
//  NativeImageLoader_V36.swift
//  calcul'ette
//
//  V36: High-sharpness native image loader + cache management:
//    - Respects `AppSettings.shared.trimThumbnailBlackBars` and `prefetchThumbnails`
//    - Reports disk cache usage and supports one-tap RAM + disk cache purge from Settings
//

import UIKit

final class NativeImageLoader {
    static let shared = NativeImageLoader()

    private let cache = NSCache<NSString, UIImage>()
    private let urlCache: URLCache
    private var session: URLSession
    private let decodeQueue = DispatchQueue(label: "com.anonymousdev-1.calcul-ette.imageloader", qos: .userInitiated, attributes: .concurrent)

    private init() {
        cache.countLimit = 600
        cache.totalCostLimit = 180 * 1024 * 1024 // 180 MB RAM cache

        let cacheInstance = URLCache(
            memoryCapacity: 48 * 1024 * 1024,
            diskCapacity: 250 * 1024 * 1024,
            diskPath: "com.anonymousdev-1.calcul-ette.thumbnails"
        )
        self.urlCache = cacheInstance

        session = URLSession(configuration: Self.makeConfiguration(urlCache: cacheInstance))

        NotificationCenter.default.addObserver(
            forName: .torStateChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.rebuildSession()
        }

        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.cache.removeAllObjects()
        }
    }

    private static func makeConfiguration(urlCache: URLCache) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 18
        configuration.timeoutIntervalForResource = 30
        configuration.httpMaximumConnectionsPerHost = 8
        configuration.urlCache = urlCache
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            "Accept": Self.imageAcceptHeader,
            "Referer": "https://www.pornhub.com/"
        ]
        TorService.apply(to: configuration, route: .image)
        return configuration
    }

    private func rebuildSession() {
        let old = session
        session = URLSession(configuration: Self.makeConfiguration(urlCache: urlCache))
        old.finishTasksAndInvalidate()
    }

    /// iOS 15 et moins ne décodent PAS l'AVIF (décodeur ImageIO disponible à partir d'iOS 16).
    /// Sur les vieux iPhone (ex. iPhone 7 sous iOS 15), ne JAMAIS l'annoncer au CDN, sinon le
    /// serveur répond en AVIF et UIImage(data:) échoue → miniatures qui ne se chargent pas.
    /// WebP est décodable depuis iOS 14 : on le garde.
    private static var imageAcceptHeader: String {
        if #available(iOS 16.0, *) {
            return "image/avif,image/webp,image/apng,image/*,*/*;q=0.8"
        }
        return "image/webp,image/jpeg,image/png,image/*;q=0.8,*/*;q=0.8"
    }

    /// Signature d'un conteneur AVIF (boîte `ftyp` avec la marque `avif`).
    private static func looksLikeAvif(_ data: Data) -> Bool {
        guard data.count > 12 else { return false }
        let ftyp = String(data: data.subdata(in: 4..<8), encoding: .ascii)
        guard ftyp == "ftyp" else { return false }
        return data.subdata(in: 8..<12).range(of: Data("avif".utf8)) != nil
    }

    /// Session unique de secours : Accept strict JPEG/PNG (aucune négociation moderne).
    private static let fallbackJPEGSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 18
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            "Accept": "image/jpeg,image/png,image/*;q=0.8,*/*;q=0.5",
            "Referer": "https://www.pornhub.com/"
        ]
        return URLSession(configuration: cfg)
    }()

    /// Décodage downsampled via ImageIO : taille maximale ~1600 px (largement au-dessus de
    /// l'affichage des vignettes, même iPad Pro). Évite de décoder des images de plusieurs
    /// mégapixels en mémoire → fluidité et RAM ÷ 4 sur les vieux appareils (iPhone 7 : 2 Go).
    private static func downsampledImage(from data: Data, maxPixel: CGFloat = 1600) -> UIImage? {
        let srcOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithData(data as CFData, srcOptions as CFDictionary) else { return nil }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOptions as CFDictionary) else { return nil }
        return UIImage(cgImage: cg, scale: 1, orientation: .up)
    }

    func cachedImage(for url: URL) -> UIImage? {
        cache.object(forKey: url.absoluteString as NSString)
    }

    var currentDiskCacheBytes: Int {
        urlCache.currentDiskUsage + urlCache.currentMemoryUsage
    }

    func clearAllCaches() {
        cache.removeAllObjects()
        urlCache.removeAllCachedResponses()
    }

    @discardableResult
    func loadImage(from url: URL, completion: @escaping (UIImage?) -> Void) -> URLSessionDataTask? {
        let key = url.absoluteString as NSString
        if let cached = cache.object(forKey: key) {
            completion(cached)
            return nil
        }

        let task = session.dataTask(with: url) { [weak self] data, response, error in
            guard let self = self,
                  error == nil,
                  let data = data,
                  !data.isEmpty else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                DispatchQueue.main.async { completion(nil) }
                return
            }

            let trimBars = AppSettings.shared.trimThumbnailBlackBars
            self.decodeQueue.async { [weak self] in
                guard let self = self else {
                    DispatchQueue.main.async { completion(nil) }
                    return
                }
                // V4.5.4 : décodage downsampled (ImageIO) — faible empreinte mémoire.
                var rawImage = Self.downsampledImage(from: data) ?? UIImage(data: data)
                // Filet : si le CDN a répondu en AVIF malgré l'Accept (ou vieille URL en cache),
                // on re-télécharge une fois en JPEG strict.
                if rawImage == nil, Self.looksLikeAvif(data) {
                    var jpegData: Data?
                    let sem = DispatchSemaphore(value: 0)
                    Self.fallbackJPEGSession.dataTask(with: url) { d, _, _ in
                        jpegData = d
                        sem.signal()
                    }.resume()
                    _ = sem.wait(timeout: .now() + 20)
                    if let jd = jpegData {
                        rawImage = Self.downsampledImage(from: jd) ?? UIImage(data: jd)
                    }
                }
                guard let rawImage = rawImage else {
                    DispatchQueue.main.async { completion(nil) }
                    return
                }
                let cleaned = trimBars ? Self.trimBlackLetterboxIfNeeded(rawImage) : rawImage
                let prepared: UIImage
                if #available(iOS 15.0, *), let decoded = cleaned.preparingForDisplay() {
                    prepared = decoded
                } else {
                    prepared = cleaned
                }
                let pixelCost = Int(prepared.size.width * prepared.size.height * prepared.scale * prepared.scale * 4)
                self.cache.setObject(prepared, forKey: key, cost: max(1, pixelCost))
                DispatchQueue.main.async { completion(prepared) }
            }
        }
        task.resume()
        return task
    }

    func prefetch(with url: URL) {
        guard AppSettings.shared.prefetchThumbnails else { return }
        let key = url.absoluteString as NSString
        guard cache.object(forKey: key) == nil else { return }
        _ = loadImage(from: url) { _ in }
    }

    private static func trimBlackLetterboxIfNeeded(_ image: UIImage) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let width = cg.width
        let height = cg.height
        guard width >= 160, height >= 120 else { return image }

        let ratio = Double(width) / Double(height)
        guard ratio > 1.24 && ratio < 1.55 else { return image }

        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            return image
        }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))

        let maxTrim = height / 5
        let stepX = max(1, width / 24)

        func isRowBlack(_ y: Int) -> Bool {
            let rowOffset = y * bytesPerRow
            var brightSamples = 0
            var x = stepX
            while x < width - stepX {
                let idx = rowOffset + x * bytesPerPixel
                let r = pixels[idx]
                let g = pixels[idx + 1]
                let b = pixels[idx + 2]
                if r > 16 || g > 16 || b > 16 {
                    brightSamples += 1
                    if brightSamples >= 2 { return false }
                }
                x += stepX
            }
            return true
        }

        var topInset = 0
        while topInset < maxTrim && isRowBlack(topInset) {
            topInset += 1
        }
        var bottomInset = 0
        while bottomInset < maxTrim && isRowBlack(height - 1 - bottomInset) {
            bottomInset += 1
        }

        guard topInset >= 8, bottomInset >= 8, abs(topInset - bottomInset) <= 6 else { return image }
        let croppedHeight = height - topInset - bottomInset
        guard croppedHeight >= height / 2 else { return image }

        let cropRect = CGRect(x: 0, y: topInset, width: width, height: croppedHeight)
        guard let croppedCG = cg.cropping(to: cropRect) else { return image }
        return UIImage(cgImage: croppedCG, scale: image.scale, orientation: image.imageOrientation)
    }
}

private var imageTaskKey: UInt8 = 0
private var imageURLKey: UInt8 = 0

extension UIImageView {
    func setImage(with url: URL?, placeholder: UIImage? = nil, completion: ((UIImage?) -> Void)? = nil) {
        guard let url = url else {
            cancelImageLoad()
            image = placeholder
            completion?(nil)
            return
        }
        setImage(with: [url], placeholder: placeholder, completion: completion)
    }

    func setImage(with urls: [URL], placeholder: UIImage? = nil, completion: ((UIImage?) -> Void)? = nil) {
        cancelImageLoad()
        guard let first = urls.first else {
            image = placeholder
            completion?(nil)
            return
        }

        if let fast = NativeImageLoader.shared.cachedImage(for: first) {
            objc_setAssociatedObject(self, &imageURLKey, first.absoluteString, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            self.image = fast
            completion?(fast)
            return
        }

        image = placeholder
        let token = first.absoluteString
        objc_setAssociatedObject(self, &imageURLKey, token, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        loadChain(urls: urls, index: 0, token: token, completion: completion)
    }

    private func loadChain(urls: [URL], index: Int, token: String, completion: ((UIImage?) -> Void)?) {
        guard index < urls.count else {
            completion?(nil)
            return
        }
        let currentURL = urls[index]
        let task = NativeImageLoader.shared.loadImage(from: currentURL) { [weak self] loaded in
            guard let self = self else { return }
            let activeToken = objc_getAssociatedObject(self, &imageURLKey) as? String
            guard activeToken == token else { return }

            if let loaded = loaded {
                UIView.transition(with: self, duration: 0.18, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                    self.image = loaded
                }
                completion?(loaded)
            } else if index + 1 < urls.count {
                self.loadChain(urls: urls, index: index + 1, token: token, completion: completion)
            } else {
                completion?(nil)
            }
        }
        objc_setAssociatedObject(self, &imageTaskKey, task, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    func cancelImageLoad() {
        if let task = objc_getAssociatedObject(self, &imageTaskKey) as? URLSessionDataTask {
            task.cancel()
        }
        objc_setAssociatedObject(self, &imageTaskKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        objc_setAssociatedObject(self, &imageURLKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }
}
