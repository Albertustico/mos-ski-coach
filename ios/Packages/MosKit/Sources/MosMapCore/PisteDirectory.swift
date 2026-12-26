import Foundation
import MosFusion

/// Names of pistes, lifts and ski areas from `ski_index_at.json` (made by maps/piste_index.py, OpenSkiData, ODbL),
/// and which of them recorded tracks went along. Whatever is not clear stays unknown.
public struct PisteDirectory: Sendable {
    public struct Area: Codable, Equatable, Sendable {
        public var name: String
        public var lon, lat: Double
        enum CodingKeys: String, CodingKey { case name = "n", lon, lat }
    }

    /// One piste or lift as listed: all lines of one area with the same number and name.
    public struct Entry: Identifiable, Equatable, Sendable {
        public var id: Int
        public var isLift: Bool
        /// Empty if the map data has none.
        public var name, ref: String
        /// Difficulty of a piste ("easy", ...) or type of a lift ("gondola", ...), several if the parts differ.
        public var kinds: [String]
        /// Index into `areas`, nil if unclear.
        public var area: Int?
        /// Metres of all lines.
        public var length: Double
        /// Without a number or name there is nothing to tell it apart by.
        public var isNamed: Bool { !name.isEmpty || !ref.isEmpty }
        public var title: String {
            if name.isEmpty { return ref.isEmpty ? "" : (isLift ? "Lift " : "Piste ") + ref }
            return ref.isEmpty || isLift ? name : "\(ref) · \(name)"
        }
    }

    public let areas: [Area]
    public let entries: [Entry]
    private let pisteCounts: [Int]
    /// What `search` compares with, in the order of `entries`: folding 14000 names takes too long for every letter that is typed.
    private let folded: [(ref: String, text: String)]
    private let foldedAreas: [String]

    private struct Segment: Sendable {
        var entry: Int32
        var aLon, aLat, bLon, bLat: Double
    }
    private var segments: [Segment] = []
    private var grid: [Int: [Int32]] = [:]

    // about 225 m x 220 m, so the 3 x 3 cells around a point cover every line closer than 200 m
    private static let cellLon = 0.003, cellLat = 0.002
    private static let metres = 111_195.0

    private struct File: Decodable {
        struct Line: Decodable {
            var n, r, k: String
            var a: Int
            /// One number per piste or lift in the sense of the map: parts that lie together. Missing in older files.
            var g: Int?
            var p: [[Double]]
        }
        var areas: [Area]
        var pistes, lifts: [Line]
    }

