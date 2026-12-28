// Fra én optagelse til et Live Photo pr. kort. Al tung regning sker her, i baggrunden.
import AVFoundation
import CoreGraphics
import Foundation

/// Det gemte resultat af analysen (kortets hjørner i hvert billede)
struct ClipTrack: Codable {
    var info: ClipInfo
    var card: String?            // det genkendte kort i optagelsen
    var anchor: Int              // billedet med forsiden tydeligst
    var anchorQuad: [P2]
    var faces: [Face]
    var fit: StillFit?           // filmens plads i fotoet
    struct Face: Codable { var frame: Int; var quad: [P2]; var score: Double }

    var firstFace: Double { faces.first.map { Double($0.frame) / Double(max(1, info.count)) * info.duration } ?? 0 }
    /// Stillbilledet viser allerede forsiden (så er tricket afsløret)
    var stillShowsFace: Bool { !faces.isEmpty && info.still >= firstFace }
}

final class ClipMaker: @unchecked Sendable {
    let clip: URL
    let track: ClipTrack
    private var swaps: [FaceSwap] = []
    private var at: [Int: Int] = [:]

    // MARK: Analyse

    /// Følg kortet gennem klippet. `manual`: hjørner sat i hånden i billede `manual.frame`.
    static func analyze(_ clip: URL, info: ClipInfo, manual: (frame: Int, quad: [P2])? = nil,
                        progress: @escaping @Sendable (Double) -> Void) async throws -> ClipTrack {
        // 1) små udgaver af alle billeder + de billeder, kortet ledes efter i
        let tries = manual.map { [$0.frame] } ?? FlipPlan(count: info.count).anchorFrames
        var planes: [CardMatch.Plane] = []
        planes.reserveCapacity(info.count)
        let lib = CardArt.library
        var keep: [Int: Data] = [:]
        try await ClipVideo.frames(clip) { i, _, pb in
            let px = ClipVideo.pixels(pb)
            planes.append(CardMatch.plane(px, maxSide: 480))
            if tries.contains(i) { keep[i] = Data(px.px) }
            if i % 8 == 0 { progress(0.1 * Double(i) / Double(max(1, info.count))) }
            return true
        }
        guard let last = planes.indices.last else { throw ClipError.noVideo }
        func still(_ i: Int) -> RGBA8? { keep[i].map { RGBA8(w: info.w, h: info.h, px: [UInt8]($0)) } }

        // 2) find kortet
        var best: FlipTrack.Anchor?
        if let m = manual, let img = still(min(m.frame, last)) {
            let id = CardMatch.identify(planes[min(m.frame, last)], quad: m.quad, templates: lib.templates(gw: 24, gh: 34))
            if id.score > 0.6 {
                let art = lib.arts[id.index].art
                best = .init(frame: min(m.frame, last), quad: m.quad, art: id.rot ? FlipTrack.turned(art) : art, name: lib.arts[id.index].name, score: id.score)
            } else {
                best = FlipTrack.cut(img, frame: min(m.frame, last), quad: m.quad, score: 0.5)
            }
        } else {
            for (n, i) in tries.enumerated() {
                try Task.checkCancellation()
                if let img = still(i), let a = FlipTrack.anchor(img, frame: i, library: lib), a.score > best?.score ?? 0 { best = a }
                progress(0.1 + 0.2 * Double(n + 1) / Double(tries.count))
                if (best?.score ?? 0) > 0.88 { break }
            }
            if best == nil, let i = tries.first, let img = still(i) { best = FlipTrack.anchor(img, frame: i, library: lib, loose: true) }
        }
        guard let anchor = best else { throw ClipError.noCard }
        keep = [:]

        // 3) følg det, og find hjørnerne præcist
        let cam = FlipCamera(w: info.w, h: info.h)
        let poses = FlipTrack.track(planes: planes, cam: cam, anchor: anchor)
        planes = []
        progress(0.5)
        var faces: [FlipTrack.Face] = []
        try await batches(clip, poses.keys.sorted()) { i, img in
            FlipTrack.polish(img, frame: i, pose: poses[i]!, cam: cam, anchor: anchor)
        } done: { part in
            faces += part.compactMap { $0 }
            progress(0.5 + 0.5 * Double(faces.count) / Double(max(1, poses.count)))
        }
        faces = FlipTrack.smooth(faces.sorted { $0.frame < $1.frame })
        guard faces.count >= 5 else { throw ClipError.noCard }
        return ClipTrack(info: info, card: anchor.name, anchor: anchor.frame, anchorQuad: anchor.quad,
                         faces: faces.map { .init(frame: $0.frame, quad: $0.quad, score: $0.score) })
    }

