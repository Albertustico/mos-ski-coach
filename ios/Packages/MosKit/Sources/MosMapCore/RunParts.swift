import Foundation
import MosFusion

/// Numbers and lines that the run and segment screens take from a stored track.
public extension TrackPoint {
    /// 0 stands for an altitude that was not recorded.
    var shownAltitude: Double? { alt.isFinite && alt != 0 ? alt : nil }
    var shownSpeed: Double? { speed.isFinite && speed >= 0 ? speed : nil }
}

public enum RunParts {
    /// The highest of the given points. Unknown heights are left out, with equal heights the earlier one stays.
    public static func highest<Key>(_ items: [(key: Key, metres: Double?)]) -> (key: Key, metres: Double)? {
        var best: (key: Key, metres: Double)?
        for item in items { if let metres = item.metres, metres > (best?.metres ?? -.infinity) { best = (item.key, metres) } }
        return best
    }

    /// Height lost from the first to the last known altitude, 0 if the part ends higher. nil with fewer than two heights.
    public static func drop(_ part: [TrackPoint]) -> Double? {
        let heights = part.compactMap(\.shownAltitude)
        guard heights.count > 1, let a = heights.first, let b = heights.last else { return nil }
        return max(0, a - b)
    }

    public static func topSpeed(_ part: [TrackPoint]) -> Double? { part.compactMap(\.shownSpeed).max() }

    /// The rows of the track during these turns. Without turns there is no time span, so there are no rows.
    public static func track(_ track: [TrackPoint], during turns: [TurnMetrics]) -> [TrackPoint] {
        guard let a = turns.first?.start, let b = turns.last?.end else { return [] }
        return track.filter { $0.t >= a && $0.t <= b }
    }

    /// The turn at the point of the track closest to a tap, nil if the tap is further than `metres` from the track
    /// or if the closest moment lies between two turns. `turns` are in order of time.
    public static func turn(_ turns: [TurnMetrics], on track: [TrackPoint], lat: Double, lon: Double, within metres: Double) -> Int? {
        let k = cos(lat * .pi / 180)
        var best: (t: Double, d: Double)?
        for p in track where p.hasPosition {
            let d = hypot(p.lat - lat, (p.lon - lon) * k) * 111_320
            if d <= metres, d < (best?.d ?? .infinity) { best = (p.t, d) }
        }
        guard let best else { return nil }
        return turns.firstIndex { $0.start <= best.t && best.t < $0.end }
    }
}

/// One point of a line chart over the track.
public struct TracePoint: Identifiable, Equatable, Sendable {
    public let id: Int
    public let value: Double
    /// Points of different parts are not connected.
    public var part: Int
    public init(id: Int, value: Double, part: Int = 0) { self.id = id; self.value = value; self.part = part }

    /// At most about 500 points. A missing value ends the line, so a gap is never drawn over.
    public static func make(_ track: [TrackPoint], _ reading: (TrackPoint) -> Double?) -> [TracePoint] {
        let step = max(1, (track.count + 499) / 500)
        var part = 0, open = false, out = [TracePoint]()
        for i in track.indices {
            guard let v = reading(track[i]), v.isFinite else {
                if open { part += 1; open = false }
                continue
            }
            if !open || i % step == 0 || i == track.count - 1 { out.append(TracePoint(id: i, value: v, part: part)) }
            open = true
        }
        return out
    }
}
