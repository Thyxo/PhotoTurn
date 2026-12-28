// Følger kortets forside gennem et klip, hvor kortet vendes. Klippet er optaget én gang med et almindeligt kort;
// når hjørnerne kendes i hvert billede, kan `CardSwap` lægge et hvilket som helst andet kort på.
//
// 1) `anchor`: kortet findes og genkendes i et af de sidste billeder (det ligger stille med forsiden frem).
// 2) `track`: derfra følges det billede for billede, forlæns og baglæns ind i vendingen, som en stiv plade i rummet
//    (drejning + plads). Et billede kan dreje kortet op til ca. 60° fra det forrige, så flere drejninger prøves.
// 3) `polish`: hjørnerne findes præcist i fuld opløsning. 4) `smooth`: rystelser i målingen fjernes, hvor kortet er roligt.
// Ren Swift, testet på Linux med syntetiske klip (scripts/flip-demo.py).
import Foundation

/// Kortets stilling i rummet. Kortet er 0,716 × 1 med midten i origo; kameraet ser langs +z.
struct CardPose {
    var r: [Double]        // 3×3, række for række
    var t: (x: Double, y: Double, z: Double)

    static func rot(_ ax: Double, _ ay: Double, _ az: Double) -> [Double] {
        let (cx, sx, cy, sy, cz, sz) = (cos(ax), sin(ax), cos(ay), sin(ay), cos(az), sin(az))
        return mul(mul([1, 0, 0, 0, cx, -sx, 0, sx, cx], [cy, 0, sy, 0, 1, 0, -sy, 0, cy]), [cz, -sz, 0, sz, cz, 0, 0, 0, 1])
    }

    static func mul(_ a: [Double], _ b: [Double]) -> [Double] {
        var o = [Double](repeating: 0, count: 9)
        for i in 0..<3 { for j in 0..<3 { o[i * 3 + j] = a[i * 3] * b[j] + a[i * 3 + 1] * b[3 + j] + a[i * 3 + 2] * b[6 + j] } }
        return o
    }

    /// Drejet om kortets egne akser og flyttet (x, y i kort-højder; z som faktor)
    func moved(_ ax: Double, _ ay: Double, _ az: Double, _ dx: Double = 0, _ dy: Double = 0, _ fz: Double = 1) -> CardPose {
        CardPose(r: Self.mul(r, Self.rot(ax, ay, az)), t: ((t.x + dx) * fz, (t.y + dy) * fz, t.z * fz))
    }

    /// Den lille drejning (om kortets akser), der fører `self` over i `b`
    func delta(to b: CardPose) -> (x: Double, y: Double, z: Double) {
        let rt = [r[0], r[3], r[6], r[1], r[4], r[7], r[2], r[5], r[8]]
        let d = Self.mul(rt, b.r)
        let c = max(-1, min(1, (d[0] + d[4] + d[8] - 1) / 2)), a = acos(c)
        let k = a < 1e-6 ? 0.5 : a / (2 * sin(a))
        return ((d[7] - d[5]) * k, (d[2] - d[6]) * k, (d[3] - d[1]) * k)
    }
}

struct FlipCamera {
    let f: Double, cx: Double, cy: Double
    /// iPhones hovedkamera i video/Live Photo: brændvidde ≈ 0,85 × den lange led
    init(w: Int, h: Int) { f = 0.85 * Double(max(w, h)); cx = Double(w) / 2; cy = Double(h) / 2 }

    func quad(_ p: CardPose) -> [P2]? {
        let hw = 0.358, hh = 0.5
        var o: [P2] = []
        for (x, y) in [(-hw, -hh), (hw, -hh), (hw, hh), (-hw, hh)] {
            let X = p.r[0] * x + p.r[1] * y + p.t.x, Y = p.r[3] * x + p.r[4] * y + p.t.y, Z = p.r[6] * x + p.r[7] * y + p.t.z
            guard Z > 0.05 else { return nil }
            o.append(P2(cx + f * X / Z, cy + f * Y / Z))
        }
        return o
    }

