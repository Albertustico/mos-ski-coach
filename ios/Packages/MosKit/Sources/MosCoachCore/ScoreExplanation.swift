import Foundation
import MosFusion

/// What stands behind the Alto:IQ of a run. The details beside a score show the same turns it was made from, or say which
/// others they show. It calculates no score of its own.
public struct ScoreExplanation: Sendable {
    public enum Scope: Equatable, Sendable {
        /// Exactly the turns of the score, as positions in the run.
        case scored(Range<Int>)
        /// The run has no score, or one of an early version that was the mean of all turns.
        case wholeRun
        /// The run has a score, but its turns are not all there any more or do not fit it. All turns are shown instead.
        case scoredTurnsMissing
        /// One single turn, which is only an estimate and no Alto:IQ of a run.
        case turn
    }

    public let scope: Scope
    /// The turns every value beside the score is made from.
    public let turns: [TurnMetrics]
    public let style: TurnStyle?
    /// nil if this version of the app does not know how the score was weighed, or if there is none.
    private let contract: ScoreContract?
    private let quality: TurnQuality?
    private let version: String?

    /// `turns`: all turns of the run in order of time, rejected ones included.
    public init(_ summary: RunSummary, turns all: [TurnMetrics]) {
        version = summary.scoreVersion
        quality = summary.scoredQuality
        guard summary.altoIQ != nil, let score = summary.score else {
            scope = .wholeRun; turns = all; style = nil; contract = nil
            return
        }
        style = score.style
        let own = ScoreContract.of(score.style)
        contract = score.version == AltoScore.currentVersion && score.contract == own.id ? own : nil
        let range = score.turnRange
        if range.lowerBound >= 0, range.upperBound <= all.count, Self.made(score, of: all[range]) {
            scope = .scored(range); turns = Array(all[range])
        } else {
            scope = .scoredTurnsMissing; turns = all
        }
    }

    /// A single turn always counts with the standard weights. `version` is that of its run, nil in old ones.
    public init(turn: TurnMetrics, version: String?) {
        scope = .turn; turns = [turn]; style = nil
        self.version = version
        quality = turn.reliable == true ? turn.quality : nil
        contract = quality != nil && version == AltoScore.currentVersion ? .standard : nil
    }

    /// Whether these are still the turns the score was made from.
    private static func made(_ score: AltoScore, of turns: ArraySlice<TurnMetrics>) -> Bool {
        guard let first = turns.first, let last = turns.last, turns.allSatisfy({ $0.reliable == true && $0.quality != nil }),
              abs(first.start - score.start) < 0.01, abs(last.end - score.end) < 0.01,
              let q = AltoScore.quality(of: turns, version: score.version) else { return false }
        return zip([q.balance, q.edging, q.rotary, q.rhythm], [score.quality.balance, score.quality.edging, score.quality.rotary, score.quality.rhythm])
            .allSatisfy { abs($0 - $1) < 0.01 }
    }

    /// "Turns 5 to 12 of the run, the 8 behind the score. Short turns, score version best8.4."
    public var scopeText: String {
        let shown = version.map { ", score version " + ($0.split(separator: ".", maxSplits: 1).last.map(String.init) ?? $0) } ?? ", earlier score version"
        switch scope {
        case .scored(let range):
            return "Turns \(range.lowerBound + 1) to \(range.upperBound) of the run, the \(range.count) behind the score. \(style.map(\.title) ?? "")\(shown)."
        case .wholeRun:
            return quality == nil ? "All turns of the run. There is no score." : "All turns of the run\(shown). This score was the mean of the whole run."
        case .scoredTurnsMissing:
            return "All turns of the run, not only the 8 behind the score: those cannot be matched any more."
        case .turn:
            return "Only this turn. An estimate, not the \(ScoreName.title) of a run."
        }
    }

    /// The kind of turn that decides which parts are listed. With a score it is the style of the score.
    public var discipline: Discipline? { style.map { Discipline($0) } ?? TechniqueLayout.discipline(of: turns) }
    public var layoutText: String {
        if let discipline { return "Parts for \(discipline.rawValue.lowercased()) turns" }
        return (style == .medium ? "Medium turns" : "No single kind of turn recognised") + ", parts for carved turns"
    }

    /// Points of one of the four parts (`Metric.pillars`) in the score and the most it can give. The four add up to the
    /// score, apart from rounding. nil where the weights are not known.
    public func points(_ part: Int) -> (points: Double, most: Double)? {
        guard let contract, let quality else { return nil }
        let weights = [contract.balance, contract.edging, contract.rotary, contract.rhythm]
        let values = [quality.balance, quality.edging, quality.rotary, quality.rhythm]
        guard weights.indices.contains(part), values[part].isFinite else { return nil }
        return (1.6 * weights[part] * values[part], 160 * weights[part])
    }
    /// "Counts 25%: 24.0 of 40 points"
    public func pointsText(_ part: Int) -> String? {
        if part == 3, quality?.rhythmKnown == false { return points(part) == nil ? nil : "Not measured in this turn, counts as a neutral 50" }
        return points(part).map { "Counts \(Int(($0.most / 1.6).rounded()))%: \(String(format: "%.1f", $0.points)) of \(Int($0.most.rounded())) points" }
    }

