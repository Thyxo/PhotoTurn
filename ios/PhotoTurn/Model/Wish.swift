// Det tilskueren nævner: et kort, en dato eller et ord, læst fra tekst (relæet) eller tal (SecretKeys' låseskærm).
import Foundation

enum DateText {
    private static let months = ["jan", "feb", "mar", "apr", "maj", "jun", "jul", "aug", "sep", "okt", "nov", "dec"]
    private static let english = ["may": 5, "oct": 10]

    /// "14. juni 2024", "14/6-24", "14.06.2024", "14 juni", "juni 2024", "140624", "14062024", "1406".
    /// Uden år: den seneste gang datoen var (ikke i fremtiden). Uden dag: midt i måneden. Kl. 12.
    static func parse(_ input: String, now: Date = Date(), calendar cal: Calendar = .current) -> Date? {
        let s = input.lowercased()
        var tokens: [String] = []
        var cur = ""
        for ch in s {
            if ch.isLetter || ch.isNumber {
                if let l = cur.last, l.isNumber != ch.isNumber { tokens.append(cur); cur = "" }
                cur.append(ch)
            } else if !cur.isEmpty { tokens.append(cur); cur = "" }
        }
        if !cur.isEmpty { tokens.append(cur) }

        var day: Int?, month: Int?, year: Int?
        var nums: [String] = []
        for t in tokens {
            if t.first!.isNumber { nums.append(t); continue }
            if month == nil, t.count >= 3 {
                let p = String(t.prefix(3))
                if let m = months.firstIndex(of: p) ?? english[p].map({ $0 - 1 }), isMonth(t, m) { month = m + 1 }
            }
        }
        if month != nil {
            for n in nums {
                guard let v = Int(n) else { continue }
                if n.count == 4 { year = v } else if day == nil, (1...31).contains(v), n.count <= 2 { day = v } else if year == nil, n.count == 2 { year = 2000 + v }
            }
        } else if nums.count >= 2, nums.count <= 3, nums.count == tokens.count {
            // kun tal: dag, måned, år
            guard nums[0].count <= 2, nums[1].count <= 2 else { return nil }
            day = Int(nums[0]); month = Int(nums[1])
            if nums.count == 3 {
                guard let y = Int(nums[2]), nums[2].count == 2 || nums[2].count == 4 else { return nil }
                year = nums[2].count == 2 ? 2000 + y : y
            }
        } else if nums.count == 1, tokens.count == 1, [4, 6, 8].contains(nums[0].count) {
            let d = nums[0].compactMap { $0.wholeNumberValue }
            day = d[0] * 10 + d[1]; month = d[2] * 10 + d[3]
            if d.count == 6 { year = 2000 + d[4] * 10 + d[5] }
            if d.count == 8 { year = d[4] * 1000 + d[5] * 100 + d[6] * 10 + d[7] }
        }
        guard let month, (1...12).contains(month) else { return nil }
        let nowY = cal.component(.year, from: now)
        func make(_ y: Int) -> Date? {
            var c = DateComponents()
            c.year = y; c.month = month; c.day = day ?? 15; c.hour = 12
            guard let d = cal.date(from: c), cal.component(.month, from: d) == month, cal.component(.day, from: d) == (day ?? 15) else { return nil }
            return d
        }
        if let year {
            guard (1990...nowY).contains(year), let d = make(year) else { return nil }
            return cal.startOfDay(for: d) <= now ? d : nil
        }
        for y in stride(from: nowY, through: nowY - 4, by: -1) {      // 29. februar kan ligge op til 4 år tilbage
            if let d = make(y), cal.startOfDay(for: d) <= now { return d }
        }
        return nil
    }

    private static func isMonth(_ t: String, _ m: Int) -> Bool {
        let da = ["januar", "februar", "marts", "april", "maj", "juni", "juli", "august", "september", "oktober", "november", "december"][m]
        let en = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"][m]
        return da.hasPrefix(t) || en.hasPrefix(t) || t == "sept"
    }
}

struct Wish: Equatable {
    var card: Card?
    var date: Date?

    /// "hjerter konge 14. juni 2024" giver begge dele
    static func parse(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> Wish {
        let date = DateText.parse(text, now: now, calendar: calendar)
        // kortet læses fra den del, der ikke er datoen: "hjerter konge 14 juni" må ikke blive hjerter 1
        var card = Card.parse(text)
        if date != nil {
            let parts = text.split(whereSeparator: { ",;\n".contains($0) }).map(String.init)
            let own = parts.filter { DateText.parse($0, now: now, calendar: calendar) == nil }.compactMap { Card.parse($0) }.first
            card = own ?? (hasSuit(text) ? firstTwo(text) : nil)
        }
        return Wish(card: card, date: date)
    }

    private static func hasSuit(_ t: String) -> Bool {
        let s = t.lowercased()
        return ["♠", "♥", "♣", "♦", "spar", "spade", "hjert", "heart", "klør", "kløv", "club", "ruder", "diamond"].contains { s.contains($0) }
    }

    /// Naboord, der tilsammen er et kort ("hjerter konge", "konge hjerter", "7 klør")
    private static func firstTwo(_ t: String) -> Card? {
        let w = t.split(whereSeparator: { $0 == " " }).map(String.init)
        for n in [1, 2, 3] {
            guard w.count >= n else { break }
            for i in 0...(w.count - n) { if let c = Card.parse(w[i..<(i + n)].joined(separator: " ")) { return c } }
        }
        return nil
    }
}