    func pose(_ q: [P2]) -> CardPose? {
        let hw = 0.358, hh = 0.5
        guard let h = Homography.map([P2(-hw, -hh), P2(hw, -hh), P2(hw, hh), P2(-hw, hh)],
                                     q.map { P2(($0.x - cx) / f, ($0.y - cy) / f) }) else { return nil }
        var a = [h.m[0], h.m[3], h.m[6]], b = [h.m[1], h.m[4], h.m[7]]
        let la = Self.len(a), lb = Self.len(b)
        guard la > 1e-9, lb > 1e-9 else { return nil }
        let l = (la + lb) / 2
        a = a.map { $0 / la }; b = b.map { $0 / lb }
        // gør dem vinkelrette (lige meget på hver)
        let e = (a[0] * b[0] + a[1] * b[1] + a[2] * b[2]) / 2
        let a2 = (0..<3).map { a[$0] - e * b[$0] }, b2 = (0..<3).map { b[$0] - e * a[$0] }
        let na = Self.len(a2)
        a = a2.map { $0 / na }
        let d = a[0] * b2[0] + a[1] * b2[1] + a[2] * b2[2]
        b = (0..<3).map { b2[$0] - d * a[$0] }
        let nb = Self.len(b)
        b = b.map { $0 / nb }
        let c = [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
        return CardPose(r: [a[0], b[0], c[0], a[1], b[1], c[1], a[2], b[2], c[2]], t: (h.m[2] / l, h.m[5] / l, h.m[8] / l))
    }

    private static func len(_ v: [Double]) -> Double { (v[0] * v[0] + v[1] * v[1] + v[2] * v[2]).squareRoot() }
}

enum FlipTrack {
    nonisolated(unsafe) static var debug = false

    struct Anchor {
        let frame: Int
        let quad: [P2]          // øverste venstre af kortet, som det ses, først
        let art: RGBA8          // skabelonen: det genkendte kort eller kortet klippet ud af billedet
        let name: String?       // nil = ukendt kort (andet mærke, blankt)
        let score: Double
    }

    struct Face {
        let frame: Int
        var quad: [P2]
        var score: Double
    }

    /// Fortegn og størrelse: forsiden skal vende mod kameraet, og kortet må ikke være en streg
    static func usable(_ q: [P2]) -> Bool {
        var a = 0.0
        for i in 0..<4 { let j = (i + 1) % 4; a += q[i].x * q[j].y - q[j].x * q[i].y }
        let h = max((q[3] - q[0]).length, (q[2] - q[1]).length), w = max((q[1] - q[0]).length, (q[2] - q[3]).length)
        return a > 0 && a / 2 > 0.035 * max(h, w) * max(h, w) && max(h, w) > 40
    }

    // MARK: 1) Find kortet

    /// Prøv ét billede. Kan kortet ikke genkendes, bruges det tydeligste kort-formede område (`loose`).
    static func anchor(_ img: RGBA8, frame: Int, library: CardMatch.Library, loose: Bool = false) -> Anchor? {
        if let m = CardMatch.locate(img, extra: CardScan.find(img, library: library), library: library) {
            // skabelonen vendes, så den passer til firkanten, som den ses (øverst = op)
            let art = m.rot ? turned(library.arts[m.index].art) : library.arts[m.index].art
            return Anchor(frame: frame, quad: m.quad, art: art, name: m.name, score: m.score)
        }
        guard loose, let c = CardFinder.find(img).first, c.score > 0.08 else { return nil }
        return cut(img, frame: frame, quad: c.quad, score: c.score * 0.5)
    }

