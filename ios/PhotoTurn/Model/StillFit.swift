// Fotoet og filmen har ikke samme udsnit: iPhonen beskærer filmen for at holde den rolig. Her findes det, hvor i fotoet
// filmen hører til, så de to billeder ligger præcist oven på hinanden, når fingeren sættes på.
import Foundation

/// Filmens plads i fotoet (0…1 af fotoets bredde og højde, origo øverst til venstre)
struct StillFit: Codable, Equatable {
    struct Box: Codable, Equatable { var x: Double, y: Double, w: Double, h: Double }
    /// Dér, hvor filmen passer med fotoet
    var place: Box
    /// Lidt større, hvis filmen ellers ikke dækker hele fotoet
    var fill: Box
    var score = 0.0

    init(place: Box, score: Double = 1) {
        self.place = place
        self.score = score
        let k = max(1, 1 / place.w, 1 / place.h)
        let w = place.w * k, h = place.h * k
        let cx = place.x + place.w / 2, cy = place.y + place.h / 2
        fill = Box(x: min(0, max(1 - w, cx - w / 2)), y: min(0, max(1 - h, cy - h / 2)), w: w, h: h)
    }

    /// Filmen midt i fotoet, så den lige dækker det
    static func centered(still: (w: Int, h: Int), film: (w: Int, h: Int)) -> StillFit {
        let k = max(Double(still.w) / Double(film.w), Double(still.h) / Double(film.h))
        let w = Double(film.w) * k / Double(still.w), h = Double(film.h) * k / Double(still.h)
        return StillFit(place: Box(x: (1 - w) / 2, y: (1 - h) / 2, w: w, h: h), score: 0)
    }

    /// Find filmens plads. `film` er billedet fra filmen i det øjeblik, fotoet er taget.
    static func find(still: RGBA8, film: RGBA8) -> StillFit {
        let start = centered(still: (still.w, still.h), film: (film.w, film.h))
        guard still.w > 32, still.h > 32, film.w > 32, film.h > 32 else { return start }
        // skala = filmens bredde i forhold til fotoets; mx/my = filmens midte i fotoet
        var best = (s: start.place.w, x: 0.5, y: 0.5, v: -1.0)
        let ratio = start.place.h / start.place.w
        func box(_ s: Double, _ x: Double, _ y: Double) -> Box { Box(x: x - s / 2, y: y - s * ratio / 2, w: s, h: s * ratio) }

        // groft: alle størrelser og pladser i et lille billede
        let a = Plane(still, side: 72), b = Plane(film, side: 72)
        let from = start.place.w
        for i in 0...22 {
            let s = from * (0.74 + 0.025 * Double(i))
            for dy in -9...9 {
                for dx in -9...9 {
                    let x = 0.5 + Double(dx) * 0.016, y = 0.5 + Double(dy) * 0.016
                    let v = match(a, b, box(s, x, y), step: 2)
                    if v > best.v { best = (s, x, y, v) }
                }
            }
        }
        // fint: mindre og mindre skridt i større og større billeder
        for (side, first) in [(144, 0.012), (320, 0.004)] {
            let a = Plane(still, side: side), b = Plane(film, side: side)
            best.v = match(a, b, box(best.s, best.x, best.y), step: 1)
            var d = first
            while d > 0.0002 {
                var moved = false
                for (ds, dx, dy) in [(d, 0.0, 0.0), (-d, 0, 0), (0, d, 0), (0, -d, 0), (0, 0, d), (0, 0, -d)] {
                    let s = best.s * (1 + ds), x = best.x + dx, y = best.y + dy
                    let v = match(a, b, box(s, x, y), step: 1)
                    if v > best.v { best = (s, x, y, v); moved = true }
                }
                if !moved { d /= 2 }
            }
        }
        // ligner de ikke hinanden, er midten det bedste gæt
        guard best.v > 0.45 else { return start }
        return StillFit(place: box(best.s, best.x, best.y), score: best.v)
    }

