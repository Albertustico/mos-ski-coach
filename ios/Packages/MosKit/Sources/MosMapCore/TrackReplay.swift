import Foundation
import MosFusion

public extension TrackPoint {
    /// Height in m. The track stores 0 where neither the barometer nor GPS gave one.
    var height: Double? { alt.isFinite && alt != 0 ? alt : nil }
}

private extension TrackPoint {
    /// Speed of a raw row. Where the last speed was repeated after GPS was lost it is too old, with the same limit as live.
    var currentSpeed: Double? {
        if let fixTime, fixTime.isFinite, t - fixTime > FusionConfig().speedAge { return nil }
        return speed.isFinite ? knownSpeed : nil
    }
}

/// Metres between two coordinates, measured like the length of a run and the limit for a GPS jump.
public func metres(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
    GPSLink.metres(lat1, lon1, lat2, lon2)
}

/// Where the skier was at one moment of the replay.
public struct ReplayPosition: Equatable, Sendable {
    public let lat, lon: Double
    /// How far the real path can leave this position between two GPS fixes, in metres, without the error of the fixes.
    public let spread: Double
    /// Accuracy of the fixes as the phone reported it, the worse one between two. nil if it was not recorded.
    public let accuracy: Double?
    public let isFix: Bool
    /// Radius of the area of uncertainty. Without a recorded accuracy the error of the GPS is missing in it.
    public var radius: Double { spread + (accuracy ?? 0) }
    /// Good enough to mark a place of its own, the same limit of 20 m that counts as GPS while recording.
    /// Older tracks have no accuracy and keep their places.
    public var marksPlace: Bool { (accuracy ?? 0) <= 20 }
}

/// Takes the rows of a track one after the other and finds the new positions in them.
struct TrackReader: Sendable {
    let rated: Bool
    /// See `hasNoSpeed`.
    let noSpeed: Bool
    private var last: Double?
    private var fix: TrackPoint?
    // Explicit holes are in row time. A late fix may still precede one or more
    // of them. Consume a hole only when fix time reaches it, as in GPX export.
    private var holes: ArraySlice<Double> = []
    private(set) var joined = false
    var firstHole: Double? { holes.first }

    init(rated: Bool, noSpeed: Bool) { self.rated = rated; self.noSpeed = noSpeed }

    /// Older versions stored 0 for an unknown speed. Nobody skis a whole run at exactly 0.
    static func hasNoSpeed(_ rows: ArraySlice<TrackPoint>) -> Bool { rows.allSatisfy { $0.fixTime == nil && $0.speed == 0 } }

    /// nil for a row that is not later than the one before. `fix`: the row with the time of its position, if that is a new one.
    mutating func read(_ raw: TrackPoint) -> (row: TrackPoint, fix: TrackPoint?)? {
        let before = last ?? -.infinity
        guard raw.t.isFinite, raw.t > before else { return nil }
        var p = raw
        p.speed = noSpeed ? -1 : raw.currentSpeed ?? -1
        p.alt = raw.height ?? 0
        if !rated { p.edgeLeft = 0; p.edgeRight = 0 }
        last = p.t
        guard p.hasPosition else {
            if fix != nil { holes.append(p.t) }
            return (p, nil)
        }
        let measuredAt = p.fixTime.flatMap { $0.isFinite ? $0 : nil }
        if let a = fix {
            if let measuredAt, let old = a.fixTime, old.isFinite {
                if measuredAt <= old { return (p, nil) }
            } else if a.lat == p.lat && a.lon == p.lon && p.t - before < TrackReplay.maxGap {
                // after an interruption the repeated position is still the old one
                return (p, nil)
            }
        }
        var new = p
        new.t = min(measuredAt ?? p.t, p.t)
        if let a = fix, new.t <= a.t { return (p, nil) }
        joined = false
        if let a = fix, !(holes.first.map { $0 < new.t } ?? false) {
            joined = TrackReplay.connected(a, new)
        }
        holes = holes.drop { $0 <= new.t }
        fix = new
        return (p, new)
    }
}

