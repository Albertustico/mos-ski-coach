import Foundation

/// Reads numbers, money, dates and times from German everyday text. Pure and deterministic: "now" is always passed in.
public enum GermanText {
    static let units: [String: Int] = [
        "null": 0, "ein": 1, "eins": 1, "eine": 1, "einen": 1, "einem": 1, "einer": 1, "zwei": 2, "zwo": 2, "drei": 3, "vier": 4,
        "fünf": 5, "sechs": 6, "sieben": 7, "acht": 8, "neun": 9, "zehn": 10, "elf": 11, "zwölf": 12, "dreizehn": 13,
        "vierzehn": 14, "fünfzehn": 15, "sechzehn": 16, "siebzehn": 17, "achtzehn": 18, "neunzehn": 19,
    ]
    static let tens: [String: Int] = [
        "zwanzig": 20, "dreißig": 30, "dreissig": 30, "vierzig": 40, "fünfzig": 50, "sechzig": 60, "siebzig": 70, "achtzig": 80, "neunzig": 90,
    ]

    /// "15", "fünfzehn", "fünfundzwanzig", "zweihundertdrei", "tausend"
    public static func number(_ word: String) -> Int? {
        let w = word.lowercased()
        if let n = Int(w) { return n }
        if let n = units[w] ?? tens[w] { return n }
        if w == "hundert" { return 100 }
        if w == "tausend" { return 1000 }
        if let r = w.range(of: "tausend") {
            let head = w[..<r.lowerBound], tail = w[r.upperBound...]
            guard let a = head.isEmpty ? 1 : number(String(head)), let b = tail.isEmpty ? 0 : number(String(tail)) else { return nil }
            return a * 1000 + b
        }
        if let r = w.range(of: "hundert") {
            let head = w[..<r.lowerBound], tail = w[r.upperBound...]
            guard let a = head.isEmpty ? 1 : units[String(head)], let b = tail.isEmpty ? 0 : number(String(tail)) else { return nil }
            return a * 100 + b
        }
        if let r = w.range(of: "und"), let a = units[String(w[..<r.lowerBound])], let b = tens[String(w[r.upperBound...])], a < 10, a > 0 {
            return a + b
        }
        return nil
    }

