import Foundation

public enum Money {
    public static func text(_ cents: Int, currency: String = "€") -> String {
        let a = abs(cents), w = String(a / 100)
        var grouped = ""
        for (i, c) in w.reversed().enumerated() {
            if i > 0, i % 3 == 0 { grouped.append(".") }
            grouped.append(c)
        }
        return "\(cents < 0 ? "−" : "")\(String(grouped.reversed())),\(String(format: "%02d", a % 100)) \(currency)"
    }
}

public struct ParsedBooking: Equatable, Sendable {
    public var cents: Int           // negative = expense
    public var category: String
    public var date: Date
    public var note: String
    public var uncertain: [String]  // fields the user should check
}

public enum BookingParser {
    public static let categories = ["Essen", "Transport", "Freizeit", "Schule", "Kleidung", "Technik", "Geschenke", "Gesundheit", "Projekte", "Taschengeld", "Sonstiges"]
    static let hints: [(String, [String])] = [
        ("Essen", ["essen", "döner", "pizza", "snack", "restaurant", "bäcker", "brot", "eis", "trinken", "supermarkt", "mittag", "burger", "kaffee", "lebensmittel"]),
        ("Transport", ["bus", "bahn", "zug", "ticket", "taxi", "tanken", "fahrkarte", "benzin"]),
        ("Freizeit", ["kino", "spiel", "konzert", "ski", "skipass", "lift", "hobby", "game", "party", "schwimmbad"]),
        ("Schule", ["schule", "heft", "stift", "buch", "kopien", "klassenkasse"]),
        ("Kleidung", ["kleidung", "schuhe", "hose", "jacke", "shirt", "pullover", "klamotten"]),
        ("Technik", ["handy", "kabel", "technik", "computer", "kopfhörer", "software", "akku"]),
        ("Geschenke", ["geschenk"]),
        ("Gesundheit", ["apotheke", "friseur", "shampoo", "creme", "arzt"]),
        ("Projekte", ["projekt", "server", "domain", "hardware"]),
        ("Taschengeld", ["taschengeld"]),
    ]

    public static func category(for text: String) -> String? {
        let w = GermanText.words(text)
        return hints.first { _, keys in keys.contains { k in w.contains { $0 == k || (k.count > 4 && $0.hasPrefix(k)) } } }?.0
    }

    /// "Ich habe heute 15 Euro für Essen ausgegeben."
    public static func parse(_ text: String, now: Date, calendar: Calendar) -> ParsedBooking? {
        guard let cents = GermanText.amount(in: text), cents != 0 else { return nil }
        let t = text.lowercased()
        let income = ["bekommen", "erhalten", "verdient", "eingenommen", "einnahme", "taschengeld"].contains { t.contains($0) }
        let expense = ["ausgegeben", "bezahlt", "gekauft", "gekostet", "ausgabe"].contains { t.contains($0) }
        let found = GermanText.date(in: text, now: now, calendar: calendar)
        let cat = category(for: text)
        var uncertain: [String] = []
        if !income && !expense { uncertain.append("Art") }
        if cat == nil { uncertain.append("Kategorie") }
        if let f = found, !f.certain || f.date > now { uncertain.append("Datum") }
        return ParsedBooking(cents: income && !expense ? cents : -cents, category: cat ?? "Sonstiges",
                             date: found?.date ?? calendar.startOfDay(for: now), note: text, uncertain: uncertain)
    }
}

// MARK: CSV

public enum CSV {
    /// RFC 4180 with any delimiter. Quotes may contain delimiters and line breaks.
    public static func parse(_ text: String, delimiter: Character? = nil) -> [[String]] {
        let clean = text.replacingOccurrences(of: "\u{FEFF}", with: "").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let d = delimiter ?? guess(clean)
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        var it = Array(clean)[...]
        while let c = it.popFirst() {
            if quoted {
                if c == "\"" {
                    if it.first == "\"" { field.append("\""); it.removeFirst() } else { quoted = false }
                } else { field.append(c) }
            } else if c == "\"" && field.isEmpty { quoted = true }
            else if c == d { row.append(field); field = "" }
            else if c == "\n" {
                row.append(field); field = ""
                if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { rows.append(row) }
                row = []
            } else { field.append(c) }
        }
        row.append(field)
        if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { rows.append(row) }
        return rows
    }