/// A finished track, looked up by time instead of by row. The rows come at 10 Hz but a GPS fix only about once per second,
/// so most rows repeat an old position. Between two fixes the position is estimated, in a gap there is none.
public struct TrackReplay: Sendable {
    public static let maxGap = GPSLink.maxGap, maxSpeed = GPSLink.maxSpeed       // the same as in the distance of the run
    static let valueAge = 0.3               // seconds, rows come every 0.1 s

    /// Rows in order of time. Unknown values are stored as `knownSpeed`, `height`, `edges()` and `knownG` expect them.
    public let points: [TrackPoint]
    /// Measured with both boots and without a gap in the sensor data. If false, `points` has no angles.
    public let rated: Bool
    /// The first row of every new position. Its `t` is the time of the fix, in older tracks without it the time of the row.
    public let fixes: [TrackPoint]
    /// Missing GPS path intervals for the timeline. The fixes at either end still count.
    public let gaps: [ClosedRange<Double>]
    private let breaks: Set<Int>
    private let missingAfterLast: Double?

    public init(_ track: [TrackPoint], rated: Bool = true) {
        var reader = TrackReader(rated: rated, noSpeed: TrackReader.hasNoSpeed(track[...]))
        var rows: [TrackPoint] = [], fixes: [TrackPoint] = []
        var breaks = Set<Int>()
        for raw in track {
            guard let (row, fix) = reader.read(raw) else { continue }
            rows.append(row)
            if let fix {
                if !fixes.isEmpty && !reader.joined { breaks.insert(fixes.count) }
                fixes.append(fix)
            }
        }
        points = rows
        self.fixes = fixes
        self.rated = rated
        self.breaks = breaks
        missingAfterLast = reader.firstHole
        var gaps = [ClosedRange<Double>]()
        if let start = rows.first?.t, let end = rows.last?.t {
            func gap(_ from: Double, _ to: Double) {
                let lo = max(start, from), hi = min(end, to)
                if lo < hi { gaps.append(lo...hi) }
            }
            gap(start, fixes.first?.t ?? end)
            for i in breaks.sorted() { gap(fixes[i - 1].t, fixes[i].t) }
            // The final fraction of a normal 10 Hz row stream often trails
            // the last GPS fix. Only announce a real outage, not this tail.
            if let last = fixes.last, reader.firstHole != nil || end - last.t >= Self.maxGap {
                gap(last.t, end)
            }
        }
        self.gaps = gaps
    }

    /// The next measured position within the selected playback interval.
    public func nextFix(after t: Double, in selection: ClosedRange<Double>) -> Double? {
        guard t.isFinite, selection.contains(t) else { return nil }
        let i = after(t, in: fixes)
        guard i < fixes.count, selection.contains(fixes[i].t) else { return nil }
        return fixes[i].t
    }

    public var range: ClosedRange<Double>? {
        guard let a = points.first, let b = points.last else { return nil }
        return a.t...b.t
    }

    /// True if the path between two neighbouring fixes may be drawn or exported. `t` of both is the time of the fix.
    public static func connected(_ a: TrackPoint, _ b: TrackPoint) -> Bool {
        GPSLink.connected(seconds: b.t - a.t, metres: metres(a.lat, a.lon, b.lat, b.lon), accuracy: accuracy(a), accuracy(b))
    }

