// Hurtig test af den rene logik (kører i CI før buildet):
// swiftc ios/PhotoTurn/Model/*.swift ios/Tests/main.swift -o /tmp/t && /tmp/t
import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FEJL:", msg) } else { print("ok:", msg) } }

// 1. Kort-parseren
let cases: [(String, String?)] = [
    ("KH", "KH"), ("kh", "KH"), ("10d", "10D"), ("10♦", "10D"), ("♦10", "10D"), ("as", "AS"), ("1C", "AC"),
    ("Q♠️", "QS"), ("hjerter dame", "QH"), ("Dame hjerter", "QH"), ("klør konge", "KC"), ("kløver 7", "7C"),
    ("ruder es", "AD"), ("spar knægt", "JS"), ("queen of hearts", "QH"), ("Ace of Spades", "AS"), ("seven of clubs", "7C"),
    ("ruder ti", "10D"), ("K h", "KH"), ("hjerter", nil), ("konge", nil), ("", nil), ("hej", nil), ("14s", nil),
]
for (s, want) in cases {
    check(Card.parse(s)?.code == want, "parse \"\(s)\" → \(want ?? "nil") (fik \(Card.parse(s)?.code ?? "nil"))")
}
check(Card.all.count == 52 && Set(Card.all.map(\.code)).count == 52, "52 forskellige kort")
for c in Card.all { check(Card.parse(c.code) == c && Card.parse(c.label) == c && Card.parse(c.danishName) == c, "tur/retur \(c.code)") }

// 2. Firkanten
let W = 4000.0, H = 3000.0
let q = Quad(tl: P2(0.4, 0.3), tr: P2(0.5, 0.3), br: P2(0.5, 0.48), bl: P2(0.4, 0.48))
check(abs(q.aspect(w: W, h: H) - (400.0 / 540.0)) < 0.001, "format i pixels")
check(Quad.sorted([q.br, q.tl, q.bl, q.tr]) == q, "sortering af hjørner")
let side = Quad(tl: P2(0.3, 0.4), tr: P2(0.5, 0.4), br: P2(0.5, 0.5), bl: P2(0.3, 0.5))   // liggende kort
let up = side.portrait(w: W, h: H)
let s2 = up.sides(w: W, h: H)
check(s2.height > s2.width, "liggende kort drejes op på højkant")
check(q.rotated(4) == q && q.rotated(1).rotated(3) == q, "drejning går i ring")
let big = q.expanded(0.1, w: W, h: H)
check(abs(big.area(w: W, h: H) / q.area(w: W, h: H) - 1.21) < 0.001, "udvidelse 10 % = 21 % større areal")
check(q.contains(q.center) && !q.contains(P2(0.1, 0.1)), "punkt inde/ude")
check(q.cardScore(w: W, h: H, confidence: 1) > 0.8, "kort-lignende firkant får høj score")
let screen = Quad(tl: P2(0, 0), tr: P2(1, 0), br: P2(1, 1), bl: P2(0, 1))
check(screen.cardScore(w: W, h: H, confidence: 1) < 0.1, "hele billedet er ikke et kort")
let c = Quad.centered(imageW: W, imageH: H)
check(abs(c.aspect(w: W, h: H) - 0.716) < 0.01 && c.sides(w: W, h: H).height > c.sides(w: W, h: H).width, "standardkort i midten står på højkant")

