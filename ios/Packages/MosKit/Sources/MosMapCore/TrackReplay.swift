import Foundation
import MosFusion

public extension TrackPoint {
    /// Edge angles, nil if they were not measured. Pass `RunSummary.measured`: without a reliable turn no angle of the
    /// run may be shown. Exactly 0 for both boots means that nothing was known, for example with the phone alone.
    func edges(measured: Bool = true) -> (left: Double?, right: Double?) {
        guard measured, edgeLeft != 0 || edgeRight != 0 else { return (nil, nil) }
        func known(_ v: Double) -> Double? { v.isFinite ? abs(v) : nil }
        return (known(edgeLeft), known(edgeRight))
    }

    func strongestEdge(measured: Bool = true) -> Double? {
        let e = edges(measured: measured)
        return [e.left, e.right].compactMap { $0 }.max()
    }

    var hasPosition: Bool {
        lat.isFinite && lon.isFinite && abs(lat) <= 90 && abs(lon) <= 180 && !(lat == 0 && lon == 0)
    }
}

/// Metres between two coordinates. Flat approximation, fine for the length of a run.
public func metres(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
    hypot((lat2 - lat1) * 111_195, (lon2 - lon1) * 111_195 * cos((lat1 + lat2) * .pi / 360))
}

/// Where the skier was at one moment of the replay.
public struct ReplayPosition: Equatable, Sendable {
    public let lat, lon: Double
    /// How far the real path can leave this position between two GPS fixes, in metres. The error of the fixes
    /// themselves is not part of it, because the track does not store their accuracy.
    public let spread: Double
    public let isFix: Bool
}

/// A finished track, looked up by time instead of by row. The rows come at 10 Hz but a GPS fix only about once per second,
/// so most rows repeat an old position. Between two fixes the position is estimated, in a gap there is none.
public struct TrackReplay: Sendable {
    public static let maxGap = 5.0          // seconds, same limit as on the map
    static let maxSpeed = 55.0              // m/s, a faster step is a GPS jump
    static let valueAge = 0.3               // seconds, rows come every 0.1 s

    public let points: [TrackPoint]
    /// `RunSummary.measured`
    public let measured: Bool
    /// Indices of the rows with a new position.
    public let fixes: [Int]

    public init(_ track: [TrackPoint], measured: Bool = true) {
        var rows: [TrackPoint] = [], fixes: [Int] = []
        for p in track where p.t.isFinite && p.t > (rows.last?.t ?? -.infinity) {
            rows.append(p)
            guard p.hasPosition else { continue }
            if let f = fixes.last {
                let a = rows[f], before = rows[rows.count - 2]
                // after an interruption the repeated position is still the old one
                if a.lat == p.lat && a.lon == p.lon && p.t - before.t < Self.maxGap { continue }
            }
            fixes.append(rows.count - 1)
        }
        points = rows
        self.fixes = fixes
        self.measured = measured
    }

    public var range: ClosedRange<Double>? {
        guard let a = points.first, let b = points.last else { return nil }
        return a.t...b.t
    }

    /// True if the path between two neighbouring fixes may be drawn.
    func connected(_ a: TrackPoint, _ b: TrackPoint) -> Bool {
        let dt = b.t - a.t
        return dt < Self.maxGap && metres(a.lat, a.lon, b.lat, b.lon) <= Self.maxSpeed * max(dt, 1)
    }

