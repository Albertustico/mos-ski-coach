import Foundation
import MosFusion

/// What a score was measured under. Two scores say something about each other only if all of it is the same.
public struct ScoreContext: Codable, Equatable, Sendable {
    /// `RunSummary.scoreVersion`
    public let version: String
    public let discipline: Discipline
    /// Kind of turn, snow and slope of the run (`RunReference.context`). nil: not clear enough.
    public let conditions: String?
    public init(version: String, discipline: Discipline, conditions: String?) {
        self.version = version; self.discipline = discipline; self.conditions = conditions
    }
    /// nil: no score, or one of an older version of the app, which cannot be compared.
    public init?(_ run: RunSummary, chosen: Discipline? = nil, conditions: String?) {
        guard run.altoIQ != nil, let score = run.score, let discipline = Discipline(score, chosen: chosen) else { return nil }
        self.init(version: score.version, discipline: discipline, conditions: conditions)
    }
    /// For "5 points up" and for reasons.
    public func comparable(to other: Self?) -> Bool { conditions != nil && self == other }
}

extension Discipline {
    /// The style of a scored window. On uneven snow nil, unless the rider was training moguls.
    init?(_ score: AltoScore, chosen: Discipline?) {
        if score.uneven == true {
            guard chosen == .moguls else { return nil }
            self = .moguls
        } else { self.init(score.style, chosen: chosen) }
    }
}

public extension Sequence where Element == RunSummary {
    /// The scores that may be compared with each other: those of the same style and score version as the latest scored run
    /// (`scoreGroup`). The runs have to be in order of time, the oldest first.
    var comparableScores: [Int] {
        let group = comparableGroup
        return filter { $0.scoreGroup == group }.compactMap(\.altoIQ)
    }
    /// The `scoreGroup` of `comparableScores`. nil without a score.
    var comparableGroup: String? { filter { $0.altoIQ != nil }.last?.scoreGroup }
    /// "Best Alto:IQ in short turns, 120." nil without a score.
    var bestScoreSentence: String? {
        guard let best = comparableScores.max() else { return nil }
        let style = filter { $0.altoIQ != nil }.last?.score?.style
        return "Best \(ScoreName.title)\(style.map { " in " + $0.title.lowercased() } ?? ""), \(best)."
    }
}

/// "Did I improve since yesterday?" The best of both days, only for one style and one score version.
public struct DayComparison: Equatable, Sendable {
    public let discipline: Discipline
    public let now, before: Int
    /// `today` newest first. The style skied last that both days have wins. nil: nothing comparable.
    public init?(today: [RunSummary], before: [RunSummary]) {
        for run in today {
            guard let c = ScoreContext(run, conditions: nil) else { continue }
            func best(_ runs: [RunSummary]) -> Int? { runs.filter { ScoreContext($0, conditions: nil) == c }.compactMap(\.altoIQ).max() }
            guard let a = best(today), let b = best(before) else { continue }
            discipline = c.discipline; now = a; self.before = b
            return
        }
        return nil
    }
}

/// Best scores of the runs, for each style and score version on its own.
public struct RunBests: Codable, Equatable, Sendable {
    private var best: [String: Int] = [:]
    public init() {}
    private static func key(_ c: ScoreContext) -> String { c.version + "/" + c.discipline.rawValue }
    public subscript(context: ScoreContext) -> Int? { best[Self.key(context)] }
    /// Returns the best score before this run, nil for the first one of this style.
    @discardableResult public mutating func record(_ iq: Int, _ context: ScoreContext) -> Int? {
        let before = self[context]
        best[Self.key(context)] = max(before ?? iq, iq)
        return before
    }
}

public extension LiftReview {
    /// Fills in the record of the same style. Without a context nothing is claimed.
    mutating func compare(with bests: inout RunBests) {
        recordBefore = nil
        personalBest = nil
        guard let context else { return }
        recordBefore = bests.record(iq, context)
        personalBest = recordBefore.map { iq > $0 } ?? false
    }
    /// One sentence about the record, always with the style. nil: there is no comparable record.
    func recordLines() -> [String] {
        guard let before = recordBefore, let style = context?.discipline.rawValue.lowercased() else { return [] }
        let gap = before - iq
        if gap > 0 { return ["Your best for \(style) is \(before).", "\(gap) points to your best for \(style)."] }
        if gap == 0 { return ["You matched your best for \(style)."] }
        return ["You beat your best for \(style) by \(-gap).", "New best for \(style), up \(-gap) points."]
    }
}
