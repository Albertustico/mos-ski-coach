import Foundation
import MosFusion

/// What a score was measured under. Two scores say something about each other only if all of it is the same.
public struct ScoreContext: Codable, Equatable, Sendable {
    /// `RunSummary.scoreVersion`
    public let version: String
    /// nil: medium turns. They are a style of their own, unless the rider trains carving or short turns.
    public let discipline: Discipline?
    /// Kind of turn, snow and slope of the run (`RunReference.context`). nil: not clear enough.
    public let conditions: String?
    /// `AltoScore.contract`. Medium turns of a rider who trains short ones count as short, but with the standard weights.
    public let contract: String?
    public init(version: String, discipline: Discipline?, conditions: String?, contract: String? = nil) {
        self.version = version; self.discipline = discipline; self.conditions = conditions; self.contract = contract
    }
    /// nil: no score, or one of an older version of the app, which cannot be compared.
    public init?(_ run: RunSummary, chosen: Discipline? = nil, conditions: String?) {
        guard run.altoIQ != nil, let score = run.score else { return nil }
        let discipline = Discipline(score, chosen: chosen)
        guard discipline != nil || score.style == .medium && score.uneven != true else { return nil }
        self.init(version: score.version, discipline: discipline, conditions: conditions, contract: score.contract)
    }
    /// "Carving", "Short Turns" or "Medium turns".
    public var title: String { discipline?.rawValue ?? TurnStyle.medium.title }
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
    /// `ScoreContext.title`
    public let style: String
    public let now, before: Int
    /// `today` newest first. The style skied last that both days have wins. nil: nothing comparable.
    public init?(today: [RunSummary], before: [RunSummary]) {
        for run in today {
            guard let c = ScoreContext(run, conditions: nil) else { continue }
            func best(_ runs: [RunSummary]) -> Int? { runs.filter { ScoreContext($0, conditions: nil) == c }.compactMap(\.altoIQ).max() }
            guard let a = best(today), let b = best(before) else { continue }
            style = c.title; now = a; self.before = b
            return
        }
        return nil
    }
}

/// Best scores of the runs, for each style, score version and set of weights on its own.
public struct RunBests: Codable, Equatable, Sendable {
    private var best: [String: Int] = [:]
    public init() {}
    /// The weights only where they are not those of the style, so that the best scores saved before keep their place.
    private static func key(_ c: ScoreContext) -> String {
        let other = c.contract.flatMap { $0 == (c.discipline?.contract ?? .standard).id ? nil : "/" + $0 } ?? ""
        return c.version + "/" + c.title + other
    }
    public subscript(context: ScoreContext) -> Int? { best[Self.key(context)] }
    /// Returns the best score before this run, nil for the first one of this style.
    @discardableResult public mutating func record(_ iq: Int, _ context: ScoreContext) -> Int? {
        let before = self[context]
        best[Self.key(context)] = max(before ?? iq, iq)
        return before
    }
    /// The rider has deleted `run`. If a best score was its, the best of the `remaining` runs takes the place, or none. A chosen style
    /// is not stored with a run, so every style that fits it is looked at: rather too high than a new best that is none.
    public mutating func release(_ run: RunSummary, remaining: [RunSummary]) {
        func scores(_ s: RunSummary, _ chosen: [Discipline?]) -> [String: Int] {
            guard let iq = s.altoIQ else { return [:] }
            return Dictionary(chosen.compactMap { ScoreContext(s, chosen: $0, conditions: nil).map { (Self.key($0), iq) } }, uniquingKeysWith: max)
        }
        let any = [nil] + Discipline.allCases
        // another run has the same score in this style: the record is still there
        let held = scores(run, any).filter { key, iq in best[key] == iq && !remaining.contains { scores($0, [nil])[key] == iq } }
        guard !held.isEmpty else { return }
        let others = remaining.map { scores($0, any) }
        for key in held.keys { best[key] = others.compactMap { $0[key] }.max() }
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
        guard let before = recordBefore, let style = context?.title.lowercased() else { return [] }
        let gap = before - iq
        // the last run was the best one: `change` has just said how far apart they are
        if gap != 0, previous == before { return [gap > 0 ? "Your best for \(style) is \(before)." : "New best for \(style)."] }
        if gap > 0 { return ["Your best for \(style) is \(before).", "\(points(gap)) to your best for \(style)."] }
        if gap == 0 { return ["You matched your best for \(style)."] }
        return ["You beat your best for \(style) by \(-gap).", "New best for \(style), up \(points(-gap))."]
    }
}