// 3. Kortskiftet (CardSwap) på et kunstigt foto
do {
    // perspektiv frem og tilbage
    let sq = [P2(0, 0), P2(1, 0), P2(1, 1), P2(0, 1)]
    let qd = [P2(10, 20), P2(110, 25), P2(105, 160), P2(12, 150)]
    let hm = Homography.map(sq, qd)!
    check((hm.apply(P2(1, 1)) - qd[2]).length < 1e-6, "perspektiv rammer hjørnet")
    check((hm.inverse!.apply(hm.apply(P2(0.3, 0.7))) - P2(0.3, 0.7)).length < 1e-6, "perspektiv frem og tilbage")

    // mørk baggrund, hvidt kort (lyst til venstre, mørkere til højre), rød rude i midten,
    // en "finger" (hudfarvet) der dækker kortets nederste højre hjørne
    let W = 400, H = 500
    var img = RGBA8(w: W, h: H)
    let (x0, y0, cw, ch) = (100, 80, 215, 300)   // kortet: 215 × 300 ≈ 0,716
    for y in 0..<H {
        for x in 0..<W {
            var c: (Int, Int, Int) = (40, 35, 30)
            let inCard = x >= x0 && x < x0 + cw && y >= y0 && y < y0 + ch
            if inCard {
                let shade = 235 - (x - x0) * 50 / cw
                c = (shade, shade, shade - 10)
                let dx = abs(x - (x0 + cw / 2)), dy = abs(y - (y0 + ch / 2))
                if dx * 3 / 2 + dy < 40 { c = (200, 30, 40) }
            }
            let fx = x - (x0 + cw), fy = y - (y0 + ch)
            if fx * fx + fy * fy < 60 * 60 { c = (215, 160, 135) }
            let o = (y * W + x) * 4
            img.px[o] = UInt8(c.0); img.px[o + 1] = UInt8(c.1); img.px[o + 2] = UInt8(c.2); img.px[o + 3] = 255
        }
    }
    // hjørnerne lidt skævt, som Vision kunne finde dem
    let guess = [P2(104, 86), P2(311, 78), P2(318, 377), P2(98, 384)]
    let sw = CardSwap(image: img, quad: guess)!
    let truth = [P2(100, 80), P2(315, 80), P2(315, 380), P2(100, 380)]
    let err = zip(sw.quad, truth).map { ($0 - $1).length }.max()!
    check(sw.refined && err < 2, "kanterne findes præcist (fejl \(err) px)")
    check(sw.whiteFraction > 0.6, "det gamle kort er en forside (\(sw.whiteFraction))")
    check(sw.fingerPixels > 500, "fingeren over hjørnet findes (\(sw.fingerPixels) px)")
    check(sw.redInk != nil, "det røde tryk måles")
    // nyt kort: hvidt med en sort firkant midt på
    var art = RGBA8(w: 179, h: 250)
    for y in 0..<250 { for x in 0..<179 {
        let o = (y * 179 + x) * 4
        let black = abs(x - 89) < 30 && abs(y - 125) < 30
        let v: UInt8 = black ? 26 : 255
        art.px[o] = v; art.px[o + 1] = v; art.px[o + 2] = v; art.px[o + 3] = 255
    }}
    let o = sw.render(art: art)
    func at(_ x: Int, _ y: Int) -> (r: Int, a: Int) {
        let i = ((y - sw.box.y) * o.w + x - sw.box.x) * 4
        return (Int(o.px[i]), Int(o.px[i + 3]))
    }
    let mid = at(x0 + cw / 2, y0 + ch / 2)
    check(mid.a > 240 && mid.r < 80, "midten bliver det nye korts sorte (\(mid))")
    let side = at(x0 + 30, y0 + ch / 2)
    check(side.a > 240 && abs(side.r - 230) < 12, "papiret beholder lyset (\(side.r))")
    let finger = at(x0 + cw - 15, y0 + ch - 15)
    check(finger.a < 20, "fingeren bliver liggende (alfa \(finger.a))")

    // kortet findes uden Vision, og en firkant om den røde rude taber til kortet
    let found = CardFinder.find(img)
    let ferr = found.first.map { f in zip(f.quad, truth).map { ($0 - $1).length }.max()! } ?? 999
    check(ferr < 8, "kortet findes i fotoet (fejl \(Int(ferr)) px)")
    let pip = [P2(170, 195), P2(245, 195), P2(245, 265), P2(170, 265)]
    let ranked = CardFinder.rank([(pip, CardFinder.score(img, quad: pip)), (truth, CardFinder.score(img, quad: truth))])
    check(ranked.count == 1 && ranked[0].quad == truth, "en pip inde i kortet vælges aldrig")
}

