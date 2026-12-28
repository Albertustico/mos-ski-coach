import Foundation

/// Estimate of how evenly the outside boot tilts in and out during a turn. This is Alto's own definition, not Carv's.
/// It has no part in any score.
///
/// 100: one rise and one fall. Every time the boot tips back and in again lowers it, by the share of that extra way. It uses the tilt against
/// gravity, because the slope under the ski is known only once a second. While the ski turns across the fall line the slope
/// adds a slow tilt of its own: that can hide a correction and by itself cost about 10 points. So a low value means that there
/// were corrections, a high one does not prove that there were none.
public struct EdgingSmoothness: Codable, Equatable, Sendable {
    /// There is no "high", because nothing was compared with a measurement on snow.
    public enum Confidence: String, Codable, Sendable { case low, medium }
    public var value: Double            // 0...100
    public var confidence: Confidence
    public init(value: Double, confidence: Confidence) { self.value = value; self.confidence = confidence }

    /// Degrees. Smaller movements back may be noise or a crooked slope and do not count.
    static let band = 3.0
    /// Degrees of tilt. Below the first there is no estimate, below the second its confidence is low.
    static let least = 15.0, clear = 30.0

    /// `tilt`: of the outside boot into the turn, in degrees, from edge change to edge change. nil if it tilts too little.
    static func evaluate(_ tilt: [Double]) -> Self? {
        guard let first = tilt.first, let top = tilt.max(), top >= least, tilt.allSatisfy(\.isFinite) else { return nil }
        var points = [first], far = first, direction = 0.0
        for v in tilt {
            if direction == 0 {
                if abs(v - first) >= band { direction = v > first ? 1 : -1; far = v }
            } else if (v - far) * direction > 0 {
                far = v
            } else if (far - v) * direction >= band {
                points.append(far)
                direction = -direction
                far = v
            }
        }
        points.append(far)
        let way = zip(points, points.dropFirst()).reduce(0.0) { $0 + abs($1.1 - $1.0) }
        guard way > 0 else { return nil }
        return Self(value: 100 * clamp((2 * top - first - far) / way), confidence: top >= clear ? .medium : .low)
    }

    /// For a run: the median of its reliable turns, nil with fewer than 6. Medium only if most turns are.
    public static func of(_ turns: [TurnMetrics]) -> Self? {
        let known = turns.filter { $0.reliable != false }.compactMap(\.edgingSmoothness)
        guard known.count >= 6 else { return nil }
        let medium = known.filter { $0.confidence == .medium }.count
        return Self(value: median(known.map(\.value)), confidence: 2 * medium > known.count ? .medium : .low)
    }
}
