import Foundation

public enum Backoff {
    /// 2, 4, 8 ... seconds, at most `cap`. nil when all attempts are used up: there is no endless retry.
    public static func delay(attempt: Int, maxAttempts: Int = 4, base: Double = 2, cap: Double = 60, retryAfter: Double? = nil) -> Double? {
        guard attempt >= 1, attempt < maxAttempts else { return nil }
        let own = min(base * pow(2, Double(attempt - 1)), cap)
        guard let r = retryAfter else { return own }
        return r <= cap ? max(r, own) : nil          // the server wants a long pause: tell the user instead of waiting
    }
    public static func retryable(status: Int) -> Bool { status == 408 || status == 429 || (500...599).contains(status) }
}

public struct Cached<T: Codable & Sendable>: Codable, Sendable {
    public var value: T
    public var fetched: Date
    public var source: String
    public init(value: T, fetched: Date, source: String) { self.value = value; self.fetched = fetched; self.source = source }
    public func isStale(now: Date, after seconds: Double) -> Bool { now.timeIntervalSince(fetched) > seconds }
}

// MARK: markets

public struct Quote: Codable, Equatable, Sendable, Identifiable {
    public var id: String, name: String, price: Double, change24h: Double?, time: Date
    public init(id: String, name: String, price: Double, change24h: Double?, time: Date) { self.id = id; self.name = name; self.price = price; self.change24h = change24h; self.time = time }
}

public enum MarketParser {
    /// CoinGecko /simple/price with include_24hr_change and include_last_updated_at
    public static func coinGecko(_ d: Data, currency: String = "eur") -> [Quote] {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: [String: Any]] else { return [] }
        return o.compactMap { id, v in
            guard let p = (v[currency] as? NSNumber)?.doubleValue, let t = (v["last_updated_at"] as? NSNumber)?.doubleValue else { return nil }
            return Quote(id: id, name: id.capitalized, price: p, change24h: (v[currency + "_24h_change"] as? NSNumber)?.doubleValue, time: Date(timeIntervalSince1970: t))
        }.sorted { $0.id < $1.id }
    }
    public struct PricePoint: Codable, Equatable, Sendable { public var time: Date; public var price: Double
        public init(time: Date, price: Double) { self.time = time; self.price = price } }
    /// CoinGecko /coins/{id}/market_chart
    public static func chart(_ d: Data) -> [PricePoint] {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let p = o["prices"] as? [[Any]] else { return [] }
        return p.compactMap { r in
            guard r.count == 2, let t = (r[0] as? NSNumber)?.doubleValue, let v = (r[1] as? NSNumber)?.doubleValue else { return nil }
            return PricePoint(time: Date(timeIntervalSince1970: t / 1000), price: v)
        }
    }
    /// Frankfurter (European Central Bank reference rates): how much one euro is worth
    public static func frankfurter(_ d: Data, calendar: Calendar) -> [Quote] {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let s = o["date"] as? String,
              let date = BankImport.date(s, calendar), let r = o["rates"] as? [String: Any] else { return [] }
        return r.compactMap { k, v in (v as? NSNumber).map { Quote(id: "EUR/" + k, name: "Euro in " + k, price: $0.doubleValue, change24h: nil, time: date) } }.sorted { $0.id < $1.id }
    }
    /// Price history as CSV with date and closing price, for shares without a free data source.
    public static func history(csv: String, calendar: Calendar) -> [PricePoint] {
        let t = CSV.parse(csv)
        guard let h = t.first, let di = h.firstIndex(where: { ["date", "datum"].contains(GermanText.fold($0)) }),
              let ci = h.firstIndex(where: { ["close", "schluss", "schlusskurs", "kurs"].contains(GermanText.fold($0)) }) else { return [] }
        return t.dropFirst().compactMap { r in
            guard r.count > max(di, ci), let d = BankImport.date(r[di], calendar) else { return nil }
            let s = r[ci].trimmingCharacters(in: .whitespaces)
            let n = s.contains(",") ? s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") : s
            return Double(n).map { PricePoint(time: d, price: $0) }
        }.sorted { $0.time < $1.time }
    }
}

