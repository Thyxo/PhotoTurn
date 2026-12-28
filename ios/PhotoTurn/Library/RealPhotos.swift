// Dit eget fotobibliotek (PhotoKit): alle fotos i datoorden, og ægte Live Photos lagt ind i det.
// Optagelsen selv og de billeder, appen har lagt i Fotos, vises ikke i appens bibliotek (så lå kortet der to gange).
import Photos
import UIKit

final class RealPhotos {
    static let shared = RealPhotos()

    /// Et øjebliksbillede af biblioteket. `order` peger ind i `result` (de skjulte er sprunget over), ældste først.
    struct Snapshot {
        var result: PHFetchResult<PHAsset>?
        var order: [Int] = []
        var dates: [Date] = []
    }
    private(set) var snap = Snapshot()
    let manager = PHCachingImageManager()

    var count: Int { snap.order.count }
    var dates: [Date] { snap.dates }
    func asset(_ k: Int) -> PHAsset? { snap.order.indices.contains(k) ? snap.result?.object(at: snap.order[k]) : nil }

    var authorized: Bool {
        let s = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return s == .authorized || s == .limited
    }
    var limited: Bool { PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited }
    var undetermined: Bool { PHPhotoLibrary.authorizationStatus(for: .readWrite) == .notDetermined }

    func requestAccess() async -> Bool {
        let s = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return s == .authorized || s == .limited
    }

    private static func fetch() -> PHFetchResult<PHAsset> {
        let opt = PHFetchOptions()
        opt.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        return PHAsset.fetchAssets(with: .image, options: opt)
    }

    /// Hent hele biblioteket (i baggrunden: datoerne læses for hvert foto)
    func load(hidden: Set<String>) async {
        guard authorized else { await MainActor.run { snap = Snapshot() }; return }
        let s = await Task.detached(priority: .userInitiated) { () -> Snapshot in
            var s = Snapshot(result: Self.fetch())
            let n = s.result?.count ?? 0
            s.order.reserveCapacity(n)
            s.dates.reserveCapacity(n)
            s.result?.enumerateObjects { a, i, _ in
                if !hidden.isEmpty, hidden.contains(a.localIdentifier) { return }
                s.order.append(i)
                s.dates.append(a.creationDate ?? .distantPast)
            }
            return s
        }.value
        await MainActor.run { snap = s }
    }

    /// Ændrer sig, når der kommer fotos til eller nogle slettes
    func signature() -> String {
        guard authorized else { return "" }
        let r = Self.fetch()
        return "\(r.count) \(r.lastObject?.localIdentifier ?? "")"
    }

    func image(_ asset: PHAsset, px: CGFloat, quality: Bool, fit: Bool = false) async -> CGImage? {
        await withCheckedContinuation { cont in
            let o = PHImageRequestOptions()
            o.deliveryMode = quality ? .highQualityFormat : .fastFormat
            o.resizeMode = quality ? .exact : .fast
            o.isNetworkAccessAllowed = true
            o.isSynchronous = false
            var done = false
            manager.requestImage(for: asset, targetSize: CGSize(width: px, height: px),
                                 contentMode: fit ? .aspectFit : .aspectFill, options: o) { img, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if done || (degraded && quality) { return }
                done = true
                cont.resume(returning: img.flatMap(Self.upright))
            }
        }
    }

    /// Et af dine egne Live Photos (de skal også kunne afspilles, ellers skiller billedet med kortet sig ud)
    func livePhoto(_ asset: PHAsset, px: CGFloat) async -> PHLivePhoto? {
        await withCheckedContinuation { cont in
            let o = PHLivePhotoRequestOptions()
            o.deliveryMode = .highQualityFormat
            o.isNetworkAccessAllowed = true
            var done = false
            manager.requestLivePhoto(for: asset, targetSize: CGSize(width: px, height: px), contentMode: .aspectFit, options: o) { l, info in
                if done || (info?[PHImageResultIsDegradedKey] as? Bool) == true { return }
                done = true
                cont.resume(returning: l)
            }
        }
    }

    /// CGImage der vender rigtigt (UIImage kan have en orientering)
    static func upright(_ img: UIImage) -> CGImage? {
        if img.imageOrientation == .up, let cg = img.cgImage { return cg }
        let f = UIGraphicsImageRendererFormat.default()
        f.scale = 1
        return UIGraphicsImageRenderer(size: img.size, format: f).image { _ in img.draw(at: .zero) }.cgImage
    }

    // MARK: Optagelsen ind

    static func asset(id: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    /// Kopiér originalfilerne ud: stillbilledet (nil for en video) og videoen
    static func originals(_ a: PHAsset, still: URL, video: URL) async throws -> Bool {
        let res = PHAssetResource.assetResources(for: a)
        guard let v = res.first(where: { $0.type == .pairedVideo }) ?? res.first(where: { $0.type == .video }) else { throw ClipError.noVideo }
        try await copy(v, to: video)
        guard a.mediaType == .image else { return false }
        guard let p = res.first(where: { $0.type == .photo }) else { throw ClipError.noStill }
        try await copy(p, to: still)
        return true
    }

    private static func copy(_ r: PHAssetResource, to url: URL) async throws {
        try? FileManager.default.removeItem(at: url)
        let o = PHAssetResourceRequestOptions()
        o.isNetworkAccessAllowed = true
        try await PHAssetResourceManager.default().writeData(for: r, toFile: url, options: o)
    }

    // MARK: Ud i iPhonens egen Fotos

    /// Læg et Live Photo ind i Fotos på datoen `date` (uden sted). Giver id'et.
    func add(still: URL, video: URL, date: Date) async throws -> String {
        final class Box: @unchecked Sendable { var id: String? }
        let box = Box()
        try await PHPhotoLibrary.shared().performChanges {
            let r = PHAssetCreationRequest.forAsset()
            r.addResource(with: .photo, fileURL: still, options: nil)
            r.addResource(with: .pairedVideo, fileURL: video, options: nil)
            r.creationDate = date
            box.id = r.placeholderForCreatedAsset?.localIdentifier
        }
        guard let id = box.id else { throw ClipError.badLive }
        Self.added.append(id)
        return id
    }

    /// Fjern dem igen (iOS spørger, om de må slettes). De forsvinder også fra listen, hvis de allerede er væk.
    func removeAdded() async -> Bool {
        let res = PHAsset.fetchAssets(withLocalIdentifiers: Self.added, options: nil)
        guard res.count > 0 else { Self.added = []; return true }
        do {
            try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(res) }
            Self.added = []
            return true
        } catch { return false }
    }

    static var added: [String] {
        get { UserDefaults.standard.stringArray(forKey: "phototurn.added") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(200)), forKey: "phototurn.added") }
    }
}
