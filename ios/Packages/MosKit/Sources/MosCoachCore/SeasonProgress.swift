import Foundation
import MosFusion

/// Which stretch of time one point of a progress line stands for. A season starts in July, see `SeasonCalendar`.
public enum ProgressSpan: CaseIterable, Sendable {
    case day, month, season
    public var title: String {
        switch self {
        case .day: return "Day"
        case .month: return "Month"
        case .season: return "Season"
        }
    }
    /// First moment of the stretch that `date` lies in.
    public func start(of date: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .day: return calendar.startOfDay(for: date)
        case .month: return calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
        case .season: return SeasonCalendar.start(of: SeasonCalendar.year(of: date, calendar: calendar), calendar: calendar)
        }
    }
}

/// The best run of one stretch of time.
public struct BestRun<ID: Sendable>: Sendable {
    public let start: Date
    public let score: Int
    /// The run the score comes from.
    public let run: ID

    /// Oldest first. Only scores of the same kind of turn and score version as the latest scored run of `runs`.
    /// A stretch without such a score has no point, it is not zero. Of two equal scores the later run counts.
    public static func line(_ runs: [(id: ID, start: Date, summary: RunSummary)], by span: ProgressSpan, calendar: Calendar = .current) -> [BestRun] {
        let counted = runs.filter { $0.summary.countsInTotals }.sorted { $0.start < $1.start }
        let group = counted.map(\.summary).comparableGroup
        var best = [Date: BestRun]()
        for run in counted {
            guard run.summary.scoreGroup == group, let score = run.summary.altoIQ else { continue }
            let key = span.start(of: run.start, calendar: calendar)
            if score >= best[key]?.score ?? Int.min { best[key] = BestRun(start: key, score: score, run: run.id) }
        }
        return best.values.sorted { $0.start < $1.start }
    }
}

public extension TurnDay {
    /// As `group(_:calendar:)`, but scores only come from runs of the same kind of turn and score version as the latest scored run.
    static func comparable(_ runs: [(start: Date, summary: RunSummary, turns: [TurnMetrics])], calendar: Calendar = .current) -> [TurnDay] {
        let wanted = runs.sorted { $0.start < $1.start }.map(\.summary).comparableGroup
        var rows = [Date: [TurnMetrics]](), scored = [Date: [TurnMetrics]]()
        for run in runs {
            let day = calendar.startOfDay(for: run.start)
            rows[day, default: []] += run.turns
            if run.summary.scoreGroup == wanted { scored[day, default: []] += run.turns }
        }
        return rows.map { TurnDay(id: $0.key, rows: $0.value, scored: scored[$0.key] ?? []) }.sorted { $0.id < $1.id }
    }

    /// The days of each month or season taken together, turn by turn, so that a day with more turns weighs more.
    static func merged(_ days: [TurnDay], by span: ProgressSpan, calendar: Calendar = .current) -> [TurnDay] {
        Dictionary(grouping: days.sorted { $0.id < $1.id }) { span.start(of: $0.id, calendar: calendar) }
            .map { TurnDay(id: $0.key, rows: $0.value.flatMap(\.rows), scored: $0.value.flatMap(\.scored)) }
            .sorted { $0.id < $1.id }
    }
}