    /// Kortet klippet ud af billedet som skabelon (ukendt kort eller hjørner sat i hånden)
    static func cut(_ img: RGBA8, frame: Int, quad: [P2], score: Double) -> Anchor? {
        let cw = 240, ch = 335
        guard let h = Homography.map([P2(0, 0), P2(Double(cw), 0), P2(Double(cw), Double(ch)), P2(0, Double(ch))], quad) else { return nil }
        let lin = CardSwap.rectify(img, h, cw, ch)
        var o = RGBA8(w: cw, h: ch)
        for i in 0..<(cw * ch) {
            for c in 0..<3 { o.px[i * 4 + c] = SRGB.encode(lin[i * 3 + c]) }
            o.px[i * 4 + 3] = 255
        }
        return Anchor(frame: frame, quad: quad, art: o, name: nil, score: score)
    }

    static func turned(_ a: RGBA8) -> RGBA8 {
        var o = a
        let n = a.w * a.h
        for i in 0..<n { for c in 0..<4 { o.px[i * 4 + c] = a.px[(n - 1 - i) * 4 + c] } }
        return o
    }

    // MARK: 2) Følg det

    /// Vægte: 0 hvor noget dækker kortet (fingre). En celle tæller med, hvis dens lys findes i skabelonen lige omkring
    /// den: et tryk, der ligger lidt skævt, er netop det, der skal trække kortet på plads, og må ikke smides væk.
    static func covered(_ t: CardMatch.Template, _ s: (L: [Float], R: [Float], ok: [Bool])) -> [Float] {
        let gw = t.gw, gh = t.gh, r = max(1, gw / 20)
        // papir og sort i billedet
        var v: [Float] = []
        for i in 0..<(gw * gh) where t.valid[i] && s.ok[i] { v.append(s.L[i]) }
        guard v.count > 50 else { return [Float](repeating: 1, count: gw * gh) }
        v.sort()
        var tv: [Float] = []
        for i in 0..<(gw * gh) where t.valid[i] && s.ok[i] { tv.append(t.L[i]) }
        tv.sort()
        let hi = v[v.count * 7 / 10], lo = v[v.count / 100], thi = tv[tv.count * 7 / 10], tlo = tv[tv.count / 100]
        let ga = (hi - lo) / max(0.05, thi - tlo), gb = hi - ga * thi
        let cut = max(0.05, 0.3 * (hi - lo))
        var w = [Float](repeating: 1, count: gw * gh)
        for y in 0..<gh {
            for x in 0..<gw {
                var a: Float = 9, b: Float = -9, ra: Float = 0
                for yy in max(0, y - r)...min(gh - 1, y + r) {
                    for xx in max(0, x - r)...min(gw - 1, x + r) {
                        let l = t.L[yy * gw + xx]
                        a = min(a, l); b = max(b, l); ra = max(ra, t.R[yy * gw + xx])
                    }
                }
                let i = y * gw + x
                if s.L[i] < ga * a + gb - cut || s.L[i] > ga * b + gb + cut || s.R[i] > ra + 0.18 { w[i] = 0 }
            }
        }
        return w
    }

    /// Hvor godt passer stillingen? (tryk + kortets kanter)
    private static func fit(_ p: CardMatch.Plane, _ q: [P2], _ t: CardMatch.Template, _ w: [Float]?) -> Double {
        guard usable(q), let s = CardMatch.sample(p, quad: q, gw: t.gw, gh: t.gh) else { return -1 }
        // er det meste "dækket", er det ikke forsiden (fx kortets bagside)
        if let w {
            var n: Float = 0, k: Float = 0
            for i in 0..<w.count where t.valid[i] { n += 1; k += w[i] }
            if k < 0.6 * n { return -1 }
        }
        return CardMatch.ncc(t, s, weights: w) + 0.5 * CardMatch.edgeFit(p, quad: q)
    }

