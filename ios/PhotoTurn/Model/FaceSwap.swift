// Kortskiftet i ét billede af klippet: `CardSwap` (fra RePhoto) med hjørnerne fra `FlipTrack`.
import Foundation

/// Hvilke billeder kortet ledes efter i: bagfra, hvor det ligger stille med forsiden frem
struct FlipPlan {
    let count: Int
    var anchorFrames: [Int] {
        guard count > 0 else { return [] }
        let step = max(1, count / 14)
        return stride(from: count - 1 - min(2, count / 10), through: count / 4, by: -step).map { $0 }
    }
}

struct FaceSwap: @unchecked Sendable {
    let frame: Int
    let swap: CardSwap

    init?(image: RGBA8, face: FlipTrack.Face, anchor: FlipTrack.Anchor, maxHeight: Int, before: FlipTrack.Face? = nil, after: FlipTrack.Face? = nil) {
        guard let s = CardSwap(image: image, quad: face.quad, refine: false, oldArt: anchor.name == nil ? nil : anchor.art,
                               oldRot: false, maxHeight: maxHeight,
                               motion: { h in Self.motion(h, before: before, now: face, after: after) }) else { return nil }
        frame = face.frame
        swap = s
    }

    /// Hvor langt kortet flytter sig, mens lukkeren er åben (ca. et halvt billede indendørs), i kortets egne retninger
    private static func motion(_ toRect: Homography, before: FlipTrack.Face?, now: FlipTrack.Face, after: FlipTrack.Face?) -> (x: Float, y: Float) {
        guard let a = before ?? after, let b = after ?? before else { return (0, 0) }
        let span = Double(max(1, before != nil && after != nil ? b.frame - a.frame : 1))
        let p = before == nil || after == nil ? now : a
        var x = 0.0, y = 0.0
        for k in 0..<4 {
            // forskydningen er lille i forhold til kortet: mål den omkring hjørnet, som det ligger nu
            let d = (b.quad[k] - p.quad[k]) * (0.5 / span)
            let u = toRect.apply(now.quad[k]), v = toRect.apply(now.quad[k] + d * 0.2)
            x += abs(v.x - u.x) * 5 / 4; y += abs(v.y - u.y) * 5 / 4
        }
        // rolige billeder: måling, ikke bevægelse
        return (x < 1.5 ? 0 : Float(min(x, 60)), y < 1.5 ? 0 : Float(min(y, 60)))
    }

    /// Trykkets farve må ikke flimre: samme sort og rød i hele klippet (målt i de roligste, bredeste billeder)
    static func calibrate(_ all: inout [FaceSwap]) {
        let wide = all.map { $0.swap.box.w }.sorted()
        guard let top = wide.last else { return }
        let ref = all.filter { Double($0.swap.box.w) > 0.85 * Double(top) }
        guard !ref.isEmpty else { return }
        func med(_ v: [Float]) -> Float { v.sorted()[v.count / 2] }
        let black = med(ref.map { $0.swap.blackLevel })
        let reds = ref.compactMap { $0.swap.redInk }
        let red = reds.count * 2 > ref.count ? SIMD3(med(reds.map(\.x)), med(reds.map(\.y)), med(reds.map(\.z))) : nil
        let blur = all.map { $0.swap.blurSigma }
        for i in all.indices {
            let near = Array(blur[max(0, i - 1)...min(all.count - 1, i + 1)])
            all[i].swap.calibrate(black: black, red: red, blur: med(near))
        }
    }

    func render(_ art: RGBA8, _ p: CardSwap.Params = .init()) -> (RGBA8, (x: Int, y: Int)) { (swap.render(art: art, p: p), (swap.box.x, swap.box.y)) }

    /// Læg det tegnede kort (forud ganget med alfa) på billedet
    static func lay(_ o: RGBA8, at p: (x: Int, y: Int), on im: inout RGBA8) {
        for y in 0..<o.h where y + p.y < im.h && y + p.y >= 0 {
            for x in 0..<o.w where x + p.x < im.w && x + p.x >= 0 {
                let s = (y * o.w + x) * 4, al = Int(o.px[s + 3])
                if al == 0 { continue }
                let d = ((y + p.y) * im.w + x + p.x) * 4
                for c in 0..<3 { im.px[d + c] = UInt8(min(255, Int(o.px[s + c]) + (Int(im.px[d + c]) * (255 - al) + 127) / 255)) }
            }
        }
    }
}
