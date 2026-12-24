import Foundation
import MosFusion

/// A score on a friend card with the time it was skied. Not the time the card was made, shared or imported.
public struct CrewResult: Codable, Equatable, Sendable {
    public var score: Int
    public var date: Date
    public init(score: Int, date: Date) { self.score = score; self.date = date }

    /// Scores of 1 to 160 that each beat every later one.
    static let most = 160

    /// The results for a friend card: those that may be compared with `RunSummary.comparableScores` of the same runs.
    /// `runs` in order of time, the oldest first, each with the time it was skied.
    public static func comparable(_ runs: [(summary: RunSummary, date: Date)]) -> [CrewResult] {
        let group = runs.map(\.summary).comparableGroup
        return newestBests(runs.compactMap { run in
            guard run.summary.scoreGroup == group, let score = run.summary.altoIQ else { return nil }
            return CrewResult(score: score, date: run.date)
        })
    }

    /// The results that are needed to know the best score since any point in time: from the newest one back,
    /// each time somebody had done better than everything after it. Newest first, the last one is the best of all.
    public static func newestBests(_ all: [CrewResult]) -> [CrewResult] {
        var best = 0
        return all.sorted { ($0.date, $0.score) > ($1.date, $1.score) }.filter {
            guard $0.score > best else { return false }
            best = $0.score
            return true
        }
    }
}

/// Which time a friends list looks at. Rolling windows back from now.
public enum CrewPeriod: CaseIterable, Sendable {
    case all, day, month
    public var title: String {
        switch self {
        case .all: return "All time"
        case .day: return "Last 24 hours"
        case .month: return "Last 30 days"
        }
    }
    var seconds: Double? {
        switch self {
        case .all: return nil
        case .day: return 24 * 3600
        case .month: return 30 * 24 * 3600
        }
    }
}

public extension CrewEntry {
    /// The score of this card in `period`, 0 without one. A score of unknown date only counts for all time.
    func score(rough: Bool, in period: CrewPeriod, now: Date = Date()) -> Int {
        guard let seconds = period.seconds else { return rough ? moguls : msi }
        let from = now.addingTimeInterval(-seconds), to = now.addingTimeInterval(CrewImport.clockTolerance)
        return (rough ? mogulsResults : msiResults)?.filter { $0.date >= from && $0.date <= to }.map(\.score).max() ?? 0
    }

    /// When the score of `score(rough:in:now:)` was skied. nil if the card does not say.
    func scoreDate(rough: Bool, in period: CrewPeriod, now: Date = Date()) -> Date? {
        let wanted = score(rough: rough, in: period, now: now)
        guard wanted > 0 else { return nil }
        let from = period.seconds.map { now.addingTimeInterval(-$0) } ?? .distantPast
        return (rough ? mogulsResults : msiResults)?.filter { $0.score == wanted && $0.date >= from }.map(\.date).max()
    }

    /// Why a card shows no score for a period.
    func missingScore(rough: Bool, in period: CrewPeriod) -> String {
        if period != .all, (rough ? moguls : msi) > 0, (rough ? mogulsResults : msiResults) == nil {
            return "This card does not say when the score was skied. Ask for a new file."
        }
        return period == .all ? "No score on this card." : "No score in this time on this card."
    }
}