    /// Lyset uden det helt bløde (fotoet og filmen er ikke lige lyse)
    private struct Plane {
        let w: Int, h: Int
        let v: [Float]

        init(_ img: RGBA8, side: Int) {
            let k = Double(side) / Double(max(img.w, img.h))
            let w = max(8, Int(Double(img.w) * k)), h = max(8, Int(Double(img.h) * k))
            var o = [Float](repeating: 0, count: w * h)
            img.px.withUnsafeBufferPointer { p in
                for y in 0..<h {
                    let y0 = y * img.h / h, y1 = max(y0 + 1, (y + 1) * img.h / h)
                    for x in 0..<w {
                        let x0 = x * img.w / w, x1 = max(x0 + 1, (x + 1) * img.w / w)
                        var s = 0, n = 0
                        for yy in y0..<y1 { for xx in x0..<x1 { let i = (yy * img.w + xx) * 4; s += Int(p[i]) + 2 * Int(p[i + 1]) + Int(p[i + 2]); n += 4 } }
                        o[y * w + x] = Float(s) / Float(n)
                    }
                }
            }
            // minus gennemsnittet omkring hvert punkt
            let r = max(2, side / 14)
            var sum = [Float](repeating: 0, count: (w + 1) * (h + 1))
            for y in 0..<h {
                var row: Float = 0
                for x in 0..<w { row += o[y * w + x]; sum[(y + 1) * (w + 1) + x + 1] = sum[y * (w + 1) + x + 1] + row }
            }
            var d = o
            for y in 0..<h {
                let a = max(0, y - r), b = min(h, y + r + 1)
                for x in 0..<w {
                    let c = max(0, x - r), e = min(w, x + r + 1)
                    let m = (sum[b * (w + 1) + e] - sum[a * (w + 1) + e] - sum[b * (w + 1) + c] + sum[a * (w + 1) + c]) / Float((b - a) * (e - c))
                    d[y * w + x] = max(-40, min(40, o[y * w + x] - m))
                }
            }
            self.w = w; self.h = h; v = d
        }
    }

    /// Hvor godt de passer (-1…1), når filmen ligger i `box`
    private static func match(_ a: Plane, _ b: Plane, _ box: Box, step: Int) -> Double {
        let kx = Double(b.w) / (box.w * Double(a.w)), ky = Double(b.h) / (box.h * Double(a.h))
        let ox = -box.x * Double(a.w) * kx + 0.5 * kx - 0.5, oy = -box.y * Double(a.h) * ky + 0.5 * ky - 0.5
        var n = 0, all = 0
        var sa: Float = 0, sb: Float = 0, aa: Float = 0, bb: Float = 0, ab: Float = 0
        a.v.withUnsafeBufferPointer { p in
            b.v.withUnsafeBufferPointer { q in
                for y in stride(from: 0, to: a.h, by: step) {
                    let fy = Double(y) * ky + oy, y0 = Int(fy.rounded(.down)), ty = Float(fy - Double(y0))
                    all += (a.w + step - 1) / step
                    if y0 < 0 || y0 + 1 >= b.h { continue }
                    for x in stride(from: 0, to: a.w, by: step) {
                        let fx = Double(x) * kx + ox, x0 = Int(fx.rounded(.down))
                        if x0 < 0 || x0 + 1 >= b.w { continue }
                        let tx = Float(fx - Double(x0)), i = y0 * b.w + x0
                        let u = p[y * a.w + x]
                        let v = (q[i] * (1 - tx) + q[i + 1] * tx) * (1 - ty) + (q[i + b.w] * (1 - tx) + q[i + b.w + 1] * tx) * ty
                        sa += u; sb += v; aa += u * u; bb += v * v; ab += u * v; n += 1
                    }
                }
            }
        }
        guard n * 2 > all else { return -1 }
        let m = Float(n), va = aa - sa * sa / m, vb = bb - sb * sb / m
        guard va > m, vb > m else { return -1 }
        return Double((ab - sa * sb / m) / (va * vb).squareRoot())
    }
}