    /// Flyt og drej pladen, til den passer bedst. Giver stillingen og `fit` uden vægte.
    static func refine(_ p: CardMatch.Plane, _ pose: CardPose, cam: FlipCamera, template t: CardMatch.Template,
                       step s0: Double = 1, minPx: Double = 0.25) -> (pose: CardPose, score: Double) {
        guard let q0 = cam.quad(pose), let smp = CardMatch.sample(p, quad: q0, gw: t.gw, gh: t.gh) else { return (pose, -1) }
        var best = pose, w = covered(t, smp)
        var bs = fit(p, q0, t, w)
        let px = cam.f / max(0.05, pose.t.z)            // kortets højde i pixels
        var step = s0
        var rounds = 0
        while step * 0.04 * px > minPx * p.scale && rounds < 40 {
            rounds += 1
            var better = false
            let m = 0.04 * step, a = 0.12 * step
            for (ax, ay, az, dx, dy, fz) in [(0, 0, 0, m, 0, 1), (0, 0, 0, -m, 0, 1), (0, 0, 0, 0, m, 1), (0, 0, 0, 0, -m, 1),
                                             (0, a, 0, 0, 0, 1), (0, -a, 0, 0, 0, 1), (a, 0, 0, 0, 0, 1), (-a, 0, 0, 0, 0, 1),
                                             (0, 0, a / 3, 0, 0, 1), (0, 0, -a / 3, 0, 0, 1),
                                             (0, 0, 0, 0, 0, 1 + m), (0, 0, 0, 0, 0, 1 - m)] as [(Double, Double, Double, Double, Double, Double)] {
                let c = best.moved(ax, ay, az, dx, dy, fz)
                guard let q = cam.quad(c) else { continue }
                let s = fit(p, q, t, w)
                if s > bs + 1e-5 { bs = s; best = c; better = true }
            }
            if !better {
                step *= 0.5
                if let q = cam.quad(best), let smp = CardMatch.sample(p, quad: q, gw: t.gw, gh: t.gh) {
                    w = covered(t, smp)
                    bs = fit(p, q, t, w)
                }
            }
        }
        guard let q = cam.quad(best) else { return (best, -1) }
        return (best, fit(p, q, t, w))
    }

    /// Følg kortet fra `anchor` i begge retninger. `planes[i]` = klippets billede i (lille udgave).
    static func track(planes: [CardMatch.Plane], cam: FlipCamera, anchor a: Anchor) -> [Int: CardPose] {
        guard planes.indices.contains(a.frame), let p0 = cam.pose(a.quad) else { return [:] }
        let small = CardMatch.template("", a.art, gw: 24, gh: 34)
        let start = refine(planes[a.frame], p0, cam: cam, template: small, step: 0.4)
        var out = [a.frame: start.pose]
        for dir in [1, -1] {
            var prev = start.pose, vel = (x: 0.0, y: 0.0, z: 0.0), move = (0.0, 0.0)
            var good = start.score
            var i = a.frame + dir
            while planes.indices.contains(i) {
                let pl = planes[i]
                // først: samme fart som sidst, og stille
                var best: (pose: CardPose, score: Double) = (prev, -1)
                for p in [prev.moved(vel.x, vel.y, vel.z, move.0, move.1), prev] {
                    let r = refine(pl, p, cam: cam, template: small, step: 0.6)
                    if r.score > best.score { best = r }
                }
                if best.score < 0.93 * good {
                    // kortet drejer: prøv mange drejninger om begge akser, og finjustér de bedste
                    var cands: [(CardPose, Double)] = []
                    for k in stride(from: -1.3, through: 1.3, by: 0.13) {
                        for (ax, ay) in abs(k) < 0.01 ? [(0.0, 0.0)] : [(0, k), (k, 0)] {
                            for dx in [-0.08, 0, 0.08] {
                                let c = prev.moved(ax, ay, 0, dx, 0)
                                if let q = cam.quad(c) { cands.append((c, fit(pl, q, small, nil))) }
                            }
                        }
                    }
                    cands.sort { $0.1 > $1.1 }
                    for c in cands.prefix(4) {
                        let r = refine(pl, c.0, cam: cam, template: small)
                        if r.score > best.score { best = r }
                    }
                }
                if debug, let q = cam.quad(best.pose) {
                    print("  billede \(i)", String(format: "%.3f b %.0f", best.score, (q[1] - q[0]).length))
                }
                guard best.score > 0.62 else { break }
                let d = prev.delta(to: best.pose)
                vel = (max(-1, min(1, d.x)), max(-1, min(1, d.y)), max(-1, min(1, d.z)))
                move = (best.pose.t.x / best.pose.t.z * prev.t.z - prev.t.x, best.pose.t.y / best.pose.t.z * prev.t.z - prev.t.y)
                prev = best.pose
                good = max(good * 0.97, best.score)
                out[i] = best.pose
                i += dir
            }
        }
        return out
    }

