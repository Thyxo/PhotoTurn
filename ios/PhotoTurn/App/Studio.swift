// "Studiet": din ene optagelse, og de færdige Live Photos lavet af den (ét pr. kort).
// Alt ligger i Application Support/Klip: original.* (stillbilledet), lyd.mov (optagelsen som den er), klip.mov (rettet
// op), spor.json (kortets hjørner), still.jpg og kort/<navn>.mov. still.jpg og alle filmene har samme id, så de passer sammen.
// Det valgte kort laves først; resten laves i baggrunden, så et kortvalg under tricket er klar med det samme.
import Photos
import SwiftUI
import UIKit

/// Det, der står på kortets forside
enum Face: Equatable {
    case card(Card)
    case word(String)

    var label: String {
        switch self { case .card(let c): return c.label; case .word(let w): return "“\(w)”" }
    }
    /// Filnavn
    var key: String {
        switch self {
        case .card(let c): return c.code
        case .word(let w): return "ord-" + w.utf8.map { String(format: "%02x", $0) }.joined().prefix(120)
        }
    }
    func art() -> RGBA8? {
        switch self { case .card(let c): return CardArt.pixels(c.code); case .word(let w): return CardArt.word(w) }
    }
    /// Gemmes som "KH" eller "=Paris"
    var stored: String {
        switch self { case .card(let c): return c.code; case .word(let w): return "=" + w }
    }
    init?(stored s: String) {
        if s.hasPrefix("=") { self = .word(String(s.dropFirst())) }
        else if let c = Card(code: s) { self = .card(c) } else { return nil }
    }
}

@MainActor @Observable
final class Studio {
    enum State: Equatable { case empty, working(String, Double), ready, failed(String) }

    struct Meta: Codable {
        var id = UUID().uuidString       // Live Photo-id'et (fælles for alle kort)
        var asset: String?               // optagelsen i Fotos (skjules i appens bibliotek)
        var date: Date?
        var ownStill = true              // false = stillbilledet er taget fra videoen
        var version: Int? = Studio.version
    }

    /// Hæves, når ældre optagelser skal gøres klar forfra (2: hele udsnittet, og filmen passer med fotoet)
    nonisolated static let version = 2

    private(set) var state: State = .empty
    private(set) var track: ClipTrack?
    private(set) var meta: Meta?
    /// Færdige film
    private(set) var done: Set<String> = []
    private(set) var baking = false
    private(set) var bakeError: String?
    var note = ""

    /// Et kort er blevet færdigt
    @ObservationIgnored var onBaked: (String) -> Void = { _ in }
    @ObservationIgnored private var maker: ClipMaker?
    @ObservationIgnored private var bakeTask: Task<Void, Never>?
    @ObservationIgnored private var wanted: Face?
    @ObservationIgnored private var params = CardSwap.Params()

    nonisolated static let dir: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Klip", isDirectory: true)
    nonisolated static var clip: URL { dir.appendingPathComponent("klip.mov") }
    nonisolated static var source: URL { dir.appendingPathComponent("lyd.mov") }
    nonisolated static var original: URL { dir.appendingPathComponent("original") }
    nonisolated static var still: URL { dir.appendingPathComponent("still.jpg") }
    nonisolated static var cards: URL { dir.appendingPathComponent("kort", isDirectory: true) }

    var hasClip: Bool { track != nil && meta != nil }
    var bakedCards: Int { Card.all.filter { done.contains($0.code) }.count }

    /// Filmen med kortet, hvis den er lavet
    func movie(_ f: Face?) -> URL? {
        guard let f, done.contains(f.key) else { return nil }
        return Self.cards.appendingPathComponent(f.key + ".mov")
    }

    // MARK: Start

    func load() {
        guard let m = try? JSONDecoder().decode(Meta.self, from: Data(contentsOf: Self.dir.appendingPathComponent("meta.json"))),
              let t = try? JSONDecoder().decode(ClipTrack.self, from: Data(contentsOf: Self.dir.appendingPathComponent("spor.json"))),
              FileManager.default.fileExists(atPath: Self.still.path) else { return }
        meta = m
        track = t
        done = Set(((try? FileManager.default.contentsOfDirectory(atPath: Self.cards.path)) ?? [])
            .filter { $0.hasSuffix(".mov") && !$0.hasPrefix(".") }.map { String($0.dropLast(4)) })
        TrickStill.shared.set(LiveStill.load(Self.still, px: 2400))
        state = .ready
    }

