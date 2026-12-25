import Foundation
import MosFusion
import MosMapCore

/// Values per turn that are not one of the coaching metrics.
public enum TurnFigure: Hashable, Sendable {
    case iq, pillar(Int), skill(SkiSkill), tempo, release, peakG, pitch, surface, lean, smoothness, heldEdge, bootTurn, distance

    /// The track is only needed for the weight release.
    public func reading(_ m: TurnMetrics, _ track: [TrackPoint] = []) -> Double? {
        let value: Double?
        switch self {
        case .iq: value = m.reliable == true ? m.quality.map { Double($0.iq) } : nil
        case .pillar(let i): value = m.reliable == true && (i != 3 || m.quality?.rhythmKnown != false) ? m.quality.map { [$0.balance, $0.edging, $0.rotary, $0.rhythm][i] } : nil
        case .skill(let s): value = s.measurement(m)
        case .tempo: value = m.reliable == true && m.duration > 0 ? 60 / m.duration : nil
        case .release: value = releaseEstimate(turns: [m], samples: track)
        case .peakG: value = m.reliable == true ? m.gPeak : nil
        case .pitch: value = m.reliable == true ? m.prediction?.grade : nil
        case .surface: value = m.reliable != true || m.prediction?.terrainLabel == nil ? nil : m.prediction?.surfaceConfidence.map(Double.init)
        case .lean: value = m.inclination
        case .smoothness: value = m.reliable == true ? m.edgingSmoothness?.value : nil
        case .heldEdge: value = m.reliable == true ? m.heldEdge : nil
        case .bootTurn: value = m.reliable == true ? m.bootTurn : nil
        case .distance: value = m.distance
        }
        return value.flatMap { $0.isFinite ? $0 : nil }
    }
}

/// The values behind one bar chart or season line.
public extension TurnFigure {
    /// Mean of the turns that have this value, nil if none has.
    func mean(_ rows: [TurnMetrics]) -> Double? {
        let values = rows.compactMap { reading($0) }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}

public enum ChartScale {
    /// The next round number above the highest value.
    public static func limit(_ highest: Double) -> Double {
        guard highest > 0, highest.isFinite else { return 1 }
        let base = pow(10, floor(log10(highest)))
        return ([1, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10].first { $0 * base >= highest } ?? 10) * base
    }
}

/// The part of a chart that belongs to the next level of a skill. The levels are Alto's own, not values of other skiers.
public struct SkillGoal: Equatable, Sendable {
    public let skill: SkiSkill
    public let level: Int
    public let value: Double

    /// Edge angle and G-force get no goal, because nobody should ski for a higher number there.
    public static func of(_ skill: SkiSkill?, average: Double?, trained: Int?) -> SkillGoal? {
        guard let skill, skill.leveled, let average, average.isFinite else { return nil }
        let level = trained ?? min(30, skill.level(average) + 1)
        return skill.target(level).map { SkillGoal(skill: skill, level: level, value: $0) }
    }
}

public extension Metric {
    /// Skill whose level is measured with exactly this value.
    var skill: SkiSkill? {
        switch self {
        case .parallel: return .parallel
        case .early: return .grip
        default: return nil
        }
    }
}

/// The turns of the rated runs of one ski day.
public struct TurnDay: Identifiable, Sendable {
    public let id: Date
    public let rows: [TurnMetrics]
    /// Turns whose scores were made in the same way as those of the newest run, see `ScoreVersions`.
    public let scored: [TurnMetrics]

    /// Oldest day first. The caller passes only rated runs that count; runs without technique are not zero.
    public static func group(_ runs: [(start: Date, version: String?, turns: [TurnMetrics])], calendar: Calendar = .current) -> [TurnDay] {
        let current = Set(ScoreVersions.latest(Array(runs.indices), date: { runs[$0].start }, version: { runs[$0].version }))
        var rows = [Date: [TurnMetrics]](), scored = [Date: [TurnMetrics]]()
        for (i, run) in runs.enumerated() {
            let day = calendar.startOfDay(for: run.start)
            rows[day, default: []] += run.turns
            if current.contains(i) { scored[day, default: []] += run.turns }
        }
        return rows.map { TurnDay(id: $0.key, rows: $0.value, scored: scored[$0.key] ?? []) }.sorted { $0.id < $1.id }
    }
}

public extension TurnFigure {
    /// Value of one ski day in the line over a season. Scores of an older version are no part of it.
    func seasonMean(_ day: TurnDay) -> Double? {
        switch self {
        case .iq, .pillar: return mean(day.scored)
        case .tempo: return TurnAverages.tempo(day.rows.filter { $0.reliable == true }.map(\.duration))
        case .smoothness: return EdgingSmoothness.of(day.rows)?.value
        default: return mean(day.rows)
        }
    }
}
