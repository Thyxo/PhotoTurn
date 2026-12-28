// Indstillinger (hemmeligt panel). Gemmes i UserDefaults; manglende nøgler får standardværdien.
import Foundation

struct Settings: Codable, Equatable {
    // Bibliotek
    var library = "own"           // own (alle dine egne fotos) | mixed (de nyeste egne + lånte billeder)
    var itemCount = 1847          // antal emner (mixed)
    var realCount = 60            // antal egne fotos nederst (mixed)
    var itemsWord = "emner"       // "1.847 emner"
    var seed: UInt64 = 0          // 0 = vælg et nyt ved første start

    // Billedet
    var place = "follow"          // follow (dér hvor tilskueren bladrer hen) | date (på `day`)
    var day = Date()
    var output = "fake"           // fake (denne app) | real (lægges også i iPhonens egen Fotos)
    var hold = true               // forsiden bliver stående, så længe fingeren holdes (ellers som iPhone)
    var sound = true              // klippets lyd
    var haptics = true            // lille vibration, når et kort er valgt, og når billedet er klar

    // Falsk hjemmeskærm
    var homeOnStart = false

    // Realisme
    var brightness = 1.0
    var softness = 1.0
    var noise = 1.0

    // Relæ
    var room = "keys"
    var listenCard = true         // feltet "kort" { "card": "KH" } / { "q": "hjerter konge" }
    var listenGoogle = true       // feltet "google" (Fake Google og SecretKeys)
    var listenForce = false       // feltet "force" (navn fra Noter+)
    var listenLock = true         // feltet "lock" (SecretKeys' låseskærm: DDMM eller DDMMÅÅ = dato)

    init() {}

    static let key = "phototurn.settings.v1"

    static func load() -> Settings {
        let def = Settings()
        guard let data = UserDefaults.standard.data(forKey: key),
              let stored = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let defData = try? JSONEncoder().encode(def),
              var dict = try? JSONSerialization.jsonObject(with: defData) as? [String: Any] else { return def }
        dict.merge(stored) { _, new in new }
        guard let merged = try? JSONSerialization.data(withJSONObject: dict),
              let s = try? JSONDecoder().decode(Settings.self, from: merged) else { return def }
        return s
    }

    func save() {
        if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Settings.key) }
    }
}

/// Blanding af puljen til biblioteket: tilfældig rækkefølge, gentaget, så ens billeder står langt fra hinanden.
enum Shuffle {
    static func pool(count poolCount: Int, length: Int, seed: UInt64) -> [Int] {
        guard poolCount > 0 else { return [] }
        var rng = SplitMix64(seed: seed)
        var out: [Int] = []
        out.reserveCapacity(length)
        while out.count < length {
            var round = Array(0..<poolCount)
            round.shuffle(using: &rng)
            if poolCount > 60 {
                let tail = Set(out.suffix(20))
                for i in 0..<20 where tail.contains(round[i]) { round.swapAt(i, Int.random(in: 20..<poolCount, using: &rng)) }
            }
            out.append(contentsOf: round)
        }
        return Array(out.prefix(length))
    }
}