    /// "Counts in Rotary · 8 of 8 turns". What the value has to do with the score, only where its version is known, and
    /// how many of the turns have it.
    public func note(_ item: TechniqueLayout.Item) -> String {
        if case .notMeasured = item { return ScoreRole.notMeasured.text }
        let count = turns.filter { item.value([$0]) != nil }.count
        let role = quality != nil && version == AltoScore.currentVersion ? item.role.text : nil
        let known = scope == .turn ? nil : "\(count) of \(turns.count) turns"
        return [role, known].compactMap { $0 }.joined(separator: " · ")
    }
}

/// What a value has to do with the Alto:IQ, read from `TurnQuality.evaluate`. Change it together with that.
public enum ScoreRole: Equatable, Sendable {
    /// Goes into this part of the score, which can be another one than it is listed under.
    case counts(part: Int)
    /// The part looks at the same movement but works it out differently.
    case related(part: Int)
    case shownOnly, notMeasured

    public var text: String {
        switch self {
        case .counts(let i): return "Counts in \(Metric.pillars[i])"
        case .related(let i): return "Not counted itself, close to \(Metric.pillars[i])"
        case .shownOnly: return "Shown only, not in the score"
        case .notMeasured: return "Not measurable"
        }
    }
}

public extension TechniqueLayout.Item {
    var role: ScoreRole {
        switch self {
        case .metric(let metric): return metric.role
        case .smoothness, .heldEdge: return .shownOnly
        case .peakG: return .related(part: 1)   // the load before the fall line, not the peak
        case .notMeasured: return .notMeasured
        }
    }
}

public extension Metric {
    var role: ScoreRole {
        switch self {
        case .angle, .early, .shape: return .counts(part: 1)
        case .parallel, .similarity: return .counts(part: 2)
        case .transition: return .counts(part: 3)
        case .centered: return .related(part: 0)
        case .duration, .rhythm: return .related(part: 3)
        case .stability, .pressure, .separation, .sync, .rotation: return .shownOnly
        }
    }
}

/// What the rider usually does: the median over their own other runs with the same style, terrain, snow and score version.
/// Not a target and no comparison with other skiers.
public struct PersonalReference: Sendable {
    /// A chosen minimum, no proof of anything.
    public static let runsNeeded = 5
    private struct Context: Equatable { let style: TurnStyle, uneven: Bool, snow: PisteSnow, version: String }

    /// Only the runs behind a value count for it, so the number can differ between values.
    private let runs: [(start: Date, turns: [TurnMetrics])]

    /// nil if the context of the shown run is not fully known or fewer than `runsNeeded` others match it.
    /// `others` without the shown run.
    public init?(for shown: PisteRunInput, others: [PisteRunInput]) {
        guard let own = Self.scored(shown) else { return nil }
        var seen: Set<String> = [shown.id]
        runs = others.compactMap { run in
            guard run.summary.countsInTotals, run.summary.interrupted != true, seen.insert(run.id).inserted,
                  let other = Self.scored(run), other.context == own.context else { return nil }
            return (run.start, other.turns)
        }
        guard runs.count >= Self.runsNeeded else { return nil }
    }

    private static func scored(_ run: PisteRunInput) -> (context: Context, turns: [TurnMetrics])? {
        guard let score = run.summary.score, let uneven = score.uneven else { return nil }
        let decoder = JSONDecoder()
        let e = ScoreExplanation(run.summary, turns: run.turns.compactMap { try? decoder.decode(TurnMetrics.self, from: $0) }.sorted { $0.start < $1.start })
        guard case .scored = e.scope, let snow = PisteSnow(noted: run.notedSnow, turns: e.turns) else { return nil }
        return (Context(style: score.style, uneven: uneven, snow: snow, version: score.version), e.turns)
    }

    /// Only runs where all scored turns have the value. nil with too few of them, and for values nobody should ski for.
    public func usual(_ metric: Metric) -> (value: Double, runs: Int, from: Date, to: Date)? {
        guard metric != .angle, metric != .duration else { return nil }
        let known = runs.filter { run in run.turns.allSatisfy { metric.reading($0)?.isFinite == true } }
        guard known.count >= Self.runsNeeded, let from = known.map(\.start).min(), let to = known.map(\.start).max() else { return nil }
        return (median(known.compactMap { metric.meanValue($0.turns) }), known.count, from, to)
    }
}
