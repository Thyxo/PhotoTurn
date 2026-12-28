// Appens tilstand: biblioteket (hvilket billede står hvor), pladsen til billedet med kortet, kortvalget og relæet.
import Photos
import SwiftUI
import UIKit

/// Én plads i biblioteket
struct Tile {
    var src: Int32                     // >= 0 puljen, < 0 eget foto nr. -src-1, trickSrc = billedet med kortet
}

@MainActor @Observable
final class AppState {
    var s = Settings.load() { didSet { if s != oldValue { s.save() } } }

    private(set) var tiles: [Tile] = []
    private(set) var dates: [Date] = []
    var rev = 0                         // tælles op når gitteret skal genindlæses
    private(set) var loading = false

    var subtitle = ""
    /// den skjulte liste med 52 kort (hold 0,5 sek. på "Bibliotek")
    var chooserOpen = false
    var viewerIndex: Int? { didSet { if viewerIndex == nil, composeLater { compose() } } }
    /// fremviseren er zoomet ind (så bladres og lukkes der ikke)
    var viewerZoomed = false
    var relayStatus = "off"
    var status = ""
    var realStatus = ""

    let trick = Trick()
    let studio = Studio()
    /// Den falske hjemmeskærm (kort-input via swipes, se FakeHome)
    let home = FakeHome()

    @ObservationIgnored var visibleItems: () -> [Int] = { [] }
    /// feltets plads på skærmen (til zoom ind/ud af fremviseren)
    @ObservationIgnored var tileRect: (Int, Bool) -> CGRect? = { _, _ in nil }
    /// tegn enkelte felter igen (uden at røre resten)
    @ObservationIgnored var redrawTiles: ([Int]) -> Void = { _ in }
    /// feltet der er skjult i gitteret, mens fremviseren viser det
    var heroHidden: Int?

    @ObservationIgnored private var base: [Tile] = []
    @ObservationIgnored private var baseDates: [Date] = []
    @ObservationIgnored private var follower = Follower()
    @ObservationIgnored private var composeLater = false
    @ObservationIgnored private var relay: RelayClient?
    @ObservationIgnored private var lastRelayAt = UserDefaults.standard.double(forKey: "phototurn.lastRelayAt")
    @ObservationIgnored private var started = false
    @ObservationIgnored private var seen = ""
    // "ægte": både kort og dato er kommet via relæet, siden der sidst blev lagt noget i Fotos
    @ObservationIgnored private var freshFace = false
    @ObservationIgnored private var freshDate = false
    @ObservationIgnored private var exportWaiting = false

    /// Zoom-niveauer (kolonner) som i Fotos
    let levels = [3, 5, 15, 30]

    // MARK: Start

    func start() async {
        guard !started else { return }
        started = true
        if s.homeOnStart && home.ready { home.perform() }
        if s.seed == 0 { s.seed = UInt64.random(in: 1...UInt64.max / 2) }
        studio.onBaked = { [weak self] key in self?.baked(key) }
        studio.setLook(brightness: s.brightness, softness: s.softness, noise: s.noise, redo: false)
        studio.load()
        trick.refresh(studio)
        ImageStore.shared.preloadSmall()
        if RealPhotos.shared.undetermined { _ = await RealPhotos.shared.requestAccess() }
        await reloadLibrary(force: true)
        connectRelay()
        if studio.outdated {
            trick.forget()
            await studio.upgrade()
            afterClip()
        }
        studio.bake(first: trick.face)
    }

    /// Appen kommer frem igen: er der nye fotos, læses biblioteket igen
    func becameActive() async {
        guard started else { return }
        resumeRelay()
        await reloadLibrary(force: false)
        studio.bake(first: trick.face)
    }

    // MARK: Biblioteket

    func reloadLibrary(force: Bool) async {
        let real = RealPhotos.shared
        let now = real.signature()
        guard force || now != seen, !loading else { return }
        loading = true
        seen = now
        var hidden = Set(RealPhotos.added)
        if let a = studio.meta?.asset { hidden.insert(a) }
        await real.load(hidden: hidden)
        ImageStore.shared.forgetReal()
        loading = false
        buildBase()
    }

    /// Alle dine egne fotos, eller (mixed) lånte billeder med de nyeste af dine egne nederst
    private func buildBase() {
        let real = RealPhotos.shared, have = real.count
        if s.library == "own", have > 0 {
            base = (0..<have).map { Tile(src: Int32(-$0 - 1)) }
            baseDates = real.dates
        } else {
            let n = max(1, s.itemCount), k = min(have, n, max(0, s.realCount))
            base = Shuffle.pool(count: Pool.shared.count, length: n - k, seed: s.seed).map { Tile(src: Int32($0)) }
            base += ((have - k)..<have).map { Tile(src: Int32(-$0 - 1)) }
            baseDates = Dates.make(count: base.count, real: real.dates.suffix(k).reversed(), seed: s.seed)
        }
        follower.reset()
        compose()
    }

