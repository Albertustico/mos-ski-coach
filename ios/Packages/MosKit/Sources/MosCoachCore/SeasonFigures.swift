import Foundation
import MosFusion
import MosMapCore

// What the season, day and profile screens work out from the stored runs.

/// A season runs from July to June and is named after its first year.
public enum SeasonCalendar {
    public static func start(of year: Int, calendar: Calendar = .ski) -> Date {
        calendar.date(from: DateComponents(year: year, month: 7, day: 1)) ?? .distantPast
    }
    public static func year(of date: Date, calendar: Calendar = .ski) -> Int {
        let c = calendar.dateComponents([.year, .month], from: date)
        return (c.year ?? 0) - ((c.month ?? 1) < 7 ? 1 : 0)
    }
    public static func name(_ year: Int) -> String { String(format: "Season %02d | %02d", year % 100, (year + 1) % 100) }
    /// The seasons behind the arrows of the home screen: the closest earlier one with runs, and the closest later one
    /// with runs or the current one. nil: no arrow.
    public static func neighbours(of year: Int, seasonsWithRuns: [Int], current: Int) -> (earlier: Int?, later: Int?) {
        (seasonsWithRuns.filter { $0 < year }.max(), ([current] + seasonsWithRuns).filter { $0 > year }.min())
    }
}

public enum SeasonDays {
    /// One total for each ski day, newest day first.
    public static func split<T>(_ items: [T], calendar: Calendar = .ski, date: (T) -> Date,
                                total: ([T]) -> Double) -> [(day: Date, value: Double)] {
        Dictionary(grouping: items) { calendar.startOfDay(for: date($0)) }
            .map { (day: $0.key, value: total($0.value)) }.sorted { $0.day > $1.day }
    }
    /// The day with the highest total above 0, the latest one of equal days. nil if no day has any.
    public static func most<T>(_ items: [T], calendar: Calendar = .ski, date: (T) -> Date,
                               total: ([T]) -> Double) -> (day: Date, value: Double)? {
        split(items, calendar: calendar, date: date, total: total).reduce(nil) { best, day in
            day.value > (best?.value ?? 0) ? day : best
        }
    }
}

public enum ScoreVersions {
    /// The scores that may be compared with each other: those made in the same way as the newest of the set. Scores of
    /// another version keep their value and stay visible, but they are no part of a best value, a trend or a ranking.
    public static func latest<T>(_ items: [T], date: (T) -> Date, version: (T) -> String?) -> [T] {
        guard let newest = items.max(by: { date($0) < date($1) }) else { return [] }
        let wanted = version(newest)
        return items.filter { version($0) == wanted }
    }
}

public enum ScoreHistory {
    /// Which runs the line of the score history shows: up to `limit` scored runs of the same group as the latest one,
    /// oldest first, as positions in `runs`. A run the rider does not count is left out.
    public static func line(_ runs: [(start: Date, summary: RunSummary)], limit: Int = 20) -> [Int] {
        let scored = runs.indices.filter { runs[$0].summary.altoIQ != nil && runs[$0].summary.countsInTotals }
            .sorted { runs[$0].start < runs[$1].start }
        guard let last = scored.last else { return [] }
        let group = runs[last].summary.scoreGroup
        return Array(scored.filter { runs[$0].summary.scoreGroup == group }.suffix(limit))
    }
}

public extension RunSummary {
    /// Technique and score may be shown and compared: measured with both boots and without a data gap.
    var rated: Bool { measured && hasGap != true }
    /// Why there is no technique and no score. nil if there is.
    var unratedReason: String? {
        if rated { return nil }
        if damaged == true { return "The saved summary of this run is damaged, so it gets no technique values and no score." }
        if phone != nil { return "Recorded with the iPhone only. Technique needs both boot sensors." }
        if turnCount == 0 { return "No turns were detected, so no technique was measured." }
        if hasGap == true { return "Part of this run was not measured reliably, so it gets no technique values and no score." }
        return "No reliable boot measurement. Edge angles and technique are unknown for this run."
    }
}

/// A turn type of the overview. The snowplow is only a suspicion, so it is no `TurnStyle`: it gets no score, no level and no best value.
public enum TurnKind: Hashable, Sendable {
    case style(TurnStyle), snowplow
    static let all = TurnStyle.allCases.map(TurnKind.style) + [.snowplow]
    public var title: String {
        switch self {
        case .style(let style): return style.title
        case .snowplow: return "Snowplow, suspected"
        }
    }
}

/// Share of each turn type. Only reliable turns have one, all others are counted as unknown.
public struct TurnTypes: Sendable {
    public struct Share: Identifiable, Equatable, Sendable {
        public let kind: TurnKind
        public let count: Int
        /// Turns per minute.
        public let tempo: Double?
        public var id: TurnKind { kind }
    }
    public let shares: [Share]
    public let total: Int
    public var unknown: Int { total - shares.reduce(0) { $0 + $1.count } }

    /// A turn between two styles has none.
    public static func kind(_ turn: TurnMetrics) -> TurnKind? {
        guard turn.reliable == true else { return nil }
        return turn.suspectsSnowplow == true ? .snowplow : turn.prediction?.style.map(TurnKind.style)
    }

    /// `total` also counts turns of runs without technique, whose rows are not in `rows`.
    public init(_ rows: [TurnMetrics], total: Int? = nil) {
        self.total = max(total ?? 0, rows.count)
        let groups = Dictionary(grouping: rows.filter { Self.kind($0) != nil }) { Self.kind($0) }
        shares = TurnKind.all.compactMap { kind in
            guard let turns = groups[kind], !turns.isEmpty else { return nil }
            return Share(kind: kind, count: turns.count, tempo: TurnAverages.tempo(turns.map(\.duration)))
        }
    }
}
