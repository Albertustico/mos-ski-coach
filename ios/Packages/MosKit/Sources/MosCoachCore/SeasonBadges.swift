import Foundation
import MosFusion

/// Badges that begin again with every season. Values of all seasons (best series, best symmetry) are kept somewhere else.
public enum SeasonBadge: String, CaseIterable, Codable, Sendable {
    case vertical, club, symmetry, evenTurns, rhythm
    public var title: String {
        switch self {
        case .vertical: return "10,000 vertical metres"
        case .club: return "\(ScoreName.title) Club, 120"
        case .symmetry: return "98 % symmetry"
        case .evenTurns: return "10 controlled turns in a row, even edges"
        case .rhythm: return "30 s Rhythm & Carve"
        }
    }
}

/// Which badge was earned in which season, with its day. Written when it is earned. A best value without a day, from before this
/// existed, belongs to no season and earns nothing. Stored in "seasonBadges.v1".
public struct SeasonBadges: Codable, Equatable, Sendable {
    private var days = [String: [String: Date]]()
    public init() {}
    /// `season`: first year, see `SeasonCalendar`.
    public func day(_ badge: SeasonBadge, season: Int) -> Date? { days[String(season)]?[badge.rawValue] }
    public func count(season: Int) -> Int { SeasonBadge.allCases.filter { day($0, season: season) != nil }.count }
    /// Earlier seasons with a badge, the newest first.
    public func earlier(than season: Int) -> [Int] { days.keys.compactMap(Int.init).filter { $0 < season }.sorted(by: >) }

    /// The first day of a season stays, also if a run is deleted later. false: nothing new.
    @discardableResult public mutating func earn(_ badge: SeasonBadge, at date: Date, calendar: Calendar = .ski) -> Bool {
        let season = SeasonCalendar.year(of: date, calendar: calendar)
        if let known = day(badge, season: season), known <= date { return false }
        days[String(season), default: [:]][badge.rawValue] = date
        return true
    }
    /// What the saved runs prove, each run for the season it was skied in, whenever it is added.
    @discardableResult public mutating func earn(from runs: [(start: Date, summary: RunSummary)], calendar: Calendar = .ski) -> Bool {
        var vertical = [Int: Double](), new = false
        for run in runs.sorted(by: { $0.start < $1.start }) where run.summary.countsInTotals {
            let season = SeasonCalendar.year(of: run.start, calendar: calendar), before = vertical[season] ?? 0
            vertical[season] = before + run.summary.descent
            if before < 10_000, before + run.summary.descent >= 10_000 { new = earn(.vertical, at: run.start, calendar: calendar) || new }
            if run.summary.interrupted != true, run.summary.altoIQ ?? 0 >= 120 { new = earn(.club, at: run.start, calendar: calendar) || new }
        }
        return new
    }
}