    static func guess(_ text: String) -> Character {
        let head = text.prefix(4000).split(separator: "\n").prefix(5)
        return [";", "\t", ",", "|"].max { a, b in
            func n(_ c: Character) -> Int { head.map { l in l.filter { $0 == c }.count }.min() ?? 0 }
            return n(a) < n(b)
        } ?? ";"
    }

    public static func line(_ fields: [String], delimiter: String = ";") -> String {
        fields.map { f in
            // a leading = + - @ would be run as a formula by spreadsheet programs
            let safe = f.first.map { "=@".contains($0) } == true ? "'" + f : f
            return safe.contains(delimiter) || safe.contains("\"") || safe.contains("\n") ? "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : safe
        }.joined(separator: delimiter)
    }
}

public struct BankImport: Sendable {
    public struct Mapping: Codable, Equatable, Sendable {
        public var date: Int?, amount: Int?, text: Int?, category: Int?
        public init(date: Int? = nil, amount: Int? = nil, text: Int? = nil, category: Int? = nil) {
            self.date = date; self.amount = amount; self.text = text; self.category = category
        }
        public var complete: Bool { date != nil && amount != nil }
    }
    public struct Row: Equatable, Sendable {
        public var date: Date, cents: Int, text: String, category: String
        public var duplicate = false
    }
    public struct Problem: Equatable, Sendable { public var line: Int; public var reason: String }
    public struct Result: Sendable { public var rows: [Row]; public var problems: [Problem] }

    public static func suggest(header: [String]) -> Mapping {
        func find(_ keys: [String]) -> Int? {
            for k in keys { if let i = header.firstIndex(where: { GermanText.fold($0).contains(k) }) { return i } }
            return nil
        }
        return Mapping(date: find(["buchungstag", "buchungsdatum", "datum", "date"]), amount: find(["betrag", "amount", "umsatz", "summe"]),
                       text: find(["verwendungszweck", "beschreibung", "empfaenger", "haendler", "name", "text", "description"]),
                       category: find(["kategorie", "category"]))
    }

    public static func date(_ s: String, _ cal: Calendar) -> Date? {
        let t = s.trimmingCharacters(in: .whitespaces)
        var c = DateComponents()
        if let m = GermanText.firstMatch(#"^(\d{1,2})[\./](\d{1,2})[\./](\d{4}|\d{2})"#, t) {
            c.day = Int(m[1]); c.month = Int(m[2]); c.year = Int(m[3]).map { $0 < 100 ? 2000 + $0 : $0 }
        } else if let m = GermanText.firstMatch(#"^(\d{4})-(\d{2})-(\d{2})"#, t) {
            c.year = Int(m[1]); c.month = Int(m[2]); c.day = Int(m[3])
        } else { return nil }
        guard let d = cal.date(from: c), cal.component(.day, from: d) == c.day, cal.component(.month, from: d) == c.month else { return nil }
        return d
    }