public struct PriceAlert: Codable, Equatable, Sendable {
    public var limit: Double, above: Bool
    public init(limit: Double, above: Bool) { self.limit = limit; self.above = above }
    public func fires(previous: Double?, now: Double) -> Bool {
        let hit = above ? now >= limit : now <= limit
        guard hit else { return false }
        return previous.map { above ? $0 < limit : $0 > limit } ?? true
    }
}

// MARK: flights

public struct Aircraft: Codable, Equatable, Sendable, Identifiable {
    public var id: String, callsign: String, country: String, lat: Double, lon: Double
    public var altitude: Double?, speed: Double?, track: Double?, onGround: Bool, seen: Date
}
public enum FlightParser {
    /// OpenSky /states/all. Rows without a position are left out.
    public static func openSky(_ d: Data) -> (time: Date, aircraft: [Aircraft])? {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let t = (o["time"] as? NSNumber)?.doubleValue else { return nil }
        let rows = o["states"] as? [[Any]] ?? []
        func num(_ r: [Any], _ i: Int) -> Double? { r.indices.contains(i) ? (r[i] as? NSNumber)?.doubleValue : nil }
        return (Date(timeIntervalSince1970: t), rows.compactMap { r in
            guard r.count >= 11, let id = r[0] as? String, let lon = num(r, 5), let lat = num(r, 6) else { return nil }
            return Aircraft(id: id, callsign: (r[1] as? String ?? "").trimmingCharacters(in: .whitespaces), country: r[2] as? String ?? "",
                            lat: lat, lon: lon, altitude: num(r, 7), speed: num(r, 9), track: num(r, 10),
                            onGround: (r[8] as? NSNumber)?.boolValue ?? false, seen: Date(timeIntervalSince1970: num(r, 4) ?? t))
        })
    }
}

// MARK: products

public struct Product: Codable, Equatable, Sendable {
    public var code: String, name: String, brand: String, ingredients: String
    public var allergens: [String], categories: [String]
    public var source: String
    public init(code: String, name: String, brand: String = "", ingredients: String = "", allergens: [String] = [], categories: [String] = [], source: String) {
        self.code = code; self.name = name; self.brand = brand; self.ingredients = ingredients; self.allergens = allergens; self.categories = categories; self.source = source
    }
}
public enum ProductParser {
    static let allergenNames = ["milk": "Milch", "nuts": "Schalenfrüchte", "gluten": "Gluten", "soybeans": "Soja", "eggs": "Eier", "peanuts": "Erdnüsse",
                                "fish": "Fisch", "crustaceans": "Krebstiere", "celery": "Sellerie", "mustard": "Senf", "sesame-seeds": "Sesam",
                                "sulphur-dioxide-and-sulphites": "Schwefeldioxid und Sulfite", "lupin": "Lupine", "molluscs": "Weichtiere"]
    /// Open Food Facts and Open Beauty Facts, API v2. nil = product unknown.
    public static func parse(_ d: Data, source: String) -> Product? {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], (o["status"] as? NSNumber)?.intValue == 1,
              let p = o["product"] as? [String: Any] else { return nil }
        func s(_ keys: String...) -> String { keys.lazy.compactMap { p[$0] as? String }.first { !$0.isEmpty } ?? "" }
        func tags(_ k: String) -> [String] { (p[k] as? [String] ?? []).map { $0.split(separator: ":").last.map(String.init) ?? $0 } }
        let name = s("product_name_de", "product_name")
        guard !name.isEmpty || !s("brands").isEmpty else { return nil }
        return Product(code: o["code"] as? String ?? "", name: name.isEmpty ? "Ohne Namen" : name, brand: s("brands"),
                       ingredients: s("ingredients_text_de", "ingredients_text"),
                       allergens: tags("allergens_tags").map { allergenNames[$0] ?? $0.capitalized },
                       categories: tags("categories_tags").suffix(3).map { $0.replacingOccurrences(of: "-", with: " ").capitalized }, source: source)
    }
    /// EAN-8, UPC-A, EAN-13: is the check digit right?
    public static func validCode(_ c: String) -> Bool {
        let d = c.compactMap(\.wholeNumberValue)
        guard d.count == c.count, [8, 12, 13].contains(d.count) else { return false }
        let sum = d.dropLast().reversed().enumerated().map { $0.offset % 2 == 0 ? $0.element * 3 : $0.element }.reduce(0, +)
        return (10 - sum % 10) % 10 == d[d.count - 1]
    }
}