// 3b. Ny metode (CardMatch): kortet er mørkere end baggrunden (modlys) og skråt; det gamle kort genkendes
do {
    func makeArt(_ f: (Double, Double) -> (Int, Int, Int)) -> RGBA8 {
        var a = RGBA8(w: 180, h: 251)
        for y in 0..<251 { for x in 0..<180 {
            let c = f((Double(x) + 0.5) / 180, (Double(y) + 0.5) / 251)
            let o = (y * 180 + x) * 4
            a.px[o] = UInt8(c.0); a.px[o + 1] = UInt8(c.1); a.px[o + 2] = UInt8(c.2); a.px[o + 3] = 255
        }}
        return a
    }
    let white = (255, 255, 255)
    let diamond = makeArt { u, v in abs(u - 0.5) * 1.4 + abs(v - 0.5) < 0.2 ? (200, 20, 30) : white }
    let corners = makeArt { u, v in
        ((u > 0.08 && u < 0.2 && v > 0.06 && v < 0.2) || (u > 0.8 && u < 0.92 && v > 0.8 && v < 0.94)) ? (20, 20, 20) : white }
    let topPip = makeArt { u, v in (u - 0.5) * (u - 0.5) + (v - 0.3) * (v - 0.3) < 0.012 ? (200, 20, 30) : white }
    let lib = CardMatch.Library(arts: [("1D", diamond), ("2S", corners), ("3H", topPip)])
    let truth = [P2(120, 90), P2(330, 104), P2(318, 398), P2(108, 386)]
    let rc = [P2(0, 0), P2(1, 0), P2(1, 1), P2(0, 1)]
    let toCard = Homography.map(truth, rc)!
    let W = 450, H = 500
    var img = RGBA8(w: W, h: H)
    for y in 0..<H { for x in 0..<W {
        var c = (225, 228, 232)          // lyst loft bag kortet
        let uv = toCard.apply(P2(Double(x) + 0.5, Double(y) + 0.5))
        if uv.x >= 0, uv.x < 1, uv.y >= 0, uv.y < 1 {
            let k = (min(250, Int(uv.y * 251)) * 180 + min(179, Int(uv.x * 180))) * 4
            // kortet i skygge: papiret ≈ 150
            c = (Int(corners.px[k]) * 150 / 255, Int(corners.px[k + 1]) * 150 / 255, Int(corners.px[k + 2]) * 145 / 255)
        }
        let o = (y * W + x) * 4
        img.px[o] = UInt8(c.0); img.px[o + 1] = UInt8(c.1); img.px[o + 2] = UInt8(c.2); img.px[o + 3] = 255
    }}
    let r = CardMatch.locate(img, library: lib)
    check(r?.name == "2S", "det gamle kort genkendes (\(r?.name ?? "intet"), \(r?.score ?? 0))")
    let merr = r.map { m in zip(m.quad, truth).map { ($0 - $1).length }.max()! } ?? 999
    check(merr < 3, "hjørnerne passer (fejl \(String(format: "%.1f", merr)) px)")
    // et foto uden kort: intet findes
    var empty = RGBA8(w: 300, h: 300)
    for i in 0..<(300 * 300) { empty.px[i * 4] = 120; empty.px[i * 4 + 1] = 130; empty.px[i * 4 + 2] = 140; empty.px[i * 4 + 3] = 255 }
    check(CardMatch.locate(empty, library: lib) == nil, "intet kort = intet resultat")
    // kendt tryk: kun hvor kortet har tryk
    let ink = CardSwap.inkOf(corners, rot: false, cw: 179, ch: 250, m: 12)
    let rw = 179 + 24
    check(ink[(12 + 30) * rw + 12 + 25] && !ink[(12 + 125) * rw + 12 + 90], "det gamle tryk kendes fra skabelonen")
}