    public static func words(_ text: String) -> [String] {
        text.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    // MARK: money

    /// "1.234,56", "1234.56", "-12,5", "12 €" -> cents. Returns nil instead of guessing.
    public static func cents(_ text: String) -> Int? {
        var s = text.replacingOccurrences(of: "€", with: "").replacingOccurrences(of: "EUR", with: "", options: .caseInsensitive)
        s = String(s.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) })
        s = s.replacingOccurrences(of: "\u{2212}", with: "-").replacingOccurrences(of: "'", with: "")
        var negative = false
        if s.hasPrefix("-") { negative = true; s.removeFirst() } else if s.hasPrefix("+") { s.removeFirst() }
        if s.hasSuffix("-") { negative = true; s.removeLast() }
        guard !s.isEmpty, s.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }) else { return nil }
        let lastComma = s.lastIndex(of: ","), lastDot = s.lastIndex(of: ".")
        var decimal: String.Index?
        switch (lastComma, lastDot) {
        case let (c?, d?): decimal = max(c, d)
        case let (c?, nil): decimal = s.filter { $0 == "," }.count == 1 ? c : nil
        case let (nil, d?):
            // "1.234" is a thousands separator in German, "12.5" and "12.50" are decimals
            let digits = s.distance(from: d, to: s.endIndex) - 1
            decimal = s.filter { $0 == "." }.count == 1 && digits != 3 ? d : nil
        default: decimal = nil
        }
        let whole = (decimal.map { String(s[..<$0]) } ?? s).filter(\.isNumber)
        let fraction = decimal.map { String(s[s.index(after: $0)...]) } ?? ""
        guard fraction.count <= 2, fraction.allSatisfy(\.isNumber), whole.count <= 12, !(whole.isEmpty && fraction.isEmpty) else { return nil }
        let w = Int(whole.isEmpty ? "0" : whole) ?? 0
        let f = fraction.isEmpty ? 0 : (Int(fraction) ?? 0) * (fraction.count == 1 ? 10 : 1)
        return (w * 100 + f) * (negative ? -1 : 1)
    }

    /// First amount in a sentence: "15 Euro", "15,50 €", "fünfzehn Euro fünfzig", "12 Euro und 30 Cent", "80 Cent".
    public static func amount(in text: String) -> Int? {
        let t = text.lowercased()
        if let m = firstMatch(#"(\d[\d\.]*(?:,\d{1,2})?)\s*(?:€|euro|eur)(?:\s*(?:und\s*)?(\d{1,2})(?:\s*cent)?)?"#, t), let base = cents(m[1]) {
            if m.count > 2, let c = Int(m[2]), base % 100 == 0, !followsUnit(t, after: m[0]) { return base + c }
            return base
        }
        if let m = firstMatch(#"€\s*(\d[\d\.]*(?:,\d{1,2})?)"#, t) { return cents(m[1]) }
        let w = words(t)
        if let i = w.firstIndex(where: { $0 == "euro" || $0 == "eur" }), i > 0, let n = number(w[i - 1]) {
            var extra = 0
            var j = i + 1
            if j < w.count, w[j] == "und" { j += 1 }
            if j < w.count, let c = number(w[j]), c < 100, j + 1 == w.count || w[j + 1] == "cent" || number(w[j])! >= 10 { extra = c }
            return n * 100 + extra
        }
        if let i = w.firstIndex(of: "cent"), i > 0, let n = number(w[i - 1]) { return n }
        return nil
    }

    /// "15 Euro 3 Kugeln": the 3 is a count, not cents.
    private static func followsUnit(_ t: String, after match: String) -> Bool {
        guard !match.contains("cent"), let r = t.range(of: match) else { return false }
        let rest = t[r.upperBound...].trimmingCharacters(in: .whitespaces)
        return rest.first?.isLetter == true && Int(match.split(separator: " ").last ?? "") != nil && !match.hasSuffix("0") && !match.hasSuffix("5")
    }

    // MARK: dates

    public static let weekdays = ["sonntag": 1, "montag": 2, "dienstag": 3, "mittwoch": 4, "donnerstag": 5, "freitag": 6, "samstag": 7, "sonnabend": 7]
    static let shortWeekdays = ["so": 1, "mo": 2, "di": 3, "mi": 4, "do": 5, "fr": 6, "sa": 7]
    static let months = ["januar": 1, "jänner": 1, "februar": 2, "märz": 3, "april": 4, "mai": 5, "juni": 6, "juli": 7, "august": 8,
                         "september": 9, "oktober": 10, "november": 11, "dezember": 12]

    public struct FoundDate: Equatable, Sendable {
        public var date: Date           // start of the day
        public var text: String         // the words it was read from
        /// false if the text left room for another reading, e.g. a date without a year that is already over
        public var certain: Bool
        public init(date: Date, text: String, certain: Bool) { self.date = date; self.text = text; self.certain = certain }
    }

    /// Finds a day. Relative words count from `now`. Weekday names mean the next such day after today.
    public static func date(in text: String, now: Date, calendar: Calendar) -> FoundDate? {
        let t = text.lowercased()
        let today = calendar.startOfDay(for: now)
        func day(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: today) ?? today }

        if let m = firstMatch(#"(?<!\d)(\d{1,2})\.\s?(\d{1,2})\.(?:\s?(\d{4}|\d{2}))?(?!\d)"#, t), let d = Int(m[1]), let mo = Int(m[2]) {
            return explicit(d, mo, m.count > 3 ? Int(m[3]) : nil, m[0], today, calendar)
        }
        if let m = firstMatch(#"(?<!\d)(\d{4})-(\d{2})-(\d{2})(?!\d)"#, t), let y = Int(m[1]), let mo = Int(m[2]), let d = Int(m[3]) {
            return explicit(d, mo, y, m[0], today, calendar)
        }
        let monthNames = months.keys.sorted { $0.count > $1.count }.joined(separator: "|")
        if let m = firstMatch(#"(?<!\d)(\d{1,2})\.?\s?(\#(monthNames))(?:\s(\d{4}))?"#, t), let d = Int(m[1]), let mo = months[m[2]] {
            return explicit(d, mo, m.count > 3 ? Int(m[3]) : nil, m[0], today, calendar)
        }
        if t.contains("übermorgen") { return FoundDate(date: day(2), text: "übermorgen", certain: true) }
        if let m = firstMatch(#"\bin (\w+) (tag|woche|monat)(?:en|n|e)?\b"#, t), let n = number(m[1]) {
            let unit: Calendar.Component = m[2] == "monat" ? .month : .day
            let d = calendar.date(byAdding: unit, value: m[2] == "woche" ? n * 7 : n, to: today) ?? today
            return FoundDate(date: d, text: m[0], certain: true)
        }
        let names = weekdays.keys.sorted { $0.count > $1.count }.joined(separator: "|")
        if let m = firstMatch(#"\b(nächsten|nächster|nächste|kommenden|kommende|diesen)?\s?(\#(names))\b"#, t), let wd = weekdays[m[2]] {
            let found = next(weekday: wd, after: today, calendar)
            // "nächsten Freitag" is used for this week and for next week, so it needs a look
            return FoundDate(date: found, text: m[0].trimmingCharacters(in: .whitespaces), certain: !m[1].hasPrefix("nächst"))
        }
        if let m = firstMatch(#"\b(?:bis|am|zum|für)\s(mo|di|mi|do|fr|sa|so)\b\.?"#, t), let wd = shortWeekdays[m[1]] {
            return FoundDate(date: next(weekday: wd, after: today, calendar), text: m[0], certain: true)
        }
        if let m = firstMatch(#"\bheute\b"#, t) { return FoundDate(date: today, text: m[0], certain: true) }
        // "morgen" but not "am Morgen", "morgens", "guten Morgen"
        if firstMatch(#"(?<!am )(?<!guten )(?<!jeden )\bmorgen\b"#, t) != nil { return FoundDate(date: day(1), text: "morgen", certain: true) }
        if firstMatch(#"\bgestern\b"#, t) != nil { return FoundDate(date: day(-1), text: "gestern", certain: true) }
        if firstMatch(#"\bnächste woche\b"#, t) != nil {
            return FoundDate(date: next(weekday: 2, after: today, calendar), text: "nächste woche", certain: false)
        }
        return nil
    }

    public static func next(weekday: Int, after day: Date, _ calendar: Calendar) -> Date {
        let now = calendar.component(.weekday, from: day)
        let add = (weekday - now + 7) % 7
        return calendar.date(byAdding: .day, value: add == 0 ? 7 : add, to: day) ?? day
    }

    private static func explicit(_ d: Int, _ m: Int, _ y: Int?, _ text: String, _ today: Date, _ cal: Calendar) -> FoundDate? {
        var c = DateComponents()
        c.day = d; c.month = m
        let year = cal.component(.year, from: today)
        c.year = y.map { $0 < 100 ? 2000 + $0 : $0 } ?? year
        guard (1...12).contains(m), (1...31).contains(d), var date = cal.date(from: c), cal.component(.day, from: date) == d else { return nil }
        var certain = true
        if y == nil, date < today {
            // without a year: a date far in the past means next year, a recent one is unclear
            c.year = year + 1
            let gone = today.timeIntervalSince(date) / 86400
            guard let later = cal.date(from: c), cal.component(.day, from: later) == d else { return nil }
            certain = gone > 60
            date = later
        }
        return FoundDate(date: date, text: text.trimmingCharacters(in: .whitespaces), certain: certain)
    }

    /// "15:30", "15.30 Uhr", "um 15 Uhr", "halb acht", "viertel nach drei" -> minutes after midnight
    public static func time(in text: String) -> Int? {
        let t = text.lowercased()
        func minutes(_ h: Int, _ m: Int) -> Int? { (0...23).contains(h) && (0...59).contains(m) ? h * 60 + m : nil }
        if let m = firstMatch(#"(?<![\d\.])(\d{1,2}):(\d{2})(?!\d)"#, t) { return minutes(Int(m[1]) ?? -1, Int(m[2]) ?? -1) }
        if let m = firstMatch(#"(?<![\d\.])(\d{1,2})\.(\d{2})\s?uhr"#, t) { return minutes(Int(m[1]) ?? -1, Int(m[2]) ?? -1) }
        if let m = firstMatch(#"\b(\w+)\suhr(?:\s(\w+))?"#, t), let h = number(m[1]) {
            let extra = m.count > 2 ? number(m[2]) ?? 0 : 0
            return minutes(h, extra < 60 ? extra : 0)
        }
        if let m = firstMatch(#"\bhalb (\w+)"#, t), let h = number(m[1]), h > 0 { return minutes(h - 1, 30) }
        if let m = firstMatch(#"\bviertel (vor|nach) (\w+)"#, t), let h = number(m[2]) {
            return m[1] == "vor" ? minutes((h + 23) % 24, 45) : minutes(h, 15)
        }
        return nil
    }

    // MARK: regex helper

    /// All groups of the first match, missing groups are empty strings (trailing ones are cut).
    public static func firstMatch(_ pattern: String, _ text: String) -> [String]? { matches(pattern, text).first }

    public static func matches(_ pattern: String, _ text: String) -> [[String]] {
        guard let r = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        return r.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            var g = (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
            while g.count > 1, g[g.count - 1].isEmpty { g.removeLast() }
            return g
        }
    }

    /// Lower case without umlauts and accents, for searching.
    public static func fold(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "ß", with: "ss").replacingOccurrences(of: "ä", with: "ae")
            .replacingOccurrences(of: "ö", with: "oe").replacingOccurrences(of: "ü", with: "ue")
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "de_DE"))
    }
}