    /// Optagelsen er gjort klar af en ældre udgave af appen
    var outdated: Bool { hasClip && state == .ready && (meta?.version ?? 1) < Self.version }

    /// Gør optagelsen klar igen, så den ikke skal optages på ny. Går det galt, bruges den gamle.
    func upgrade() async {
        guard outdated, let oldMeta = meta, let oldTrack = track else { return }
        stop()
        clearCards()
        let fm = FileManager.default
        let new = Self.dir.appendingPathComponent("ny.mov"), old = Self.dir.appendingPathComponent("gammel.mov")
        let photo = Self.dir.appendingPathComponent("original-gammel")
        for (a, b) in [(Self.clip, old), (Self.original, photo)] { try? fm.removeItem(at: b); try? fm.copyItem(at: a, to: b) }
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            UIApplication.shared.isIdleTimerDisabled = false
            for u in [new, old, photo] { try? fm.removeItem(at: u) }
        }
        do {
            state = .working("Forbedrer din optagelse", 0.05)
            let info = try await ClipVideo.normalize(Self.source, to: new)
            _ = try fm.replaceItemAt(Self.clip, withItemAt: new)
            meta?.version = Self.version
            try await follow(info, manual: nil)
        } catch {
            for (a, b) in [(old, Self.clip), (photo, Self.original)] where fm.fileExists(atPath: a.path) { _ = try? fm.replaceItemAt(b, withItemAt: a) }
            var m = oldMeta
            m.version = Self.version
            meta = m
            track = oldTrack
            loose = nil
            if (try? LiveStill.write(Self.original, id: m.id, date: nil, to: Self.still)) != nil {
                TrickStill.shared.set(LiveStill.load(Self.still, px: 2400))
            }
            try? save()
            note = "Din optagelse kunne ikke forbedres. Optag igen for at få det bedste resultat."
            state = .ready
        }
    }

    private func save() throws {
        try JSONEncoder().encode(meta).write(to: Self.dir.appendingPathComponent("meta.json"), options: .atomic)
        try JSONEncoder().encode(track).write(to: Self.dir.appendingPathComponent("spor.json"), options: .atomic)
    }

    func remove() {
        stop()
        try? FileManager.default.removeItem(at: Self.dir)
        track = nil; meta = nil; done = []; state = .empty; note = ""; bakeError = nil
        TrickStill.shared.set(nil)
    }

    // MARK: En ny optagelse

    func use(_ a: PHAsset) async {
        remove()
        state = .working("Henter optagelsen", 0)
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        do {
            try FileManager.default.createDirectory(at: Self.cards, withIntermediateDirectories: true)
            var u = Self.dir                 // kan altid laves igen: ikke med i sikkerhedskopien
            var v = URLResourceValues()
            v.isExcludedFromBackup = true
            try? u.setResourceValues(v)
            let live = try await RealPhotos.originals(a, still: Self.original, video: Self.source)
            state = .working("Klargør videoen", 0.05)
            let info = try await ClipVideo.normalize(Self.source, to: Self.clip)
            var m = Meta(asset: a.localIdentifier, date: a.creationDate)
            m.ownStill = live
            meta = m
            try await follow(info, manual: nil)
        } catch { fail(error) }
    }

    /// Kortet blev ikke fundet, eller det blev fundet forkert: hjørnerne er sat i hånden i ét billede
    func redo(frame: Int, quad: [P2]) async {
        guard let info = track?.info ?? loose else { return }
        stop()
        clearCards()
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        do { try await follow(info, manual: (frame, quad)) } catch { fail(error) }
    }

    /// Videoens mål, når kortet ikke er fundet endnu (så hjørnerne kan sættes i hånden)
    private(set) var loose: ClipInfo?

    private func follow(_ info: ClipInfo, manual: (frame: Int, quad: [P2])?) async throws {
        loose = info
        state = .working("Følger kortet", 0.1)
        var t = try await Task.detached(priority: .userInitiated) {
            try await ClipMaker.analyze(Studio.clip, info: info, manual: manual) { p in
                Task { @MainActor [weak self] in
                    if case .working = self?.state { self?.state = .working("Følger kortet", 0.1 + 0.85 * p) }
                }
            }
        }.value
        guard var m = meta else { return }
        // stillbilledet må ikke vise forsiden: så tages det i stedet fra videoen, før kortet vendes
        note = ""
        if t.stillShowsFace || !m.ownStill {
            if m.ownStill { note = "Billedet er taget fra videoen, fordi kortet allerede var vendt i dit foto." }
            let n = t.stillShowsFace ? max(0, (t.faces.first?.frame ?? 0) / 2) : 0
            guard let img = await ClipMaker.frame(Self.clip, n) else { throw ClipError.noStill }
            try LiveStill.save(img, to: Self.original)
            t.info.still = Double(n) / Double(max(1, t.info.count)) * t.info.duration
            m.ownStill = false
        }
        if t.firstFace < 0.15 { note = "Kortets forside ses helt fra starten. Optag igen, og begynd med bagsiden." }
        try LiveStill.write(Self.original, id: m.id, date: nil, to: Self.still)
        let photo = LiveStill.load(Self.still, px: 2400)
        if m.ownStill, let photo { t.fit = await ClipMaker.fit(Self.clip, info: t.info, still: photo) }
        meta = m
        track = t
        TrickStill.shared.set(photo)
        try save()
        state = .ready
    }

    private func fail(_ e: Error) {
        state = .failed(e.localizedDescription)
        track = nil
    }

    // MARK: Kortene laves

    private func clearCards() {
        try? FileManager.default.removeItem(at: Self.cards)
        try? FileManager.default.createDirectory(at: Self.cards, withIntermediateDirectories: true)
        done = []
    }

    /// Nye tal for lys, blødhed og korn: alle kort laves igen
    func setLook(brightness: Double, softness: Double, noise: Double, redo: Bool) {
        params.brightness = Float(brightness); params.softness = Float(softness); params.noise = Float(noise)
        if redo { stop(); clearCards(); bake(first: wanted) }
    }

    func stop() {
        bakeTask?.cancel()
        bakeTask = nil
        maker = nil
        baking = false
    }

    /// Lav `first` nu og derefter de kort, der mangler
    func bake(first: Face?) {
        wanted = first
        guard hasClip, state == .ready, bakeTask == nil, next() != nil else { return }
        baking = true
        bakeError = nil
        bakeTask = Task { [weak self] in await self?.run() }
    }

    private func next() -> Face? {
        if let w = wanted, !done.contains(w.key) { return w }
        return Card.all.first { !done.contains($0.code) }.map { .card($0) }
    }

    private func run() async {
        UIApplication.shared.isIdleTimerDisabled = true
        var errors = 0
        while !Task.isCancelled, let f = next(), let t = track, let m = meta {
            // iOS lukker for videokodning, når appen ikke er fremme
            guard UIApplication.shared.applicationState != .background else { try? await Task.sleep(for: .seconds(1)); continue }
            do {
                let use: ClipMaker
                if let have = maker { use = have } else {
                    use = try await Task.detached(priority: .userInitiated) { try await ClipMaker(clip: Studio.clip, track: t) }.value
                    if Task.isCancelled { return }
                    maker = use
                }
                let p = params, dst = Self.cards.appendingPathComponent(f.key + ".mov")
                try await Task.detached(priority: .userInitiated) {
                    guard let art = f.art() else { throw ClipError.noCard }
                    try await use.make(art, params: p, audio: Studio.source, id: m.id, to: dst)
                }.value
                if Task.isCancelled { return }       // filen hører til en optagelse, der er skiftet ud
                done.insert(f.key)
                errors = 0
                onBaked(f.key)
            } catch {
                if Task.isCancelled { return }
                errors += 1
                if errors > 3 { bakeError = error.localizedDescription; break }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        if Task.isCancelled { return }
        maker = nil
        bakeTask = nil
        baking = false
        UIApplication.shared.isIdleTimerDisabled = false
    }
}
