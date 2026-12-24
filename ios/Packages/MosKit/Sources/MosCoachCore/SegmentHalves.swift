import Foundation
import MosFusion

/// The first against the second half, by time, of one unbroken stretch of turns of one style (`SkillSegment`).
/// It describes what the boots did. It is no score, names no cause and says nothing about the upper or lower slope.
public struct SegmentHalves: Equatable, Sendable {
    public static let turnsPerHalf = 4
    /// Values that nobody should be pushed to raise (edge angle, G-force, pace) are left out.
    public static let metrics: [Metric] = [.similarity, .parallel, .early, .shape]

    public let metric: Metric
    /// Median of the turns of each half.
    public let first, second: Double
    public let firstTurns, secondTurns: Int

    /// nil unless every turn has the value, none is missing in between and each half has `turnsPerHalf`.
    public init?(_ turns: [TurnMetrics], metric: Metric) {
        guard Self.metrics.contains(metric), let start = turns.first?.start, let end = turns.last?.end,
              zip(turns, turns.dropFirst()).allSatisfy({ $1.start > $0.start && $1.start - $0.end <= SkillSegment.longestGap }) else { return nil }
        let values = turns.compactMap { metric.reading($0) }.filter(\.isFinite)
        guard values.count == turns.count else { return nil }
        let middle = (start + end) / 2
        let split = turns.prefix { $0.start + $0.duration / 2 <= middle }.count
        guard split >= Self.turnsPerHalf, turns.count - split >= Self.turnsPerHalf else { return nil }
        self.metric = metric
        first = median(Array(values.prefix(split)))
        second = median(Array(values.dropFirst(split)))
        firstTurns = split
        secondTurns = turns.count - split
    }
}