// 3c. Falsk hjemmeskærm: kort-input og analyse af screenshots
do {
    // syntetiske screenshots: sort baggrund, 4 × 6 ikoner (forskellige pr. side), prikker og dock
    let W = 590, H = 1278
    let cols = [29, 168, 309, 448], rows = [122, 262, 401, 541, 680, 820], icon = 112
    func shot(_ page: Int) -> RGBA8 {
        var img = RGBA8(w: W, h: H)
        for i in 0..<(W * H) { img.px[i * 4 + 3] = 255 }
        func fill(_ x0: Int, _ y0: Int, _ w: Int, _ h: Int, _ c: (UInt8, UInt8, UInt8)) {
            for y in y0..<(y0 + h) { for x in x0..<(x0 + w) {
                let o = (y * W + x) * 4; img.px[o] = c.0; img.px[o + 1] = c.1; img.px[o + 2] = c.2
            } }
        }
        for (r, y) in rows.enumerated() { for (c, x) in cols.enumerated() where !(page == 2 && r == 5 && c > 1) {
            fill(x, y, icon, icon, (UInt8(40 + 30 * r), UInt8(60 + 40 * c), UInt8(90 + 50 * page)))
            fill(x + 20, y + icon + 8, icon - 40, 10, (220, 220, 220))   // navnet
        } }
        for d in 0..<3 { fill(W / 2 - 30 + d * 24, 1020, 10, 10, d == page ? (255, 255, 255) : (110, 110, 110)) }   // prikker
        fill(20, 1080, W - 40, 150, (60, 60, 64))   // dock
        fill(20, 10, 80, 22, (255, 255, 255))         // statuslinje
        return img
    }
    if let r = try? HomeAnalyzer.analyze([shot(0), shot(1), shot(2)]) {
        let g = r.geo
        check(g.cols.count == 4 && zip(g.cols, cols).allSatisfy { abs($0 - Double($1)) <= 3 }, "hjemmeskærm: kolonner \(g.cols)")
        check(g.rows.count == 6 && zip(g.rows, rows).allSatisfy { abs($0 - Double($1)) <= 3 }, "hjemmeskærm: rækker \(g.rows)")
        check(abs(g.icon - Double(icon)) <= 3 && g.bg == "#000000", "hjemmeskærm: ikon \(g.icon), baggrund \(g.bg)")
        check(g.dotsTop > 960 && g.dotsTop < 1020, "hjemmeskærm: prikkerne \(g.dotsTop)")
        check(g.occupied[2][5] == "1100" && g.occupied[0][5] == "1111", "hjemmeskærm: felter med ikoner")
        check(g.occupancy(shot(2)) == g.occupied[2] && g.occupancy(shot(0)) == g.occupied[0], "hjemmeskærm: felter målt på en udskiftet side")
        var sw = g
        sw.notes = .init(page: 2, row: 5, col: 1)
        sw.swapPages(0, 2)
        check(sw.occupied[0] == g.occupied[2] && sw.notes == nil, "hjemmeskærm: sider byttes, Fotos-ikonet vælges igen")
        // kort-input: værdi på side 1 (de 4 nederste rækker, kolonne 2-4), K under ikonerne, kulør på side 2
        let mid = { (r: Int, c: Int) in (Double(cols[c] + icon / 2), Double(rows[r] + icon / 2)) }
        let (x1, y1) = mid(2, 1), (x2, y2) = mid(5, 3), (x3, y3) = mid(3, 0)
        check(g.valueAt(g.cellAt(x1, y1)) == 1 && g.valueAt(g.cellAt(x2, y2)) == 12, "hjemmeskærm: værdier 1 og Q")
        check(g.valueAt(g.cellAt(300, Double(rows[5] + icon + 40))) == 13, "hjemmeskærm: K under ikonerne")
        check(g.valueAt(g.cellAt(x3, y3)) == nil && g.suitAt(g.cellAt(x3, y3)) == "H", "hjemmeskærm: kulør ♥ i 3. nederste række")
        check(HomeGeo.card(value: 12, suit: "H", fallback: nil) == "QH" && HomeGeo.card(value: nil, suit: "S", fallback: "10D") == "10S"
              && HomeGeo.card(value: nil, suit: nil, fallback: "AS") == nil, "hjemmeskærm: kortkoder")
    } else { check(false, "hjemmeskærm: analysen fejlede") }
    // samme fil som webapps (Stopwatch+, Notes) bruger
    let geo = HomeGeo(W: 4, H: 8, bg: "#000000", pagesTop: 1, pagesH: 4, dotsTop: 5, dotsH: 3, dockTop: nil, dockH: nil,
                      icon: 1, cols: [0, 1, 2, 3], rows: [1, 2, 3, 4], occupied: [], notes: .init(page: 2, row: 1, col: 1))
    let f = try! HomeSetupFile.make(geo: geo, pages: [Data([1]), Data([2]), Data([3])], bottoms: [Data([4]), Data([5]), Data([6])], icon: Data([7]))
    let back = try? HomeSetupFile.parse(f)
    check(back?.geo == geo && back?.pages[2] == Data([3]) && back?.icon == Data([7]), "hjemmeskærm: fil frem og tilbage")
    check((try? HomeSetupFile.parse(Data("{\"type\":\"x\"}".utf8))) == nil, "hjemmeskærm: forkert fil afvises")
}