    /// First element of `indices` whose row is later than `t`.
    private func after(_ t: Double, in indices: some RandomAccessCollection<Int>) -> Int {
        var lo = 0, hi = indices.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if points[indices[indices.index(indices.startIndex, offsetBy: mid)]].t <= t { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// Measured row at this time, nil in a gap.
    public func row(at t: Double) -> TrackPoint? {
        guard t.isFinite else { return nil }
        let n = after(t, in: points.indices)
        let near = [n - 1, n].filter(points.indices.contains).map { points[$0] }.min { abs($0.t - t) < abs($1.t - t) }
        return near.flatMap { abs($0.t - t) <= Self.valueAge ? $0 : nil }
    }

    public func position(at t: Double) -> ReplayPosition? {
        guard t.isFinite, let range, range.contains(t) else { return nil }
        let n = after(t, in: fixes)
        guard n > 0 else { return nil }
        let a = points[fixes[n - 1]]
        if a.t == t { return ReplayPosition(lat: a.lat, lon: a.lon, spread: 0, isFix: true) }
        guard n < fixes.count else {
            // after the last fix only the distance covered since then is known
            let age = t - a.t
            return age < Self.maxGap ? ReplayPosition(lat: a.lat, lon: a.lon, spread: fastest(a.t, t) * age, isFix: false) : nil
        }
        let b = points[fixes[n]]
        guard connected(a, b) else { return nil }
        let dt = b.t - a.t, f = (t - a.t) / dt
        let d = metres(a.lat, a.lon, b.lat, b.lon), s = max(fastest(a.t, b.t) * dt, d)
        // The skier was at most s·f away from the first fix and s·(1-f) from the second. The farthest point of that
        // overlap is one of its two ends on the line between the fixes or the corner where both circles meet.
        let x = f * d, r1 = s * f, r2 = s * (1 - f)
        var reach = max(x - max(-r1, d - r2), min(r1, d + r2) - x)
        if d > 0 {
            let corner = (d * d + r1 * r1 - r2 * r2) / (2 * d), h = r1 * r1 - corner * corner
            if h > 0 { reach = max(reach, hypot(corner - x, h.squareRoot())) }
        }
        return ReplayPosition(lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f, spread: reach, isFix: false)
    }

    /// Highest recorded speed between two times.
    private func fastest(_ from: Double, _ to: Double) -> Double {
        var i = max(after(from, in: points.indices) - 1, 0), top = 0.0
        while i < points.count, points[i].t <= to {
            if points[i].speed.isFinite { top = max(top, points[i].speed) }
            i += 1
        }
        return min(top, Self.maxSpeed)
    }

    /// Steps between neighbouring fixes that lie completely inside `range`. Gaps and GPS jumps are left out.
    public func steps(in range: ClosedRange<Double>? = nil) -> [(from: TrackPoint, to: TrackPoint)] {
        zip(fixes, fixes.dropFirst()).compactMap { i, j in
            let a = points[i], b = points[j]
            if let range, a.t < range.lowerBound || b.t > range.upperBound { return nil }
            return connected(a, b) ? (a, b) : nil
        }
    }

    /// Time of the track point next to a coordinate. Runs that cross themselves pass a place more than once,
    /// then the pass closest to `current` wins.
    public func time(nearLat lat: Double, lon: Double, within limit: Double, current: Double) -> Double? {
        let near = fixes.map { (t: points[$0].t, d: metres(lat, lon, points[$0].lat, points[$0].lon)) }.filter { $0.d <= limit }
        guard let best = near.map(\.d).min() else { return nil }
        return near.filter { $0.d <= best + 5 }.min { abs($0.t - current) < abs($1.t - current) }?.t
    }

    /// Closed ring around a position, for the area of uncertainty on the map.
    public static func ring(lat: Double, lon: Double, radius: Double, corners: Int = 48) -> [(lat: Double, lon: Double)] {
        let r = radius / 111_195, shrink = max(cos(lat * .pi / 180), 0.01)
        return (0...corners).map { i in
            let a = Double(i % corners) / Double(corners) * 2 * .pi
            return (lat + r * cos(a), lon + r * sin(a) / shrink)
        }
    }
}

/// Numbers of one selected part of a run. Everything that was not measured is nil.
public struct TrackSection: Equatable, Sendable {
    public let duration: Double
    public let distance: Double?            // m, along the GPS fixes
    public let descent: Double?             // m, height at the start minus height at the end
    public let topSpeed: Double?            // m/s
    public let medianEdge: Double?          // degrees, stronger boot
    /// Part of the time that is covered by connected GPS fixes, 0...1.
    public let coverage: Double

    public init(_ replay: TrackReplay, _ range: ClosedRange<Double>) {
        duration = range.upperBound - range.lowerBound
        let steps = replay.steps(in: range)
        distance = steps.isEmpty ? nil : steps.reduce(0) { $0 + metres($1.from.lat, $1.from.lon, $1.to.lat, $1.to.lon) }
        coverage = duration > 0 ? min(steps.reduce(0) { $0 + $1.to.t - $1.from.t } / duration, 1) : 0
        let rows = replay.points.filter { range.contains($0.t) }
        topSpeed = rows.map(\.speed).filter(\.isFinite).max()
        // height 0 for the whole track means that there was no barometer and no GPS height
        let heights = rows.map(\.alt).filter(\.isFinite)
        if let first = heights.first, let last = heights.last, heights.contains(where: { $0 != 0 }) { descent = first - last } else { descent = nil }
        let edges = rows.compactMap { $0.strongestEdge(measured: replay.measured) }
        medianEdge = edges.isEmpty ? nil : median(edges)
    }
}