    /// Biblioteket + billedet med kortet. Mens et billede ses, venter det (pladserne må ikke rykke sig under fingeren).
    private func compose() {
        if viewerIndex != nil { composeLater = true; return }
        composeLater = false
        var t = base, d = baseDates
        if studio.hasClip, !t.isEmpty {
            if s.place == "date" {
                let p = Placement.insert(d, day: s.day)
                t.insert(Tile(src: trickSrc), at: p.index)
                d.insert(p.date, at: p.index)
            } else if let i = follower.slot, t.indices.contains(i) {
                t[i] = Tile(src: trickSrc)       // tager pladsen (og datoen) fra det foto, der lå der
            }
        }
        tiles = t
        dates = d
        rev += 1
    }

    /// Gitteret er på vej hen til `target`: "følger tilskueren" lægger billedet dér, inden området ses
    func heading(visible: Range<Int>, target: Range<Int>, cols: Int, zoomIn: Bool) {
        guard s.place == "follow", studio.hasClip, viewerIndex == nil, !base.isEmpty else { return }
        let old = follower.slot
        guard let i = follower.move(visible: visible, target: target, cols: cols, zoomIn: zoomIn), base.indices.contains(i) else { return }
        var changed = [i]
        if let old, base.indices.contains(old) { tiles[old] = base[old]; changed.append(old) }
        tiles[i] = Tile(src: trickSrc)
        redrawTiles(changed)
    }

    func requestPhotos() async {
        _ = await RealPhotos.shared.requestAccess()
        await reloadLibrary(force: true)
    }

    func reshuffle() {
        s.seed = UInt64.random(in: 1...UInt64.max / 2)
        buildBase()
    }

    /// Indstillinger for biblioteket eller pladsen er ændret
    func libraryChanged() { buildBase() }
    func placeChanged() { follower.reset(); compose() }

    // MARK: Optagelsen

    func use(_ asset: PHAsset) async {
        trick.forget()
        await studio.use(asset)
        afterClip()
        await reloadLibrary(force: true)       // optagelsen selv skjules
    }

    func redo(frame: Int, quad: [P2]) async {
        trick.forget()
        await studio.redo(frame: frame, quad: quad)
        afterClip()
    }

    func removeClip() async {
        studio.remove()
        trick.forget()
        await reloadLibrary(force: true)
    }

    private func afterClip() {
        trick.refresh(studio)
        studio.bake(first: trick.face)
        compose()
    }

    /// Lys, blødhed eller korn er ændret
    func lookChanged() {
        trick.forget()
        studio.setLook(brightness: s.brightness, softness: s.softness, noise: s.noise, redo: true)
        trick.refresh(studio)
    }

    private func baked(_ key: String) {
        guard key == trick.face?.key else { return }
        trick.refresh(studio)
        if s.haptics { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        if exportWaiting { exportWaiting = false; Task { await exportReal() } }
    }

    // MARK: Kort og dato

    /// Vælg forsiden. nil = kortet fra optagelsen.
    func choose(_ f: Face?, silent: Bool = false) {
        trick.set(f)
        trick.refresh(studio)
        studio.bake(first: f)
        if !silent, s.haptics { UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.6) }
    }

    func setDay(_ d: Date) {
        s.day = d
        s.place = "date"
        placeChanged()
    }

    // MARK: Iphonens egen Fotos

    var realMode: Bool { s.output == "real" }