// 3d. Det tilskueren nævner: dato og kort
do {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Europe/Copenhagen")!
    func d(_ y: Int, _ m: Int, _ dd: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: y, month: m, day: dd, hour: h))! }
    let now = d(2026, 12, 28, 18)
    let cases: [(String, Date?)] = [
        ("14. juni 2024", d(2024, 6, 14)), ("14 juni 24", d(2024, 6, 14)), ("14/6-24", d(2024, 6, 14)), ("14.06.2024", d(2024, 6, 14)),
        ("140624", d(2024, 6, 14)), ("14062024", d(2024, 6, 14)), ("1406", d(2026, 6, 14)), ("d. 3 maj", d(2026, 5, 3)),
        ("30. december", d(2025, 12, 30)), ("juni 2025", d(2025, 6, 15)), ("June 14, 2024", d(2024, 6, 14)), ("29. februar", d(2024, 2, 29)),
        ("31. juni 2024", nil), ("14. juni 2030", nil), ("hjerter 7", nil), ("9999", nil), ("marie", nil), ("Paris", nil), ("12", nil), ("", nil),
    ]
    for (t, w) in cases {
        let r = DateText.parse(t, now: now, calendar: cal)
        check(r == w, "dato \"\(t)\" → \(String(describing: r))")
    }
    func wish(_ t: String) -> Wish { Wish.parse(t, now: now, calendar: cal) }
    check(wish("hjerter konge") == Wish(card: Card(13, .hearts), date: nil), "kun kort")
    check(wish("hjerter konge 14. juni 2024") == Wish(card: Card(13, .hearts), date: d(2024, 6, 14)), "kort og dato")
    check(wish("14 juni 2024, klør 7") == Wish(card: Card(7, .clubs), date: d(2024, 6, 14)), "dato og kort")
    check(wish("14 juni 2024") == Wish(card: nil, date: d(2024, 6, 14)), "kun dato")
    check(wish("vejret i morgen") == Wish(card: nil, date: nil), "almindelig søgning gør intet")

    // 3e. Pladsen i biblioteket
    let dates = [d(2024, 1, 1), d(2024, 6, 14, 9), d(2024, 6, 14, 15), d(2024, 6, 20), d(2026, 12, 27)]
    let p = Placement.insert(dates, day: d(2024, 6, 14), calendar: cal, now: now)
    check(p.index == 2 && p.date > dates[1] && p.date < dates[2], "mellem dagens egne fotos")
    let e = Placement.insert(dates, day: d(2024, 6, 17), calendar: cal, now: now)
    check(e.index == 3 && cal.isDate(e.date, inSameDayAs: d(2024, 6, 17)), "dag uden fotos")
    let i = Placement.insert(dates, day: now, calendar: cal, now: now)
    check(i.index == 5 && i.date <= now, "i dag: ikke i fremtiden")
    let f0 = Placement.insert([], day: d(2024, 6, 17), calendar: cal, now: now)
    check(f0.index == 0, "tomt bibliotek")
}

// 3f. Følger tilskueren
do {
    var f = Follower()
    check(f.move(visible: 18000..<18045, target: 9000..<9045, cols: 5, zoomIn: false) == nil, "langt rul: ikke endnu")
    check(f.move(visible: 9000..<9450, target: 9100..<9550, cols: 15, zoomIn: false) == nil, "små felter: ikke endnu")
    let a = f.move(visible: 9000..<9450, target: 9200..<9245, cols: 5, zoomIn: true)
    check(a != nil && (9200..<9245).contains(a!), "knib ind: midt i området")
    check(f.move(visible: 9200..<9245, target: 9220..<9265, cols: 5, zoomIn: false) == nil, "bliver liggende, mens det ses")
    check(f.move(visible: 9230..<9275, target: 9260..<9305, cols: 5, zoomIn: false) == nil && f.slot == a, "dukker ikke op igen lige efter")
    let b = f.move(visible: 3000..<3045, target: 2970..<3015, cols: 5, zoomIn: false)
    check(b != nil && (2970..<3000).contains(b!), "kort rul langt væk: i de nye rækker, ikke i dem der ses")
    check(f.move(visible: 100..<145, target: 105..<108, cols: 5, zoomIn: false) == nil, "for få felter")
}