    public static func key(_ date: Date, _ cents: Int, _ text: String, _ cal: Calendar) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)|\(cents)|\(GermanText.fold(text).filter { $0.isLetter || $0.isNumber }.prefix(40))"
    }

    /// `known` counts the bookings that are already stored, so two equal purchases on one day are both kept.
    public static func run(_ table: [[String]], mapping m: Mapping, known: [String: Int], calendar cal: Calendar) -> Result {
        var rows: [Row] = [], problems: [Problem] = [], left = known
        guard let di = m.date, let ai = m.amount else { return Result(rows: [], problems: [Problem(line: 0, reason: "Datum und Betrag zuordnen")]) }
        for (i, r) in table.enumerated().dropFirst() {
            func field(_ k: Int?) -> String { k.flatMap { r.indices.contains($0) ? r[$0].trimmingCharacters(in: .whitespacesAndNewlines) : nil } ?? "" }
            guard let d = date(field(di), cal) else { problems.append(Problem(line: i + 1, reason: "Datum nicht lesbar: \(field(di))")); continue }
            guard let c = GermanText.cents(field(ai)) else { problems.append(Problem(line: i + 1, reason: "Betrag nicht lesbar: \(field(ai))")); continue }
            let text = field(m.text), own = field(m.category)
            var row = Row(date: d, cents: c, text: text, category: own.isEmpty ? BookingParser.category(for: text) ?? "Sonstiges" : own)
            let k = key(d, c, text, cal)
            if let n = left[k], n > 0 { row.duplicate = true; left[k] = n - 1 }
            rows.append(row)
        }
        return Result(rows: rows, problems: problems)
    }
}

public enum Savings {
    public struct Plan: Equatable, Sendable {
        public var progress: Double         // 0...1
        public var remaining: Int           // cents
        public var perWeek: Int?            // cents, nil without a date
        public var overdue: Bool
    }
    public static func plan(target: Int, saved: Int, due: Date?, now: Date) -> Plan {
        let remaining = max(target - saved, 0)
        let p = target > 0 ? min(max(Double(saved) / Double(target), 0), 1) : 0
        guard let due, remaining > 0 else { return Plan(progress: p, remaining: remaining, perWeek: nil, overdue: false) }
        let weeks = due.timeIntervalSince(now) / (7 * 86400)
        guard weeks > 0 else { return Plan(progress: p, remaining: remaining, perWeek: nil, overdue: true) }
        return Plan(progress: p, remaining: remaining, perWeek: Int((Double(remaining) / max(weeks, 1)).rounded(.up)), overdue: false)
    }
}

public struct MonthReport: Equatable, Sendable {
    public var income = 0, expenses = 0                 // cents, both positive
    public var categories: [(name: String, cents: Int)] = []
    public var savingsRate: Double? { income > 0 ? Double(income - expenses) / Double(income) : nil }
    public static func == (a: Self, b: Self) -> Bool {
        a.income == b.income && a.expenses == b.expenses && a.categories.map(\.name) == b.categories.map(\.name) && a.categories.map(\.cents) == b.categories.map(\.cents)
    }
    public init(_ bookings: [(cents: Int, category: String)]) {
        var c: [String: Int] = [:]
        for b in bookings {
            if b.cents >= 0 { income += b.cents } else { expenses -= b.cents; c[b.category, default: 0] -= b.cents }
        }
        categories = c.map { ($0.key, $0.value) }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
    }
}

/// Learning portfolio with play money. Never connected to a broker.
public struct PaperPortfolio: Codable, Equatable, Sendable {
    public enum TradeError: Error, Equatable { case notEnoughCash, notEnoughUnits, invalid }
    public var cash: Double
    public var units: [String: Double] = [:]
    public init(cash: Double = 10_000) { self.cash = cash }
    public mutating func buy(_ id: String, units n: Double, price: Double) throws {
        guard n > 0, price > 0, n.isFinite, price.isFinite else { throw TradeError.invalid }
        guard n * price <= cash + 1e-9 else { throw TradeError.notEnoughCash }
        cash -= n * price
        units[id, default: 0] += n
    }
    public mutating func sell(_ id: String, units n: Double, price: Double) throws {
        guard n > 0, price > 0, n.isFinite, price.isFinite else { throw TradeError.invalid }
        guard let have = units[id], have + 1e-9 >= n else { throw TradeError.notEnoughUnits }
        cash += n * price
        units[id] = have - n < 1e-9 ? nil : have - n
    }
    public func value(_ prices: [String: Double]) -> Double { cash + units.map { $0.value * (prices[$0.key] ?? 0) }.reduce(0, +) }
}
