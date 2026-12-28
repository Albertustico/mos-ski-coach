import Foundation
import MosFusion

/// The tracks of several runs as one, for the map of a whole day. Nothing is drawn from one run to the next.
public enum DayTrack {
    public struct Part: Sendable {
        /// Start of the run in seconds on the wall clock.
        public var start: Double
        public var points: [TrackPoint]
        public init(start: Double, points: [TrackPoint]) { self.start = start; self.points = points }
    }

    /// Each track counts its time on its own clock, which may start again after the app was closed. So every run is moved
    /// to its wall clock start and at least one gap behind the run before it.
    public static func join(_ parts: [Part]) -> [TrackPoint] {
        var all: [TrackPoint] = []
        for part in parts.sorted(by: { $0.start < $1.start }) {
            guard let first = part.points.first?.t, first.isFinite else { continue }
            guard part.start.isFinite else { continue }
            var base = part.start
            if let last = all.last?.t {
                // A position in the first rows can predate the first row itself. The gap
                // must separate fix times too, otherwise a line joins unrelated runs.
                let earliest = part.points.reduce(first) { time, p in
                    guard p.hasPosition, let fix = p.fixTime, fix.isFinite else { return time }
                    return min(time, fix)
                }
                base = max(base, last + TrackReplay.maxGap + 1 + (first - earliest))
            }
            for var point in part.points where point.t.isFinite {
                point.fixTime = point.fixTime.map { base + ($0 - first) }
                point.t = base + (point.t - first)
                if let last = all.last?.t, point.t <= last { continue }
                all.append(point)
            }
        }
        return all
    }
}