// 3g. Kortet i rummet
do {
    let cam = FlipCamera(w: 1080, h: 1440)
    let p = CardPose(r: CardPose.rot(0.2, -0.9, 0.1), t: (0.1, -0.2, 2.6))
    let q = cam.quad(p)!
    let back = cam.quad(cam.pose(q)!)!
    check(zip(q, back).allSatisfy { ($0 - $1).length < 0.01 }, "stilling → hjørner → stilling")
    let v = p.delta(to: p.moved(0.05, 0.3, -0.02))
    check(abs(v.y - 0.3) < 0.02 && abs(v.x - 0.05) < 0.02, "drejning mellem to billeder")
    check(FlipTrack.usable(q) && !FlipTrack.usable([q[1], q[0], q[3], q[2]]), "bagsiden tæller ikke som forside")
    let still = (0..<9).map { k in FlipTrack.Face(frame: k, quad: q.map { P2($0.x + (k % 2 == 0 ? 0.5 : -0.5), $0.y) }, score: 1) }
    let s = FlipTrack.smooth(still)
    check(abs(s[4].quad[0].x - q[0].x) < 0.25, "rystelser udjævnes")
    let run = (0..<9).map { k in FlipTrack.Face(frame: k, quad: q.map { P2($0.x + Double(k) * 40, $0.y) }, score: 1) }
    check(FlipTrack.smooth(run)[4].quad[0].x == run[4].quad[0].x, "hurtig bevægelse røres ikke")
}

// 4. Blandingen
let mix = Shuffle.pool(count: 100, length: 250, seed: 7)
check(mix.count == 250 && Set(mix).count == 100, "blanding bruger hele puljen")
check(Shuffle.pool(count: 100, length: 250, seed: 7) == mix, "samme frø = samme bibliotek")

// 5. Filmen lagt på fotoet: filmen er et beskåret, lidt lysere udsnit
do {
    func scene(_ u: Double, _ v: Double) -> Double {
        var s = 120 + 50 * v
        for (x, y, r, d) in [(0.2, 0.3, 0.09, 70.0), (0.7, 0.25, 0.12, -80), (0.45, 0.6, 0.2, 60), (0.8, 0.8, 0.07, -60), (0.15, 0.85, 0.1, 50), (0.55, 0.42, 0.05, -90)] {
            let q = ((u - x) * (u - x) + (v - y) * (v - y) * 1.7).squareRoot()
            s += d * max(0, min(1, (r - q) * 60))
        }
        return s
    }
    func draw(_ w: Int, _ h: Int, _ b: StillFit.Box, gain: Double) -> RGBA8 {
        var o = RGBA8(w: w, h: h)
        for y in 0..<h { for x in 0..<w {
            let s = scene(b.x + (Double(x) + 0.5) / Double(w) * b.w, b.y + (Double(y) + 0.5) / Double(h) * b.h) * gain
            let i = (y * w + x) * 4
            for c in 0..<3 { o.px[i + c] = UInt8(max(0, min(255, s))) }
            o.px[i + 3] = 255
        } }
        return o
    }
    let photo = draw(600, 800, .init(x: 0, y: 0, w: 1, h: 1), gain: 1)
    for want in [StillFit.Box(x: 0.09, y: 0.05, w: 0.86, h: 0.86), .init(x: 0, y: 0, w: 1, h: 1), .init(x: -0.06, y: -0.02, w: 1.1, h: 1.1)] {
        let f = StillFit.find(still: photo, film: draw(540, 720, want, gain: 1.15)), p = f.place
        let off = max(abs(p.x - want.x), abs(p.y - want.y), abs(p.w - want.w), abs(p.h - want.h))
        check(off < 0.004, "filmens plads i fotoet (\(want.w)): \(off)")
        check(f.fill.x <= 1e-9 && f.fill.y <= 1e-9 && f.fill.x + f.fill.w >= 1 - 1e-9 && f.fill.y + f.fill.h >= 1 - 1e-9, "ingen kant uden film")
        if want.w >= 1 { check(abs(f.fill.w - p.w) < 0.004, "dækker den allerede, bliver den liggende") }
    }
    let wide = StillFit.centered(still: (300, 400), film: (720, 1280))
    check(abs(wide.place.w - 1) < 1e-9 && wide.place.h > 1, "filmen dækker fotoet")
    var flat = RGBA8(w: 300, h: 400); for i in flat.px.indices { flat.px[i] = 128 }
    check(StillFit.find(still: flat, film: flat).score == 0, "uden noget at gå efter: midten")
}

print(failures == 0 ? "ALLE TESTS OK" : "\(failures) FEJL")
exit(failures == 0 ? 0 : 1)
