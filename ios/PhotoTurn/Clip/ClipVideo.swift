// Video ind og ud (AVFoundation, ingen UIKit, så det også testes på macOS i CI).
// `normalize`: optagelsen bliver til en opretstående H.264-video i almindelige farver (SDR), højst 1440 px på den lange led.
// `frames`: billederne ét for ét som pixels. `write`: et færdigt klip med mærkerne, der gør det til en Live Photo-video.
import AVFoundation
import CoreVideo

enum ClipError: LocalizedError {
    case noVideo, read(String), write(String), noCard, noStill, badLive
    var errorDescription: String? {
        switch self {
        case .noVideo: return "Der er ingen video i optagelsen"
        case .read(let s): return "Videoen kunne ikke læses (\(s))"
        case .write(let s): return "Videoen kunne ikke skrives (\(s))"
        case .noCard: return "Kortets forside blev ikke fundet"
        case .noStill: return "Billedet mangler"
        case .badLive: return "Live Photo kunne ikke laves"
        }
    }
}

struct ClipInfo: Codable, Equatable {
    var w: Int, h: Int, count: Int
    var duration: Double
    /// Hvornår i videoen stillbilledet er taget (sekunder)
    var still: Double
}

enum ClipVideo {
    static let stillKey = "com.apple.quicktime.still-image-time"
    static let bgra: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
    ]
    static let rec709: [String: Any] = [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
    ]

    static func settings(w: Int, h: Int, mbit: Double) -> [String: Any] {
        [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
         AVVideoColorPropertiesKey: rec709,
         AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(mbit * 1_000_000),
                                           AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]]
    }

    // MARK: Ind

    static func normalize(_ src: URL, to dst: URL) async throws -> ClipInfo {
        let asset = AVURLAsset(url: src)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ClipError.noVideo }
        // højst 6 sekunder (et Live Photo er 3)
        let dur = min(6, try await asset.load(.duration).seconds)
        let comp = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset)
        comp.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        comp.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        comp.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        let size = comp.renderSize
        let k = min(1, 1440 / max(size.width, size.height))
        let w = Int((size.width * k / 2).rounded()) * 2, h = Int((size.height * k / 2).rounded()) * 2

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: dur, preferredTimescale: 600))
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: bgra)
        out.videoComposition = comp
        out.alwaysCopiesSampleData = false
        reader.add(out)
        try? FileManager.default.removeItem(at: dst)
        let writer = try AVAssetWriter(outputURL: dst, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings(w: w, h: h, mbit: 24))
        input.expectsMediaDataInRealTime = false
        writer.add(input)
        guard reader.startReading() else { throw ClipError.read(reader.error?.localizedDescription ?? "start") }
        guard writer.startWriting() else { throw ClipError.write(writer.error?.localizedDescription ?? "start") }
        writer.startSession(atSourceTime: .zero)
        var n = 0
        while let s = out.copyNextSampleBuffer() {
            guard CMSampleBufferGetImageBuffer(s) != nil else { continue }
            try await ready(input, writer)
            guard input.append(s) else { throw ClipError.write(writer.error?.localizedDescription ?? "billede \(n)") }
            n += 1
        }
        if reader.status == .failed { throw ClipError.read(reader.error?.localizedDescription ?? "?") }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed, n > 0 else { throw ClipError.write(writer.error?.localizedDescription ?? "slut") }
        let still = await stillTime(asset) ?? 0
        return ClipInfo(w: w, h: h, count: n, duration: dur, still: min(still, dur))
    }

    private static func ready(_ i: AVAssetWriterInput, _ w: AVAssetWriter) async throws {
        while !i.isReadyForMoreMediaData {
            if w.status == .failed || w.status == .cancelled { throw ClipError.write(w.error?.localizedDescription ?? "stoppet") }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    /// Stillbilledets plads i en Live Photo-video (nil = en almindelig video)
    static func stillTime(_ asset: AVAsset) async -> Double? {
        guard let tracks = try? await asset.loadTracks(withMediaType: .metadata) else { return nil }
        for t in tracks {
            guard let r = try? AVAssetReader(asset: asset) else { continue }
            let o = AVAssetReaderTrackOutput(track: t, outputSettings: nil)
            guard r.canAdd(o) else { continue }
            r.add(o)
            guard r.startReading() else { continue }
            while let s = o.copyNextSampleBuffer() {
                guard let g = AVTimedMetadataGroup(sampleBuffer: s) else { continue }
                if g.items.contains(where: { ($0.identifier?.rawValue ?? "").hasSuffix(stillKey) }) { return g.timeRange.start.seconds }
            }
        }
        return nil
    }

    // MARK: Billederne

    /// Kald `each` for hvert billede (nr., tid, pixels). Returnér false for at stoppe.
    static func frames(_ url: URL, _ each: (Int, CMTime, CVPixelBuffer) throws -> Bool) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ClipError.noVideo }
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: bgra)
        out.alwaysCopiesSampleData = false
        reader.add(out)
        guard reader.startReading() else { throw ClipError.read(reader.error?.localizedDescription ?? "start") }
        var i = 0, go = true
        while go, let s = out.copyNextSampleBuffer() {
            guard let pb = CMSampleBufferGetImageBuffer(s) else { continue }
            let t = CMSampleBufferGetPresentationTimeStamp(s)
            go = try autoreleasepool { try each(i, t, pb) }
            i += 1
        }
        if !go { reader.cancelReading() }
        if reader.status == .failed { throw ClipError.read(reader.error?.localizedDescription ?? "?") }
    }

    static func pixels(_ pb: CVPixelBuffer) -> RGBA8 {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), row = CVPixelBufferGetBytesPerRow(pb)
        var o = RGBA8(w: w, h: h)
        guard let base = CVPixelBufferGetBaseAddress(pb)?.assumingMemoryBound(to: UInt8.self) else { return o }
        o.px.withUnsafeMutableBufferPointer { d in
            for y in 0..<h {
                var s = base + y * row, k = y * w * 4
                for _ in 0..<w {
                    d[k] = s[2]; d[k + 1] = s[1]; d[k + 2] = s[0]; d[k + 3] = 255
                    s += 4; k += 4
                }
            }
        }
        return o
    }

    /// Læg det tegnede kort (forud ganget med alfa) på billedet
    static func lay(_ o: RGBA8, at p: (x: Int, y: Int), on pb: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), row = CVPixelBufferGetBytesPerRow(pb)
        guard let base = CVPixelBufferGetBaseAddress(pb)?.assumingMemoryBound(to: UInt8.self) else { return }
        o.px.withUnsafeBufferPointer { s in
            for y in max(0, -p.y)..<max(max(0, -p.y), min(o.h, h - p.y)) {
                for x in max(0, -p.x)..<max(max(0, -p.x), min(o.w, w - p.x)) {
                    let k = (y * o.w + x) * 4, al = Int(s[k + 3])
                    if al == 0 { continue }
                    let d = base + (y + p.y) * row + (x + p.x) * 4
                    for c in 0..<3 { d[2 - c] = UInt8(min(255, Int(s[k + c]) + (Int(d[2 - c]) * (255 - al) + 127) / 255)) }
                }
            }
        }
    }

    // MARK: Ud

    /// Skriv klippet igen med `patch` lagt på hvert billede. `audio`: optagelsen lyden hentes fra.
    /// `id` binder videoen sammen med stillbilledet (samme id i begge = et Live Photo).
    static func write(_ src: URL, info: ClipInfo, audio: URL?, id: String, to dst: URL,
                      patch: (Int) -> (RGBA8, (x: Int, y: Int))?) async throws {
        let tmp = dst.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let writer = try AVAssetWriter(outputURL: tmp, fileType: .mov)
        writer.metadata = [item("com.apple.quicktime.content.identifier", id as NSString, "com.apple.metadata.datatype.UTF-8")]

        let video = AVAssetWriterInput(mediaType: .video, outputSettings: settings(w: info.w, h: info.h, mbit: 12))
        video.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: bgra)
        writer.add(video)

        // lyden kopieres, som den er
        var sound: (AVAssetReader, AVAssetReaderTrackOutput, AVAssetWriterInput)?
        if let audio {
            let a = AVURLAsset(url: audio)
            if let t = try? await a.loadTracks(withMediaType: .audio).first, let r = try? AVAssetReader(asset: a) {
                r.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: info.duration, preferredTimescale: 600))
                let o = AVAssetReaderTrackOutput(track: t, outputSettings: nil)
                let f = try? await t.load(.formatDescriptions).first
                let i = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: f)
                i.expectsMediaDataInRealTime = false
                if f != nil, r.canAdd(o), writer.canAdd(i) {
                    r.add(o); writer.add(i)
                    if r.startReading() { sound = (r, o, i) } else { i.markAsFinished() }
                }
            }
        }

        // mærket for stillbilledets plads
        let spec: [String: Any] = [
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: "mdta/" + stillKey,
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: "com.apple.metadata.datatype.int8",
        ]
        var desc: CMFormatDescription?
        CMMetadataFormatDescriptionCreateWithMetadataSpecifications(allocator: kCFAllocatorDefault, metadataType: kCMMetadataFormatType_Boxed,
                                                                    metadataSpecifications: [spec] as CFArray, formatDescriptionOut: &desc)
        let meta = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: desc)
        let metaAdaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: meta)
        writer.add(meta)

        guard writer.startWriting() else { throw ClipError.write(writer.error?.localizedDescription ?? "start") }
        writer.startSession(atSourceTime: .zero)
        let still = CMTime(seconds: max(0, info.still), preferredTimescale: 600)
        metaAdaptor.append(AVTimedMetadataGroup(items: [item(stillKey, 0 as NSNumber, "com.apple.metadata.datatype.int8")],
                                                timeRange: CMTimeRange(start: still, duration: CMTime(value: 1, timescale: 100))))
        meta.markAsFinished()

        // lyd og billede skrives side om side (skriveren kræver begge)
        let audioTask = sound.map { s in
            Task.detached {
                while let b = s.1.copyNextSampleBuffer() {
                    while !s.2.isReadyForMoreMediaData {
                        if writer.status != .writing { return }
                        try? await Task.sleep(nanoseconds: 2_000_000)
                    }
                    if !s.2.append(b) { break }
                }
                s.2.markAsFinished()
            }
        }
        var failed: String?
        do {
            try await frames(src) { i, t, pb in
                while !video.isReadyForMoreMediaData {
                    if writer.status != .writing { failed = writer.error?.localizedDescription ?? "stoppet"; return false }
                    Thread.sleep(forTimeInterval: 0.002)
                }
                if Task.isCancelled { failed = "afbrudt"; return false }
                var use = pb
                if let p = patch(i) {
                    guard let c = copy(pb, adaptor.pixelBufferPool) else { failed = "plads"; return false }
                    lay(p.0, at: p.1, on: c)
                    use = c
                }
                if !adaptor.append(use, withPresentationTime: t) { failed = writer.error?.localizedDescription ?? "billede \(i)"; return false }
                return true
            }
        } catch { failed = error.localizedDescription }
        video.markAsFinished()
        if let failed { writer.cancelWriting(); await audioTask?.value; throw ClipError.write(failed) }
        await audioTask?.value
        await writer.finishWriting()
        guard writer.status == .completed else { throw ClipError.write(writer.error?.localizedDescription ?? "slut") }
        try? FileManager.default.removeItem(at: dst)
        try FileManager.default.moveItem(at: tmp, to: dst)
    }

    private static func copy(_ pb: CVPixelBuffer, _ pool: CVPixelBufferPool?) -> CVPixelBuffer? {
        guard let pool else { return nil }
        var o: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &o)
        guard let o else { return nil }
        CVPixelBufferLockBaseAddress(pb, .readOnly); CVPixelBufferLockBaseAddress(o, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly); CVPixelBufferUnlockBaseAddress(o, []) }
        guard let s = CVPixelBufferGetBaseAddress(pb), let d = CVPixelBufferGetBaseAddress(o) else { return nil }
        let a = CVPixelBufferGetBytesPerRow(pb), b = CVPixelBufferGetBytesPerRow(o)
        let h = min(CVPixelBufferGetHeight(pb), CVPixelBufferGetHeight(o))
        for y in 0..<h { memcpy(d + y * b, s + y * a, min(a, b)) }
        CVBufferPropagateAttachments(pb, o)
        return o
    }

    private static func item(_ key: String, _ value: NSCopying & NSObjectProtocol, _ type: String) -> AVMetadataItem {
        let i = AVMutableMetadataItem()
        i.keySpace = .quickTimeMetadata
        i.key = key as NSString
        i.value = value
        i.dataType = type
        return i
    }
}
