// Billeder til gitteret og fremviseren. src >= 0 = puljen, src < 0 = eget foto nr. -src-1 (ældste = -1),
// trickSrc = billedet med kortet.
import Photos
import UIKit

final class ImageBox { let image: CGImage; init(_ i: CGImage) { image = i } }

let trickSrc = Int32.max

/// Stillbilledet med kortets bagside (trådsikkert; læses af gitteret og fremviseren). Det er det samme for alle kort.
final class TrickStill {
    static let shared = TrickStill()
    private let lock = NSLock()
    private var small: CGImage?
    private var big: CGImage?
    private var full: CGImage?

    func set(_ full: CGImage?) {
        let b = full.flatMap { Self.scale($0, 400) }, s = b.flatMap { Self.scale($0, 120) }
        lock.lock(); self.full = full; big = b; small = s; lock.unlock()
    }
    func get(big wantBig: Bool) -> CGImage? {
        lock.lock(); defer { lock.unlock() }
        return wantBig ? big : small
    }
    var image: CGImage? { lock.lock(); defer { lock.unlock() }; return full }
    var aspect: CGFloat { image.map { CGFloat($0.width) / CGFloat(max(1, $0.height)) } ?? 0.75 }

    private static func scale(_ i: CGImage, _ side: CGFloat) -> CGImage? {
        let k = min(1, side / CGFloat(min(i.width, i.height)))
        let w = Int(CGFloat(i.width) * k), h = Int(CGFloat(i.height) * k)
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage()
    }
}

final class ImageStore {
    static let shared = ImageStore()

    static let smallPx = 72
    static let bigPx = 300

    private var smallPool: [CGImage?] = []
    private let lock = NSLock()
    private let bigCache = NSCache<NSNumber, ImageBox>()
    private let realSmall = NSCache<NSNumber, ImageBox>()
    private let queue = DispatchQueue(label: "phototurn.images", qos: .userInitiated, attributes: .concurrent)
    private var waiting: [String: [(CGImage?) -> Void]] = [:]

    let fullSession: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 20 << 20, diskCapacity: 400 << 20)
        c.requestCachePolicy = .returnCacheDataElseLoad
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    private init() {
        bigCache.countLimit = 260
        realSmall.countLimit = 400
    }

    /// Afkod alle små puljebilleder i baggrunden (ca. 15 MB i hukommelsen).
    func preloadSmall() {
        let pool = Pool.shared
        lock.lock(); if smallPool.count != pool.count { smallPool = Array(repeating: nil, count: pool.count) }; lock.unlock()
        DispatchQueue.global(qos: .utility).async {
            DispatchQueue.concurrentPerform(iterations: pool.count) { i in
                if self.small(Int32(i)) != nil { return }
                let img = Self.downsample(url: pool.url(i), px: Self.smallPx)
                self.lock.lock(); self.smallPool[i] = img; self.lock.unlock()
            }
        }
    }

    func small(_ src: Int32) -> CGImage? {
        if src == trickSrc { return TrickStill.shared.get(big: false) }
        if src >= 0 {
            lock.lock(); defer { lock.unlock() }
            let i = Int(src)
            return i < smallPool.count ? smallPool[i] : nil
        }
        return realSmall.object(forKey: NSNumber(value: src))?.image
    }

    func big(_ src: Int32) -> CGImage? {
        if src == trickSrc { return TrickStill.shared.get(big: true) }
        return bigCache.object(forKey: NSNumber(value: src))?.image
    }

    /// Hent billedet asynkront; `done` kaldes på hovedtråden.
    func load(_ src: Int32, big: Bool, _ done: @escaping (CGImage?) -> Void) {
        if src == trickSrc { DispatchQueue.main.async { done(TrickStill.shared.get(big: big)) }; return }
        let key = "\(src)-\(big)"
        lock.lock()
        if waiting[key] != nil { waiting[key]!.append(done); lock.unlock(); return }
        waiting[key] = [done]
        lock.unlock()
        let finish: (CGImage?) -> Void = { img in
            DispatchQueue.main.async {
                self.lock.lock(); let cbs = self.waiting.removeValue(forKey: key) ?? []; self.lock.unlock()
                for cb in cbs { cb(img) }
            }
        }
        if src >= 0 {
            queue.async {
                let img = Self.downsample(url: Pool.shared.url(Int(src)), px: big ? Self.bigPx : Self.smallPx)
                if let img {
                    if big { self.bigCache.setObject(ImageBox(img), forKey: NSNumber(value: src)) }
                    else { self.lock.lock(); if Int(src) < self.smallPool.count { self.smallPool[Int(src)] = img }; self.lock.unlock() }
                }
                finish(img)
            }
        } else {
            let k = Int(-src - 1)
            let real = RealPhotos.shared
            guard let asset = real.asset(k) else { finish(nil); return }
            Task {
                let px = CGFloat(big ? 400 : 120)
                let img = await real.image(asset, px: px, quality: big)
                if let img { (big ? self.bigCache : self.realSmall).setObject(ImageBox(img), forKey: NSNumber(value: src)) }
                finish(img)
            }
        }
    }

    /// Biblioteket er læst igen: numrene kan pege på andre fotos
    func forgetReal() {
        realSmall.removeAllObjects()
        bigCache.removeAllObjects()
    }

    /// Billedformat (bredde/højde) til fremviseren
    func aspect(_ src: Int32) -> CGFloat {
        if src == trickSrc { return TrickStill.shared.aspect }
        if src >= 0 { return Pool.shared.aspect(Int(src)) }
        guard let a = RealPhotos.shared.asset(Int(-src - 1)), a.pixelHeight > 0 else { return 1 }
        return CGFloat(a.pixelWidth) / CGFloat(a.pixelHeight)
    }

    /// Live Photo?
    func isLive(_ src: Int32) -> Bool {
        if src == trickSrc { return true }
        guard src < 0 else { return false }
        return RealPhotos.shared.asset(Int(-src - 1))?.mediaSubtypes.contains(.photoLive) ?? false
    }

    /// Fuldt billede til fremviseren. Puljen hentes fra Picsum (caches på disken).
    func full(_ src: Int32, screenPx: CGFloat) async -> CGImage? {
        if src == trickSrc { return TrickStill.shared.image }
        if src >= 0 {
            let i = Int(src)
            let a = Pool.shared.aspect(i)
            let w = 1080, h = max(200, Int((1080 / a).rounded()))
            guard let url = URL(string: "https://picsum.photos/id/\(Pool.shared.picsumID(i))/\(w)/\(h)") else { return nil }
            guard let (d, r) = try? await fullSession.data(from: url), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return Self.downsample(data: d, px: 1600)
        }
        guard let a = RealPhotos.shared.asset(Int(-src - 1)) else { return nil }
        return await RealPhotos.shared.image(a, px: screenPx, quality: true, fit: true)
    }

    static func downsample(url: URL, px: Int) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return thumb(s, px)
    }

    static func downsample(data: Data, px: Int) -> CGImage? {
        guard let s = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return thumb(s, px)
    }

    private static func thumb(_ s: CGImageSource, _ px: Int) -> CGImage? {
        let o: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: px,
        ]
        return CGImageSourceCreateThumbnailAtIndex(s, 0, o as CFDictionary)
    }
}
