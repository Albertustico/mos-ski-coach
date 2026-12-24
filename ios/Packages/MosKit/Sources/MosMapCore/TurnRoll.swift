import MosFusion

/// Roll of both boots through one turn, on a scale from its start to its end. An estimate from the stored track,
/// which has about ten points a second. It is not the edge angle of the ski on the snow and no part of any score.
public struct TurnRoll: Equatable, Sendable {
    public let left, right: [Double]        // degrees, `steps` values from start to end

    public static let steps = 21
    /// Longer without a stored point and the course in between is not known.
    static let maxGap = 0.25
    static let fewest = 5

    /// nil if the turn is not reliable or the track has a hole, too few points or an unknown angle in it.
    public init?(turn: TurnMetrics, track: [TrackPoint]) {
        guard turn.reliable == true, turn.end > turn.start else { return nil }
        let from: Double = turn.start - Self.maxGap
        let to: Double = turn.end + Self.maxGap
        let near: [TrackPoint] = track.filter { $0.t >= from && $0.t <= to }.sorted { $0.t < $1.t }
        // one point at or before the start and one at or after the end, so that nothing is made up at the edges
        guard let first = near.lastIndex(where: { $0.t <= turn.start }),
              let last = near.firstIndex(where: { $0.t >= turn.end }), last - first + 1 >= Self.fewest else { return nil }
        let part = Array(near[first...last])
        guard zip(part, part.dropFirst()).allSatisfy({ $1.t - $0.t <= Self.maxGap }) else { return nil }
        let angles = part.map { $0.edges() }
        let lefts: [Double] = angles.compactMap(\.left)
        let rights: [Double] = angles.compactMap(\.right)
        guard lefts.count == part.count, rights.count == part.count else { return nil }
        let times: [Double] = part.map(\.t)
        left = Self.sample(lefts, times, turn)
        right = Self.sample(rights, times, turn)
    }

    private static func sample(_ values: [Double], _ times: [Double], _ turn: TurnMetrics) -> [Double] {
        var out: [Double] = []
        var i = 0
        for step in 0..<steps {
            let share: Double = Double(step) / Double(steps - 1)
            let t: Double = turn.start + (turn.end - turn.start) * share
            while i + 2 < times.count && times[i + 1] < t { i += 1 }
            let span: Double = times[i + 1] - times[i]
            let w: Double = span > 0 ? min(1, max(0, (t - times[i]) / span)) : 0
            out.append(values[i] + (values[i + 1] - values[i]) * w)
        }
        return out
    }
}