    /// Læg billedet i iPhonens egen Fotos på den valgte dato
    @discardableResult
    func exportReal() async -> Bool {
        guard studio.hasClip else { realStatus = "Der er ingen optagelse endnu"; return false }
        guard let mov = trick.movie, trick.face != nil else {
            exportWaiting = trick.face != nil
            realStatus = exportWaiting ? "Venter på, at kortet er lavet" : "Vælg et kort først"
            return false
        }
        let date = Placement.insert(RealPhotos.shared.dates, day: s.day).date
        let still = FileManager.default.temporaryDirectory.appendingPathComponent("live.jpg")
        do {
            guard let id = studio.meta?.id else { throw ClipError.noStill }
            try LiveStill.write(Studio.original, id: id, date: date, to: still)
            _ = try await RealPhotos.shared.add(still: still, video: mov, date: date)
            freshFace = false
            freshDate = false
            realStatus = "Ligger i Fotos: \(trick.face?.label ?? "") \(Dates.header(date, fine: true))"
            if s.haptics { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            await reloadLibrary(force: true)
            return true
        } catch {
            realStatus = "Kunne ikke lægges i Fotos: \(error.localizedDescription)"
            return false
        }
    }

    func removeReal() async {
        realStatus = await RealPhotos.shared.removeAdded() ? "Fjernet fra Fotos" : "Ikke fjernet"
        await reloadLibrary(force: true)
    }

    func openRealPhotos() {
        if let u = URL(string: "photos-redirect://") { UIApplication.shared.open(u) }
    }

    // MARK: Falsk hjemmeskærm

    /// Vis hjemmeskærmen (fra kortlisten eller panelet)
    func startPerform() {
        guard home.ready else { return }
        chooserOpen = false
        viewerIndex = nil
        home.perform()
    }

    /// Fotos-ikonet er trykket: kortet fra swipene vælges (uden vibration), og appen åbner ud af ikonet.
    func homeLaunch(_ rect: CGRect, value: Int?, suit: String?) {
        var old: String?
        if case .card(let c)? = trick.face { old = c.code }
        if let code = HomeGeo.card(value: value, suit: suit, fallback: old), let c = Card.parse(code) {
            choose(.card(c), silent: true)
        }
        home.launch(from: rect)
        if realMode {
            // det er iPhonens egen Fotos, tilskueren skal ende i
            Task {
                if await exportReal() { openRealPhotos() }
            }
        }
    }

    /// 3 tryk på et tomt sted: ud af hjemmeskærmen, til kortlisten
    func homeSecret() {
        home.exit()
        chooserOpen = true
    }

    // MARK: Relæ

    func connectRelay() {
        relay?.stop()
        relay = nil
        guard RelayClient.clean(s.room).count >= 3 else { relayStatus = "off"; return }
        let r = RelayClient(room: s.room, onState: { [weak self] st in self?.relayState(st) },
                            onStatus: { [weak self] st in self?.relayStatus = st })
        relay = r
        r.start()
    }

    func pauseRelay() { relay?.stop() }
    func resumeRelay() { if let r = relay { r.start() } else { connectRelay() } }

    private func relayState(_ st: [String: Any]) {
        var got: [(at: Double, text: String, name: Bool)] = []
        func add(_ field: String, _ keys: [String], name: Bool = false) {
            guard let f = st[field] as? [String: Any], let at = (f["at"] as? NSNumber)?.doubleValue else { return }
            for k in keys { if let v = f[k] as? String, !v.isEmpty { got.append((at, v, name)); return } }
        }
        if s.listenCard { add("kort", ["card", "q"]) }
        if s.listenGoogle { add("google", ["q"]) }
        if s.listenForce { add("force", ["name"], name: true) }
        // låseskærmen: tilskuerens tal, når de er skrevet færdig (ikke din egen kode)
        if s.listenLock, let l = st["lock"] as? [String: Any], (l["done"] as? Bool) == true, (l["own"] as? Bool) != true { add("lock", ["digits"]) }
        let new = got.filter { $0.at > lastRelayAt }.sorted { $0.at < $1.at }
        guard let last = new.last else { return }
        lastRelayAt = last.at
        UserDefaults.standard.set(last.at, forKey: "phototurn.lastRelayAt")
        let limit = Date().timeIntervalSince1970 * 1000 - 6 * 3600 * 1000      // over 6 timer gammel
        for g in new where g.at > limit {
            let w = Wish.parse(g.text)
            if let c = w.card { choose(.card(c)); freshFace = true }
            else if g.name, w.date == nil { choose(.word(g.text)); freshFace = true }
            if let d = w.date { setDay(d); freshDate = true }
            if w.card != nil || w.date != nil || g.name {
                status = "Relæ: " + [w.card?.label ?? (g.name ? g.text : nil), w.date.map { Dates.header($0, fine: true) }].compactMap { $0 }.joined(separator: ", ")
            }
        }
        if realMode, freshFace, freshDate { Task { await exportReal() } }
    }

    /// Send en test-besked gennem relæet (som en anden app ville gøre)
    func relayTest(_ q: String) async {
        let r = relay ?? RelayClient(room: s.room, onState: { _ in }, onStatus: { _ in })
        await r.publish(["kort": ["card": q, "at": Int(Date().timeIntervalSince1970 * 1000)]])
    }

    // MARK: Undertitel

    @ObservationIgnored private var lastInfo = (-1, false, -1)
    func gridInfo(topIndex: Int, atBottom: Bool, cols: Int) {
        guard (topIndex, atBottom, cols) != lastInfo else { return }
        lastInfo = (topIndex, atBottom, cols)
        // Fotos: antallet nederst; ellers datoerne for de viste billeder (3/5 kolonner)
        if atBottom { subtitle = "\(Dates.number(tiles.count)) \(s.itemsWord)" }
        else if cols <= 5, !dates.isEmpty {
            let a = min(topIndex, dates.count - 1)
            let b = min(dates.count - 1, a + cols * 6)
            subtitle = Dates.range(dates[a], dates[b])
        } else { subtitle = "" }
    }
}