    /// Index of the first row that is later than `t`.
    private func after(_ t: Double, in rows: [TrackPoint]) -> Int {
        var lo = 0, hi = rows.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if rows[mid].t <= t { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// Measured row at this time, nil in a gap.
    public func row(at t: Double) -> TrackPoint? {
        guard t.isFinite else { return nil }
        let n = after(t, in: points)
        let near = [n - 1, n].filter(points.indices.contains).map { points[$0] }.min { abs($0.t - t) < abs($1.t - t) }
        // with the iPhone alone the rows are a second apart: between two such neighbours there is no gap
        let steady = n > 0 && n < points.count && points[n].t - points[n - 1].t <= ReplayCursor.rowAge
        return near.flatMap { abs($0.t - t) <= (steady ? ReplayCursor.rowAge / 2 : Self.valueAge) ? $0 : nil }
    }

    public func position(at t: Double) -> ReplayPosition? {
        guard t.isFinite, let range, range.contains(t) else { return nil }
        let n = after(t, in: fixes)
        guard n > 0 else { return nil }
        let a = fixes[n - 1], known = Self.accuracy(a)
        if a.t == t { return ReplayPosition(lat: a.lat, lon: a.lon, spread: 0, accuracy: known, isFix: true) }
        guard n < fixes.count else {
            // after the last fix only the distance covered since then is known
            let age = t - a.t
            return age < Self.maxGap && t < (missingAfterLast ?? .infinity)
                ? ReplayPosition(lat: a.lat, lon: a.lon, spread: fastest(a, nil, until: t) * age, accuracy: known, isFix: false) : nil
        }
        let b = fixes[n]
        guard !breaks.contains(n) else { return nil }
        let dt = b.t - a.t, f = (t - a.t) / dt
        let d = metres(a.lat, a.lon, b.lat, b.lon), s = max(fastest(a, b, until: b.t) * dt, d)
        // The skier was at most s·f away from the first fix and s·(1-f) from the second. The farthest point of that
        // overlap is one of its two ends on the line between the fixes or the corner where both circles meet.
        let x = f * d, r1 = s * f, r2 = s * (1 - f)
        var reach = max(x - max(-r1, d - r2), min(r1, d + r2) - x)
        if d > 0 {
            let corner = (d * d + r1 * r1 - r2 * r2) / (2 * d), h = r1 * r1 - corner * corner
            if h > 0 { reach = max(reach, hypot(corner - x, h.squareRoot())) }
        }
        let worst = known.flatMap { x in Self.accuracy(b).map { max(x, $0) } }
        return ReplayPosition(lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f, spread: reach, accuracy: worst, isFix: false)
    }

    private static func accuracy(_ p: TrackPoint) -> Double? { p.accuracy.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } }

    /// Highest known speed from a fix to a time. If none is known, anything a skier can do is possible.
    private func fastest(_ a: TrackPoint, _ b: TrackPoint?, until end: Double) -> Double {
        var i = max(after(a.t, in: points) - 1, 0)
        var top = [a.knownSpeed, b?.knownSpeed].compactMap { $0 }.max()
        while i < points.count, points[i].t <= end {
            if let v = points[i].knownSpeed { top = max(top ?? 0, v) }
            i += 1
        }
        return min(top ?? Self.maxSpeed, Self.maxSpeed)
    }

    /// Steps between neighbouring fixes that lie completely inside `range`. Gaps and GPS jumps are left out.
    public func steps(in range: ClosedRange<Double>? = nil) -> [(from: TrackPoint, to: TrackPoint)] {
        fixes.indices.dropFirst().compactMap { i in
            guard !breaks.contains(i) else { return nil }
            let a = fixes[i - 1], b = fixes[i]
            if let range, a.t < range.lowerBound || b.t > range.upperBound { return nil }
            return (a, b)
        }
    }

    /// Distance to a measured position. Never snap to a line drawn over a missing interval.
    public func phoneTapDistance(lat: Double, lon: Double, within reach: Double) -> Double? {
        var nearest: Double?
        for p in fixes {
            guard let accuracy = p.accuracy, (0...20).contains(accuracy),
                  let time = p.fixTime, time.isFinite, time <= p.t else { continue }
            let d = metres(lat, lon, p.lat, p.lon)
            if d <= reach && d < (nearest ?? .infinity) { nearest = d }
        }
        return nearest
    }

    /// Time of the track point next to a coordinate. Runs that cross themselves pass a place more than once,
    /// then the pass closest to `current` wins.
    public func time(nearLat lat: Double, lon: Double, within limit: Double, current: Double) -> Double? {
        let near = fixes.map { (t: max($0.t, points[0].t), d: metres(lat, lon, $0.lat, $0.lon)) }.filter { $0.d <= limit }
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
        topSpeed = rows.compactMap(\.knownSpeed).max()
        // only the two ends: from inner rows it would be the descent of a shorter part
        if let a = replay.row(at: range.lowerBound), let b = replay.row(at: range.upperBound), a.t < b.t, let from = a.height, let to = b.height {
            descent = from - to
        } else { descent = nil }
        let edges = rows.compactMap { $0.strongestEdge() }
        medianEdge = edges.isEmpty ? nil : median(edges)
    }
}