    // MARK: 3) Præcise hjørner

    /// Hjørnerne i fuld opløsning
    static func polish(_ img: RGBA8, frame: Int, pose: CardPose, cam: FlipCamera, anchor a: Anchor) -> Face? {
        let fine = CardMatch.plane(img, maxSide: 1000)
        let t = CardMatch.template("", a.art, gw: 45, gh: 63)
        let r = refine(fine, pose, cam: cam, template: t, step: 0.3, minPx: 0.12)
        guard var q = cam.quad(r.pose), usable(q) else { return nil }
        let wide = (q[1] - q[0]).length / max(1, (q[3] - q[0]).length)
        if wide > 0.4 && wide < 1.6 {
            // hjørnerne hver for sig (linsens fejl, et bøjet kort)
            q = corners(fine, q, t)
        }
        return Face(frame: frame, quad: q, score: r.score)
    }

    /// Finjustér de fire hjørner hver for sig (højst 1,5 % af kortet)
    private static func corners(_ p: CardMatch.Plane, _ q0: [P2], _ t: CardMatch.Template) -> [P2] {
        guard let s = CardMatch.sample(p, quad: q0, gw: t.gw, gh: t.gh) else { return q0 }
        let w = covered(t, s)
        var q = q0, best = fit(p, q, t, w)
        let lim = 0.015 * (q0[3] - q0[0]).length
        var step = p.scale * 1.0
        while step > p.scale * 0.1 {
            var better = false
            for k in 0..<8 {
                for d in [step, -step] {
                    var qq = q
                    if k % 2 == 0 { qq[k / 2].x += d } else { qq[k / 2].y += d }
                    guard (qq[k / 2] - q0[k / 2]).length <= lim else { continue }
                    let sc = fit(p, qq, t, w)
                    if sc > best + 1e-5 { best = sc; q = qq; better = true }
                }
            }
            if !better { step *= 0.5 }
        }
        return q
    }

    // MARK: 4) Udglat

    /// Rystelser i målingen udjævnes over naboerne, men kun så langt som kortet står næsten stille
    static func smooth(_ f: [Face]) -> [Face] {
        var o = f
        for i in f.indices {
            var sum = f[i].quad, n = 1.0
            let side = max(1, (f[i].quad[3] - f[i].quad[0]).length)
            for d in [-1, 1] {
                for k in 1...3 {
                    let j = i + d * k
                    guard f.indices.contains(j), abs(f[j].frame - f[i].frame) == k else { break }
                    let m = zip(f[j].quad, f[i].quad).map { ($0 - $1).length }.max() ?? 99
                    if m > side * 0.012 * Double(k) { break }
                    // parvis (samme afstand til begge sider), så en jævn bevægelse ikke forsinkes
                    let jj = i - d * k
                    guard f.indices.contains(jj) else { break }
                    let w = exp(-Double(k * k) / 4)
                    for c in 0..<4 { sum[c] = sum[c] + f[j].quad[c] * w }
                    n += w
                }
            }
            o[i].quad = sum.map { $0 * (1 / n) }
        }
        return o
    }
}
