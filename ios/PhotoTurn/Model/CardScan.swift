// Led efter kortet over hele billedet: alle pladser, størrelser og små hældninger prøves mod de 52 kort i et groft
// gitter. Finder også kortet, når hånden dækker en kant, eller når kortet er lige så lyst som himlen bagved (dér
// finder `CardMatch.lineQuads` og `CardFinder` ingen firkant). Buddene gives videre til `CardMatch.locate(extra:)`.
import Foundation

enum CardScan {
    static func find(_ img: RGBA8, library: CardMatch.Library, limit: Int = 8) -> [[P2]] {
        let p = CardMatch.plane(img, maxSide: 300)
        let gw = 11, gh = 15
        let ts = library.templates(gw: gw, gh: gh).map { t -> [Float] in
            // én vektor pr. kort: lys + 2 × rødt, centreret og med længde 1
            norm(t.L, t.R)
        }
        let W = Double(p.w), H = Double(p.h)
        var jobs: [(c: P2, h: Double, a: Double)] = []
        var h = 0.2 * H
        while h < 0.75 * H && h * 0.716 < W {
            let st = h * 0.075
            for a in stride(from: -0.36, through: 0.361, by: 0.12) {
                var y = h * 0.5
                while y <= H - h * 0.45 {
                    var x = h * 0.36
                    while x <= W - h * 0.33 { jobs.append((P2(x, y), h, a)); x += st }
                    y += st
                }
            }
            h *= 1.12
        }
        // summerede tal pr. gitterfelt er for tunge ved hældning; felterne prøves i 4 punkter
        let off = [(0.3, 0.3), (0.7, 0.3), (0.3, 0.7), (0.7, 0.7)]
        var found: [(s: Float, i: Int)] = []
        let lock = NSLock()
        let chunk = 400
        DispatchQueue.concurrentPerform(iterations: (jobs.count + chunk - 1) / chunk) { k in
            var mine: [(s: Float, i: Int)] = []
            var L = [Float](repeating: 0, count: gw * gh), R = L
            for i in (k * chunk)..<min(jobs.count, (k + 1) * chunk) {
                let j = jobs[i], ca = cos(j.a) * j.h, sa = sin(j.a) * j.h
                for y in 0..<gh {
                    for x in 0..<gw {
                        var l: Float = 0, r: Float = 0
                        for o in off {
                            let u = ((Double(x) + o.0) / Double(gw) - 0.5) * 0.716, v = (Double(y) + o.1) / Double(gh) - 0.5
                            let px = max(0, min(p.w - 1, Int(j.c.x + u * ca - v * sa))), py = max(0, min(p.h - 1, Int(j.c.y + u * sa + v * ca)))
                            l += p.L[py * p.w + px]; r += p.R[py * p.w + px]
                        }
                        L[y * gw + x] = l / 4; R[y * gw + x] = r / 4
                    }
                }
                let v = norm(L, R)
                guard !v.isEmpty else { continue }
                var best: Float = 0
                for t in ts where !t.isEmpty {
                    var s: Float = 0
                    for q in 0..<v.count { s += v[q] * t[q] }
                    best = max(best, s)
                }
                if best > 0.35 { mine.append((best, i)) }
            }
            mine.sort { $0.s > $1.s }
            lock.lock(); found += mine.prefix(12); lock.unlock()
        }
        found.sort { $0.s > $1.s }
        var out: [(q: [P2], c: P2, h: Double)] = []
        for f in found {
            let j = jobs[f.i]
            if out.contains(where: { ($0.c - j.c).length < 0.12 * j.h && abs($0.h - j.h) < 0.12 * j.h }) { continue }
            let ca = cos(j.a) * j.h, sa = sin(j.a) * j.h
            let q = [(-0.358, -0.5), (0.358, -0.5), (0.358, 0.5), (-0.358, 0.5)].map { (u, v) in
                P2((j.c.x + u * ca - v * sa) * p.scale, (j.c.y + u * sa + v * ca) * p.scale)
            }
            out.append((q, j.c, j.h))
            if out.count >= limit { break }
        }
        return out.map(\.q)
    }

    private static func norm(_ L: [Float], _ R: [Float]) -> [Float] {
        let n = Float(L.count)
        let ml = L.reduce(0, +) / n, mr = R.reduce(0, +) / n
        var v = L.map { $0 - ml } + R.map { ($0 - mr) * 2 }
        let s = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard s > 0.35 else { return [] }        // en helt ensfarvet flade er ikke et kort
        for i in v.indices { v[i] /= s }
        return v
    }
}