    public init(json: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: json)
        areas = file.areas
        var list: [Entry] = []
        var known: [String: Int] = [:]
        for (isLift, lines) in [(false, file.pistes), (true, file.lifts)] {
            for line in lines {
                let area = areas.indices.contains(line.a) ? line.a : nil
                // Without an area, equal numbers in different valleys must not become one.
                let key = line.g.map { "\(isLift)|\($0)" } ?? area.map { "\(isLift)|\($0)|\(line.r)|\(line.n)" }
                let id: Int
                if let key, let old = known[key] {
                    id = old
                    if !line.k.isEmpty && !list[id].kinds.contains(line.k) { list[id].kinds.append(line.k) }
                } else {
                    id = list.count
                    list.append(Entry(id: id, isLift: isLift, name: line.n, ref: line.r, kinds: line.k.isEmpty ? [] : [line.k], area: area, length: 0))
                    if let key { known[key] = id }
                }
                for part in line.p {
                    for i in stride(from: 0, to: part.count - 3, by: 2) {
                        let s = Segment(entry: Int32(id), aLon: part[i], aLat: part[i + 1], bLon: part[i + 2], bLat: part[i + 3])
                        list[id].length += Self.distance(s.aLat, s.aLon, s.bLat, s.bLon)
                        let index = Int32(segments.count)
                        segments.append(s)
                        for x in Self.column(min(s.aLon, s.bLon))...Self.column(max(s.aLon, s.bLon)) {
                            for y in Self.row(min(s.aLat, s.bLat))...Self.row(max(s.aLat, s.bLat)) {
                                grid[Self.cell(x, y), default: []].append(index)
                            }
                        }
                    }
                }
            }
        }
        entries = list
        var counts = [Int](repeating: 0, count: file.areas.count)
        for e in list where !e.isLift && e.isNamed { if let a = e.area { counts[a] += 1 } }
        pisteCounts = counts
        folded = list.map { e in
            (Self.fold(e.ref), Self.searchable("\(e.ref) \(e.name) \(e.area.map { file.areas[$0].name } ?? "")"))
        }
        foldedAreas = areas.map { Self.searchable($0.name) }
    }

    private static func column(_ lon: Double) -> Int { Int((lon / cellLon).rounded(.down)) }
    private static func row(_ lat: Double) -> Int { Int((lat / cellLat).rounded(.down)) }
    private static func cell(_ x: Int, _ y: Int) -> Int { x &* 1_000_003 &+ y }

    static func distance(_ aLat: Double, _ aLon: Double, _ bLat: Double, _ bLon: Double) -> Double {
        hypot((bLon - aLon) * metres * cos(aLat * .pi / 180), (bLat - aLat) * metres)
    }

    private static func distance(_ lat: Double, _ lon: Double, to s: Segment) -> Double {
        let kx = metres * cos(lat * .pi / 180)
        let ax = (s.aLon - lon) * kx, ay = (s.aLat - lat) * metres
        let dx = (s.bLon - s.aLon) * kx, dy = (s.bLat - s.aLat) * metres
        let l = dx * dx + dy * dy
        let t = l > 0 ? min(max(-(ax * dx + ay * dy) / l, 0), 1) : 0
        return hypot(ax + t * dx, ay + t * dy)
    }

    /// Distance to every entry with a line within `limit` metres (at most 200).
    private func near(_ lat: Double, _ lon: Double, _ limit: Double) -> [Int: Double] {
        var found: [Int: Double] = [:]
        let x = Self.column(lon), y = Self.row(lat)
        for i in (x - 1)...(x + 1) {
            for j in (y - 1)...(y + 1) {
                for index in grid[Self.cell(i, j)] ?? [] {
                    let s = segments[Int(index)]
                    let d = Self.distance(lat, lon, to: s)
                    if d <= limit, d < found[Int(s.entry)] ?? .infinity { found[Int(s.entry)] = d }
                }
            }
        }
        return found
    }

    // MARK: Lists and search

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "de_AT"))
    }

    /// "Sölden" as somebody types it without an umlaut: "soelden".
    private static func spelled(_ s: String) -> String {
        fold([("ä", "ae"), ("ö", "oe"), ("ü", "ue"), ("ß", "ss")].reduce(s.lowercased().precomposedStringWithCanonicalMapping) {
            $0.replacingOccurrences(of: $1.0, with: $1.1)
        })
    }

    /// Every spelling. Only to compare with, a name is always shown as it is written on the map.
    private static func searchable(_ s: String) -> String {
        let name = s.replacingOccurrences(of: "\u{200B}", with: "")
        // St. and Sankt are both kept, so that every letter typed of either finds the place
        let short = name.replacingOccurrences(of: "Sankt ", with: "St. ")
        let full = short.replacingOccurrences(of: #"\bSt\. ?"#, with: "Sankt ", options: .regularExpression)
        var texts = [String]()
        for text in [short, full].flatMap({ [fold($0), spelled($0)] }) where !texts.contains(text) { texts.append(text) }
        return texts.joined(separator: "\n")
    }

    private static func words(_ text: String) -> [[String]] {
        text.replacingOccurrences(of: "\u{200B}", with: "").split(whereSeparator: \.isWhitespace)
            .map(String.init).map { [fold($0), spelled($0)] }
    }

    private static func has(_ words: [[String]], in text: String) -> Bool { words.allSatisfy { $0.contains { text.contains($0) } } }

    /// Areas with every word of `text` in their name, sorted by name.
    public func searchAreas(_ text: String) -> [Int] {
        let words = Self.words(text)
        guard !words.isEmpty else { return [] }
        return areas.indices.filter { Self.has(words, in: foldedAreas[$0]) }
            .sorted { areas[$0].name.localizedStandardCompare(areas[$1].name) == .orderedAscending }
    }

    /// Named pistes and lifts. Every word of `text` has to be in the number, the name or the area; an exact number comes
    /// first. With an empty text everything of `area`, sorted by number.
    public func search(_ text: String, area: Int? = nil, lifts: Bool? = nil, limit: Int = .max) -> [Entry] {
        let words = Self.words(text)
        if words.isEmpty && area == nil { return [] }
        let hits = entries.filter { e in
            guard e.isNamed, area == nil || e.area == area, lifts == nil || e.isLift == lifts else { return false }
            if words.isEmpty { return true }
            return Self.has(words, in: folded[e.id].text)
        }
        let exact = words.map { $0[0] }.joined(separator: " ")
        return Array(hits.sorted { a, b in
            let x = folded[a.id].ref == exact, y = folded[b.id].ref == exact
            if x != y { return x }
            let order = a.ref.compare(b.ref, options: .numeric)
            if a.ref.isEmpty != b.ref.isEmpty { return b.ref.isEmpty }
            return order != .orderedSame ? order == .orderedAscending : (a.name, a.id) < (b.name, b.id)
        }.prefix(limit))
    }

    /// Metres from a position to the closest line of each area.
    public func distances(lat: Double, lon: Double) -> [Int: Double] {
        var best: [Int: Double] = [:]
        for s in segments {
            guard let area = entries[Int(s.entry)].area else { continue }
            let d = Self.distance(lat, lon, to: s)
            if d < best[area] ?? .infinity { best[area] = d }
        }
        return best
    }

    public func nearestArea(lat: Double, lon: Double) -> (area: Int, distance: Double)? {
        distances(lat: lat, lon: lon).min { $0.value < $1.value }.map { ($0.key, $0.value) }
    }

    // MARK: Shapes

    public struct Place: Equatable, Sendable {
        public var lat, lon: Double
        public init(lat: Double, lon: Double) { self.lat = lat; self.lon = lon }
    }

    /// The lines of one piste or lift, to draw on the map.
    public func shape(of entry: Int) -> [[Place]] {
        var lines: [[Place]] = []
        for s in segments where s.entry == Int32(entry) {
            let a = Place(lat: s.aLat, lon: s.aLon), b = Place(lat: s.bLat, lon: s.bLon)
            if lines.last?.last == a { lines[lines.count - 1].append(b) } else { lines.append([a, b]) }
        }
        return lines
    }

    /// South west and north east corner, at least about 200 m apart. nil without a point.
    public static func bounds(_ lines: [[Place]]) -> (sw: Place, ne: Place)? {
        let all = lines.flatMap { $0 }
        guard let s = all.map(\.lat).min(), let n = all.map(\.lat).max(),
              let w = all.map(\.lon).min(), let e = all.map(\.lon).max() else { return nil }
        let lat = max(0, 0.002 - (n - s)) / 2, lon = max(0, 0.003 - (e - w)) / 2
        return (Place(lat: s - lat, lon: w - lon), Place(lat: n + lat, lon: e + lon))
    }

    // MARK: Tracks

    public struct Visit: Equatable, Sendable {
        /// Area of the run, nil if unclear.
        public var area: Int?
        /// Named pistes the track went along.
        public var pistes: Set<Int>
    }

    static let maxAccuracy = 25.0       // m, worse positions say nothing about a piste
    static let onPiste = 25.0           // m from the centre line
    static let clearance = 8.0          // m by which the next piste has to be further away
    static let step = 50.0              // m between the two fixes that give the direction
    static let alignment = 0.85         // share of a step that has to lead along the piste, about 30 degrees
    static let maxMisses = 8            // positions beside the piste, or unclear, before a stretch ends

    /// Metres that have to be skied along a piste: a useful length, and on long pistes a quarter of it, at most 500 m.
    static func needed(length: Double) -> Double { max(min(170, max(80, 0.6 * length)), min(0.25 * length, 500)) }

    /// The closest point of an entry to a position that lies on or near it.
    private func foot(_ lat: Double, _ lon: Double, on entry: Int) -> (lat: Double, lon: Double)? {
        var best: (d: Double, lat: Double, lon: Double)?
        let x = Self.column(lon), y = Self.row(lat)
        let kx = cos(lat * .pi / 180)
        for i in (x - 1)...(x + 1) {
            for j in (y - 1)...(y + 1) {
                for index in grid[Self.cell(i, j)] ?? [] where segments[Int(index)].entry == Int32(entry) {
                    let s = segments[Int(index)]
                    let dx = (s.bLon - s.aLon) * kx, dy = s.bLat - s.aLat, l = dx * dx + dy * dy
                    let t = l > 0 ? min(max(((lon - s.aLon) * kx * dx + (lat - s.aLat) * dy) / l, 0), 1) : 0
                    let at = (lat: s.aLat + t * (s.bLat - s.aLat), lon: s.aLon + t * (s.bLon - s.aLon))
                    let d = Self.distance(lat, lon, at.lat, at.lon)
                    if d < best?.d ?? .infinity { best = (d, at.lat, at.lon) }
                }
            }
        }
        return best.map { ($0.lat, $0.lon) }
    }

    public func visit(_ track: [TrackPoint]) -> Visit {
        var fixes: [(t: Double, lat: Double, lon: Double)] = []
        for p in track where p.hasPosition && (p.accuracy ?? 0) <= Self.maxAccuracy {
            // several points share one position, see TrackPoint.fixTime
            if let last = fixes.last, last.lat == p.lat && last.lon == p.lon { continue }
            fixes.append((p.fixTime ?? p.t, p.lat, p.lon))
        }
        var votes: [Int: Int] = [:]
        var along: [Int: Double] = [:]      // metres skied in the direction of each piste
        var chain: (entry: Int, lat: Double, lon: Double, lastT: Double, lastLat: Double, lastLon: Double, misses: Int)?
        for f in fixes {
            let around = near(f.lat, f.lon, 150)
            if let area = around.filter({ entries[$0.key].area != nil }).min(by: { $0.value < $1.value }).flatMap({ entries[$0.key].area }) {
                votes[area, default: 0] += 1
            }
            let pistes = around.filter { !entries[$0.key].isLift }.sorted { $0.value < $1.value }
            var match: Int?
            if let first = pistes.first, first.value <= Self.onPiste,
               pistes.count == 1 || pistes[1].value - first.value >= Self.clearance { match = first.key }
            if let c = chain, f.t - c.lastT > 10 || Self.distance(c.lastLat, c.lastLon, f.lat, f.lon) > 200 { chain = nil }
            if let match, let c = chain, c.entry == match {
                chain = (match, c.lat, c.lon, f.t, f.lat, f.lon, 0)
                // Over a whole step the track has to lead along the piste: crossing it moves hardly anything along it,
                // and standing still with a jumping position never makes a step.
                let moved = Self.distance(c.lat, c.lon, f.lat, f.lon)
                if moved >= Self.step {
                    if let a = foot(c.lat, c.lon, on: match), let b = foot(f.lat, f.lon, on: match),
                       Self.distance(a.lat, a.lon, b.lat, b.lon) >= Self.alignment * moved {
                        along[match, default: 0] += moved
                    }
                    chain = (match, f.lat, f.lon, f.t, f.lat, f.lon, 0)
                }
            } else if let c = chain, c.misses < Self.maxMisses {
                chain?.misses += 1
            } else {
                chain = match.map { ($0, f.lat, f.lon, f.t, f.lat, f.lon, 0) }
            }
        }
        let ridden = Set(along.filter { entries[$0.key].isNamed && $0.value >= Self.needed(length: entries[$0.key].length) }.keys)
        let top = votes.max { $0.value < $1.value }
        let area = top.flatMap { $0.value * 2 > fixes.count ? $0.key : nil }
        return Visit(area: area, pistes: ridden.filter { area != nil && entries[$0].area == area })
    }

    static let maxFixGap = 3.0          // s, between two positions and at both ends of a stretch of time

    /// The one named piste on which the whole stretch from `start` to `end` (clock of the track) was skied. Stricter than
    /// `visit`: every position has to lie on that piste and clearly beside every other one. nil for anything else.
    public func pisteOfWhole(_ track: [TrackPoint], from start: Double, to end: Double) -> Int? {
        let window = track.filter { $0.t >= start && $0.t <= end }
        var fixes: [(t: Double, lat: Double, lon: Double)] = []
        for p in window {
            guard p.hasPosition, (p.accuracy ?? 0) <= Self.maxAccuracy else { return nil }
            if let last = fixes.last, last.lat == p.lat && last.lon == p.lon { continue }
            fixes.append((p.fixTime ?? p.t, p.lat, p.lon))
        }
        guard let first = fixes.first, let last = fixes.last, first.t <= start + Self.maxFixGap, last.t >= end - Self.maxFixGap,
              zip(fixes, fixes.dropFirst()).allSatisfy({ $1.t > $0.t && $1.t - $0.t <= Self.maxFixGap }) else { return nil }
        var piste: Int?
        for f in fixes {
            let around = near(f.lat, f.lon, 150).filter { !entries[$0.key].isLift }.sorted { $0.value < $1.value }
            guard let closest = around.first, closest.value <= Self.onPiste,
                  around.count == 1 || around[1].value - closest.value >= Self.clearance,
                  piste == nil || piste == closest.key else { return nil }
            piste = closest.key
        }
        // along the piste, not across it
        let moved = Self.distance(first.lat, first.lon, last.lat, last.lon)
        guard let piste, entries[piste].isNamed, moved >= Self.step,
              let a = foot(first.lat, first.lon, on: piste), let b = foot(last.lat, last.lon, on: piste),
              Self.distance(a.lat, a.lon, b.lat, b.lon) >= Self.alignment * moved else { return nil }
        return piste
    }

    public struct Progress: Equatable, Sendable {
        public var days = 0, runs = 0
        /// Metres of descent, 0 if none was measured.
        public var descent = 0.0
        public var ridden: Set<Int> = []
        public var lastDay: Date?
        public init() {}
    }

    public static func progress(_ runs: [(start: Date, descent: Double, visit: Visit)], calendar: Calendar = .current) -> [Int: Progress] {
        var result: [Int: Progress] = [:]
        var days: [Int: Set<Date>] = [:]
        for run in runs {
            guard let area = run.visit.area else { continue }
            var p = result[area] ?? Progress()
            p.runs += 1
            if run.descent.isFinite && run.descent > 0 { p.descent += run.descent }
            p.ridden.formUnion(run.visit.pistes)
            days[area, default: []].insert(calendar.startOfDay(for: run.start))
            p.days = days[area]?.count ?? 0
            p.lastDay = max(p.lastDay ?? run.start, run.start)
            result[area] = p
        }
        return result
    }

    /// Named pistes of an area, the number to compare `Progress.ridden` with.
    public func pisteCount(area: Int) -> Int { pisteCounts.indices.contains(area) ? pisteCounts[area] : 0 }
}
