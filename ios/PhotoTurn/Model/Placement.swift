// Hvor i biblioteket ligger billedet? Enten på en bestemt dato, eller dér hvor tilskueren selv bladrer hen.
import Foundation

enum Placement {
    /// Plads og klokkeslæt på dagen `day`. `dates` er sorteret med nyeste sidst.
    /// Er der allerede fotos den dag, lægges det midt imellem dem; ellers får det et almindeligt klokkeslæt.
    static func insert(_ dates: [Date], day: Date, calendar cal: Calendar = .current, now: Date = Date()) -> (index: Int, date: Date) {
        let a = cal.startOfDay(for: day)
        let b = cal.date(byAdding: .day, value: 1, to: a) ?? a.addingTimeInterval(86400)
        let lo = firstIndex(dates, atOrAfter: a), hi = firstIndex(dates, atOrAfter: b)
        if hi > lo {
            let k = lo + (hi - lo + 1) / 2
            return (k, dates[k - 1].addingTimeInterval(k < hi ? min(60, dates[k].timeIntervalSince(dates[k - 1]) / 2) : 60))
        }
        // samme dag giver altid samme klokkeslæt (kl. 13-20)
        let n = cal.ordinality(of: .day, in: .era, for: a) ?? 0
        var d = a.addingTimeInterval(13 * 3600 + Double((n &* 7919) % (7 * 3600)))
        if d > now { d = a.addingTimeInterval(max(0, now.timeIntervalSince(a)) * 0.6) }
        return (lo, d)
    }

    static func firstIndex(_ dates: [Date], atOrAfter d: Date) -> Int {
        var lo = 0, hi = dates.count
        while lo < hi { let m = (lo + hi) / 2; if dates[m] < d { lo = m + 1 } else { hi = m } }
        return lo
    }
}

/// "Følger tilskueren": billedet tager pladsen fra et foto i det område, tilskueren er på vej hen til, inden området
/// ses. Det lægges ved knib ind (måned → dage) og ved korte rul, ikke under lange rul, så det ikke dukker op igen og igen.
struct Follower {
    /// Feltet billedet ligger i nu (nil = det er ikke lagt endnu)
    private(set) var slot: Int?

    init(slot: Int? = nil) { self.slot = slot }

    /// `visible`: felterne der ses nu. `target`: felterne der ses, når bevægelsen er slut. Giver den nye plads, eller nil.
    mutating func move(visible: Range<Int>, target: Range<Int>, cols: Int, zoomIn: Bool) -> Int? {
        guard cols <= 5, target.count >= cols * 3 else { return nil }
        let screen = target.count
        if let s = slot {
            if target.contains(s) || (!zoomIn && visible.contains(s)) { return nil }
            // ved rul først, når de er langt væk fra det sted, hvor det lå (ved knib ind var felterne for små til at huske)
            let mid = (target.lowerBound + target.upperBound) / 2
            if !zoomIn && abs(mid - s) < screen * 4 { return nil }
        }
        let way = abs(target.lowerBound - visible.lowerBound)
        if !zoomIn && way > screen * 3 / 2 { return nil }
        // kun felter der ikke ses nu
        let new: Range<Int>
        if zoomIn { new = target }
        else if target.lowerBound < visible.lowerBound { new = target.lowerBound..<min(target.upperBound, visible.lowerBound) }
        else { new = max(target.lowerBound, visible.upperBound)..<max(target.upperBound, visible.upperBound) }
        guard new.count >= cols else { return nil }
        let row = (new.lowerBound + new.count / 2) / cols
        let i = min(new.upperBound - 1, max(new.lowerBound, row * cols + cols / 2))
        slot = i
        return i
    }

    mutating func reset() { slot = nil }
}