    /// Udvalgte billeder i fuld størrelse, nogle få ad gangen (hukommelse), hver på sin kerne
    private static func batches<T>(_ clip: URL, _ wanted: [Int], _ work: @escaping (Int, RGBA8) -> T, done: ([T]) -> Void) async throws {
        let want = Set(wanted), last = wanted.last ?? -1, size = 6
        var hold: [(Int, RGBA8)] = []
        func flush() {
            let h = hold
            hold = []
            guard !h.isEmpty else { return }
            var out = [T?](repeating: nil, count: h.count)
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: h.count) { k in
                let v = work(h[k].0, h[k].1)
                lock.lock(); out[k] = v; lock.unlock()
            }
            done(out.compactMap { $0 })
        }
        try await ClipVideo.frames(clip) { i, _, pb in
            if Task.isCancelled { return false }
            if want.contains(i) { hold.append((i, ClipVideo.pixels(pb))) }
            if hold.count >= size { flush() }
            return i < last
        }
        try Task.checkCancellation()
        flush()
    }

    // MARK: Kortskiftet

    /// Lys, skygger og fingre måles i hvert billede (én gang for alle 52 kort)
    init(clip: URL, track: ClipTrack) async throws {
        self.clip = clip
        self.track = track
        let f = track.faces.map { FlipTrack.Face(frame: $0.frame, quad: $0.quad, score: $0.score) }
        guard !f.isEmpty else { throw ClipError.noCard }
        // det genkendte kort, vendt som i billedet
        var art: RGBA8?
        if let n = track.card, let a = CardArt.library.arts.first(where: { $0.name == n })?.art,
           let mid = f.min(by: { abs($0.frame - track.anchor) < abs($1.frame - track.anchor) }) {
            var rot = false
            try await ClipVideo.frames(clip) { i, _, pb in
                guard i == mid.frame else { return true }
                let p = CardMatch.plane(ClipVideo.pixels(pb), maxSide: 480)
                rot = CardMatch.identify(p, quad: mid.quad, templates: [CardMatch.template(n, a, gw: 24, gh: 34)]).rot
                return false
            }
            art = rot ? FlipTrack.turned(a) : a
        }
        let anchor = FlipTrack.Anchor(frame: track.anchor, quad: track.anchorQuad, art: art ?? RGBA8(w: 1, h: 1),
                                      name: art == nil ? nil : track.card, score: 1)
        // ca. 38 byte pr. pixel pr. billede: hold det under ≈ 450 MB
        let maxH = min(640, Int((450e6 / (Double(f.count) * 38)).squareRoot()))
        let index = Dictionary(uniqueKeysWithValues: f.indices.map { (f[$0].frame, $0) })
        var all: [FaceSwap] = []
        try await Self.batches(clip, f.map(\.frame)) { i, img -> FaceSwap? in
            let k = index[i]!
            return FaceSwap(image: img, face: f[k], anchor: anchor, maxHeight: maxH,
                            before: k > 0 ? f[k - 1] : nil, after: k + 1 < f.count ? f[k + 1] : nil)
        } done: { all += $0.compactMap { $0 } }
        all.sort { $0.frame < $1.frame }
        FaceSwap.calibrate(&all)
        swaps = all
        at = Dictionary(uniqueKeysWithValues: all.indices.map { (all[$0].frame, $0) })
    }

    /// Lav videoen med `art` på forsiden
    func make(_ art: RGBA8, params: CardSwap.Params = .init(), audio: URL?, id: String, to dst: URL) async throws {
        var o = [(RGBA8, (x: Int, y: Int))?](repeating: nil, count: swaps.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: swaps.count) { k in
            let r = swaps[k].render(art, params)
            lock.lock(); o[k] = r; lock.unlock()
        }
        let done = o
        try await ClipVideo.write(clip, info: track.info, audio: audio, id: id, to: dst) { i in self.at[i].flatMap { done[$0] } }
    }

    /// Ét billede fra klippet
    static func frame(_ clip: URL, _ n: Int) async -> CGImage? {
        var o: CGImage?
        try? await ClipVideo.frames(clip) { i, _, pb in
            guard i == n else { return true }
            o = Pixels.image(ClipVideo.pixels(pb))
            return false
        }
        return o
    }

    /// Billedet, der ses til tiden `t`
    static func frame(_ clip: URL, at t: Double) async -> RGBA8? {
        var o: RGBA8?
        try? await ClipVideo.frames(clip) { _, at, pb in
            if o != nil, at.seconds > t + 0.001 { return false }
            o = ClipVideo.pixels(pb)
            return true
        }
        return o
    }

    /// Læg filmen på fotoet (samme udsnit)
    static func fit(_ clip: URL, info: ClipInfo, still: CGImage) async -> StillFit? {
        guard let f = await frame(clip, at: info.still) else { return nil }
        return StillFit.find(still: Pixels.from(still), film: f)
    }
}
