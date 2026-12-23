import Foundation
import MosFusion

/// Where a number or a movement in the 3D view comes from.
public enum MotionSource: String, CaseIterable, Sendable {
    case measured, calculated, estimated, notMeasured
    public var title: String {
        switch self {
        case .measured: "Measured"
        case .calculated: "Calculated"
        case .estimated: "Estimated"
        case .notMeasured: "Not measured"
        }
    }
}

/// Everything that moves in the 3D view or that somebody could expect to move there. Two sensors on the boots know
/// nothing about the body above them, so those parts stay still.
public enum MotionPart: String, CaseIterable, Sendable {
    case speed, edge, load, side, foreAft, rotation, trackShape
    case skiSpacing, skiHeading, knees, hips, upperBody, arms, footPressure

    public var source: MotionSource {
        switch self {
        case .speed: .measured
        case .edge, .load, .side, .foreAft, .rotation: .calculated
        case .trackShape: .estimated
        case .skiSpacing, .skiHeading, .knees, .hips, .upperBody, .arms, .footPressure: .notMeasured
        }
    }

    public var title: String {
        switch self {
        case .speed: "Speed"
        case .edge: "Edge angle"
        case .load: "G-force"
        case .side: "Side of the edge"
        case .foreAft: "Fore/aft lean"
        case .rotation: "Boot rotation in a turn"
        case .trackShape: "Track shape"
        case .skiSpacing: "Distance between the skis"
        case .skiHeading: "Direction of each ski"
        case .knees: "Knees"
        case .hips: "Hips"
        case .upperBody: "Upper body"
        case .arms: "Arms and poles"
        case .footPressure: "Pressure under the foot"
        }
    }

    public var detail: String {
        switch self {
        case .speed: "From GPS, about once per second."
        case .edge: "From the motion of each boot, ten times per second. It tilts the boot and the ski."
        case .load: "From the acceleration of both boots."
        case .side: "New runs store it. Older runs store the size of the angle only. There the side follows from the direction of the turn, and where both sides are possible the boot stays pale and upright."
        case .foreAft: "The boots in the Boots view lean against gravity, so a steep slope is part of it. The number is one average per turn, relative to your calibrated stance."
        case .rotation: "From the gyroscope, relative and only inside one chosen turn. The Boots view shows it. It is no compass direction and not the angle between the skis."
        case .trackShape: "Drawn from the turn direction and the edge angle. Not to scale and not a GPS track."
        case .skiSpacing: "Always drawn at the same distance."
        case .skiHeading: "Both skis point along the drawn track, which is an estimate. Wedge and drift are not shown."
        case .knees, .hips, .upperBody, .arms: "Two boot sensors cannot see this. No joint of the figure ever moves. It only faces along the estimated track."
        case .footPressure: "There is no pressure sensor."
        }
    }
}

public struct MotionBoot: Equatable, Sendable {
    /// Size of the edge angle in degrees, nil if unknown.
    public var angle: Double?
    /// The same angle with its side, positive when the boot tips to the skier's right. nil if the side is unknown.
    public var tilt: Double?
    /// Shaft against gravity, positive forward, 0 as while standing in the calibration. A steep slope is part of it.
    public var pitch: Double?
    /// Rotation about the vertical inside one turn, positive to the right, 0 halfway through. Only for a chosen turn.
    public var turned: Double?
    public init(angle: Double? = nil, tilt: Double? = nil, pitch: Double? = nil, turned: Double? = nil) {
        self.angle = angle; self.tilt = tilt; self.pitch = pitch; self.turned = turned
    }
}

/// Everything the 3D view may move at one moment. nil means unknown and is never shown as 0.
public struct MotionPose: Equatable, Sendable {
    public var left = MotionBoot()
    public var right = MotionBoot()
    /// Position in `MotionReplay.turns`, nil between two turns.
    public var turn: Int?
    /// The turn did not pass the check of the sensor data, or it was never checked.
    public var doubtful = false
    /// A short radio gap was filled in when the run was recorded.
    public var filled = false
    public var speed: Double?       // m/s
    public var g: Double?
    public init() {}

    /// Current values of the running recording. They have a side already.
    public init(live: LiveState, phone: Bool) {
        speed = live.knownSpeed
        guard !phone, !live.stale, live.t > 0 else { return }
        func boot(_ v: Double) -> MotionBoot { v.isFinite ? MotionBoot(angle: abs(v), tilt: v) : MotionBoot() }
        left = boot(live.signedLeft)
        right = boot(live.signedRight)
        left.pitch = live.boots?.left?.pitch
        right.pitch = live.boots?.right?.pitch
        doubtful = live.mountDoubt || live.boots?.left?.quality == .doubtful || live.boots?.right?.quality == .doubtful
        g = live.g.isFinite && live.g > 0 ? live.g : nil
    }
}

/// One point of the drawn track. The place is an estimate without scale, only the angles are measured.
public struct MotionTrailPoint: Equatable, Sendable {
    public var t: Double
    /// To the skier's right and down the hill.
    public var x, z: Double
    /// Degrees against the fall line, positive to the skier's right.
    public var heading: Double
    public var left, right: Double?
    /// Belongs to a turn that is not reliable.
    public var doubtful: Bool
    /// Changes wherever data or a turn is missing. Points of different sections are never joined.
    public var section: Int
}

/// Turns a stored run into poses for the 3D view. Without any UI, so it can be tested on every platform.
public struct MotionReplay: Sendable {
    public enum State: Equatable, Sendable {
        case ready
        /// Nothing was recorded.
        case empty
        /// Recorded with the iPhone alone, which knows no edge angle.
        case phone
        /// The boot data has a gap, so the run has no technique values.
        case gap
        /// No turn was measured reliably or there are no angles.
        case unmeasured
    }

    /// Rows come every 0.1 s. A longer distance is missing data and is not bridged.
    static let bridge = 0.3
    /// Above this difference an angle does not fit the largest angle toward the turn any more, degrees.
    static let sideMargin = 2.0
    /// A boot this flat stands on neither edge, so its side hardly matters, degrees.
    static let flat = 2.0
    /// Below this angle a boot can change its edge between two rows without being seen flat, degrees.
    static let quick = 10.0
    /// Pace of the drawn track, m/s. Only the look depends on it.
    public static let pace = 5.0

    public let state: State
    public let turns: [TurnMetrics]
    public let points: [TrackPoint]
    public let trail: [MotionTrailPoint]
    /// Whether the run stored the orientation of the boots. Older runs have the size of the edge angle only.
    public let oriented: Bool
    /// Edge angles with their side, one entry per point.
    private let tilts: [(left: Double?, right: Double?)]

    public init(track: [TrackPoint], turns raw: [TurnMetrics], phone: Bool, measured: Bool, hasGap: Bool) {
        let rows = TrackReplay(track, rated: !phone && measured && !hasGap).points
        let known = raw.filter { $0.start.isFinite && $0.duration.isFinite && $0.duration > 0 }.sorted { $0.start < $1.start }
        points = rows
        if rows.isEmpty { state = .empty }
        else if phone { state = .phone }
        else if hasGap { state = .gap }
        else if !measured || known.isEmpty || rows.allSatisfy({ $0.strongestEdge() == nil }) { state = .unmeasured }
        else { state = .ready }
        turns = state == .ready ? known : []
        oriented = state == .ready && rows.contains { $0.boots != nil }
        tilts = oriented ? rows.map { ($0.signedEdge(.left), $0.signedEdge(.right)) } : Self.derive(turns, rows)
        trail = Self.path(turns, rows)
    }

    public var range: ClosedRange<Double>? {
        guard let a = points.first, let b = points.last else { return nil }
        return a.t...b.t
    }

    /// Time of one turn, cut to the recorded rows.
    public func range(ofTurn i: Int) -> ClosedRange<Double>? {
        guard turns.indices.contains(i), let range else { return nil }
        let a = max(turns[i].start, range.lowerBound), b = min(turns[i].end, range.upperBound)
        return a < b ? a...b : nil
    }

    public func turn(at t: Double) -> Int? {
        let n = Self.after(t, turns) { $0.start } - 1
        return turns.indices.contains(n) && t <= turns[n].end ? n : nil
    }

    /// Turn before or after a moment, for the step buttons.
    public func turn(from t: Double, forward: Bool) -> Int? {
        if forward { return turns.firstIndex { $0.start > t + 0.05 } }
        // like a music player: first back to the start of this turn, then to the one before
        return turns.lastIndex { $0.start < t - 0.4 }
    }

    /// Values of the nearest row. These are the numbers to show, they are not smoothed.
    /// `turning` is the chosen turn, only inside it the rotation about the vertical is known well enough.
    public func reading(at t: Double, turning: Int? = nil) -> MotionPose {
        nearest(t).map { pose(row: $0, turning: turning) } ?? MotionPose()
    }

    /// Pose for drawing. Between two neighbouring rows the angle is interpolated so that 10 values per second look smooth.
    public func pose(at t: Double, turning: Int? = nil) -> MotionPose {
        var p = reading(at: t, turning: turning)
        let n = Self.after(t, points) { $0.t }
        guard n > 0, n < points.count, points[n].t - points[n - 1].t <= Self.bridge else { return p }
        let a = pose(row: n - 1, turning: turning), b = pose(row: n, turning: turning)
        let f = (t - points[n - 1].t) / (points[n].t - points[n - 1].t)
        func mix(_ a: MotionBoot, _ b: MotionBoot, _ now: MotionBoot) -> MotionBoot {
            func between(_ value: KeyPath<MotionBoot, Double?>) -> Double? {
                guard let x = a[keyPath: value], let y = b[keyPath: value] else { return now[keyPath: value] }
                return x + (y - x) * f
            }
            let tilt = between(\.tilt)
            return MotionBoot(angle: tilt.map { abs($0) } ?? now.angle, tilt: tilt, pitch: between(\.pitch), turned: between(\.turned))
        }
        p.left = mix(a.left, b.left, p.left)
        p.right = mix(a.right, b.right, p.right)
        return p
    }

    /// How far one boot turned about the vertical in a turn, degrees, positive to the right.
    public func rotation(ofTurn i: Int, _ side: Side) -> Double? {
        guard oriented, turns.indices.contains(i) else { return nil }
        return points.headingChange(side, from: turns[i].start, to: turns[i].end)
    }

    /// The drawn track of the last seconds. Ends exactly at `t`. Empty where nothing is known.
    public func trail(until t: Double, seconds: Double) -> [MotionTrailPoint] {
        let n = Self.after(t, trail) { $0.t }
        guard n > 0 else { return [] }
        var head = trail[n - 1]
        if n < trail.count, trail[n].section == head.section {
            let b = trail[n], f = (t - head.t) / (b.t - head.t)
            head.x += (b.x - head.x) * f
            head.z += (b.z - head.z) * f
            head.heading += (b.heading - head.heading) * f
            head.t = t
        } else if t - head.t > Self.bridge / 2 {
            return []
        }
        var part: [MotionTrailPoint] = []
        var i = n - 1
        while i >= 0, trail[i].section == head.section, t - trail[i].t <= seconds {
            part.append(trail[i])
            i -= 1
        }
        part.reverse()
        if let last = part.last, head.t > last.t { part.append(head) }
        return part
    }

    // MARK: Rules

    /// Largest angle toward the inside of the turn. In a right turn the left boot is the outside one.
    private static func limit(_ turn: TurnMetrics, left: Bool) -> Double { turn.isRight == left ? turn.maxEdge : turn.maxEdgeInside }

    private func nearest(_ t: Double) -> Int? {
        guard t.isFinite else { return nil }
        let n = Self.after(t, points) { $0.t }
        let best = [n - 1, n].filter(points.indices.contains).min { abs(points[$0].t - t) < abs(points[$1].t - t) }
        return best.flatMap { abs(points[$0].t - t) <= Self.bridge / 2 ? $0 : nil }
    }

    private func pose(row i: Int, turning: Int?) -> MotionPose {
        let row = points[i], edges = row.edges(measured: state == .ready), n = turn(at: row.t)
        var p = MotionPose()
        p.speed = row.knownSpeed
        p.turn = n
        guard state == .ready else { return p }
        p.g = row.knownG
        p.doubtful = n.map { turns[$0].reliable != true } ?? false
        p.filled = row.boots?.left?.quality == .filled || row.boots?.right?.quality == .filled
        func boot(_ side: Side, _ angle: Double?, _ tilt: Double?) -> MotionBoot {
            var b = MotionBoot(angle: tilt.map { abs($0) } ?? angle, tilt: tilt, pitch: row.pose(side)?.pitch)
            if let turning, turns.indices.contains(turning), row.t >= turns[turning].start - Self.bridge / 2,
               row.t <= turns[turning].end + 1e-6, let all = rotation(ofTurn: turning, side) {
                let start = turns[turning].start
                b.turned = row.t <= start ? -all / 2 : points.headingChange(side, from: start, to: row.t).map { $0 - all / 2 }
            }
            return b
        }
        p.left = boot(.left, edges.left, tilts[i].left)
        p.right = boot(.right, edges.right, tilts[i].right)
        return p
    }

    /// The side of the edge for runs that stored only the size of the angle. A boot that starts the turn on its old edge or
    /// leaves it early looks the same as one that does not, so the side is known only around the one clear peak toward the turn.
    private static func derive(_ turns: [TurnMetrics], _ rows: [TrackPoint]) -> [(left: Double?, right: Double?)] {
        var out = [(left: Double?, right: Double?)](repeating: (nil, nil), count: rows.count)
        for turn in turns {
            let part = slice(rows, turn.start, turn.end).indices
            for left in [true, false] {
                let sizes = part.map { left ? rows[$0].edges().left : rows[$0].edges().right }
                let signs = sides(sizes, limit: limit(turn, left: left))
                for (k, i) in part.enumerated() {
                    guard let size = sizes[k], let sign = signs[k] else { continue }
                    let v = size * sign * (turn.isRight ? 1 : -1)
                    if left { out[i].left = v } else { out[i].right = v }
                }
            }
        }
        return out
    }

    /// 1 toward the turn, -1 away from it, nil if both are possible. `limit` is the largest angle toward the turn.
    static func sides(_ sizes: [Double?], limit: Double) -> [Double?] {
        var out = sizes.map { size -> Double? in
            guard let size else { return nil }
            return size > limit + sideMargin ? -1 : size <= flat ? 1 : nil
        }
        // Hills between two low points. A change of the edge always makes a low point.
        let fits = sizes.map { $0.flatMap { $0 <= limit + sideMargin ? $0 : nil } }
        guard let top = fits.indices.max(by: { (fits[$0] ?? -1) < (fits[$1] ?? -1) }), let peak = fits[top],
              peak >= limit - 2 * sideMargin else { return out }
        func reach(_ step: Int) -> Int {
            var i = top
            while fits.indices.contains(i + step), let next = fits[i + step], let here = fits[i], here > flat, next <= here + sideMargin / 2 { i += step }
            // where the boot was never seen flat, the edge could have changed between two rows
            if let last = fits[i], last > flat { while i != top, (fits[i] ?? 0) < quick { i -= step } }
            return i
        }
        let first = reach(-1), last = reach(1)
        // another hill of about the same height could be the one toward the turn
        let rival = fits.indices.contains { ($0 < first || $0 > last) && (fits[$0] ?? 0) >= max(peak - 2 * sideMargin, flat) }
        guard !rival else { return out }
        for i in first...last where fits[i] != nil { out[i] = 1 }
        return out
    }

    /// A turn runs from one side of the fall line to the other. How far it swings out follows from the edge angle.
    private static func path(_ turns: [TurnMetrics], _ rows: [TrackPoint]) -> [MotionTrailPoint] {
        let swing = turns.map { clamp($0.maxEdge.isFinite ? $0.maxEdge : 0, 10, 60) }
        func joined(_ i: Int) -> Bool {     // turn i follows the one before without a missing turn
            i > 0 && i < turns.count && turns[i].isRight != turns[i - 1].isRight && turns[i].start - turns[i - 1].end <= bridge
        }
        var out: [MotionTrailPoint] = [], section = 0, x = 0.0, z = 0.0
        for (i, turn) in turns.enumerated() {
            let from = joined(i) ? (swing[i - 1] + swing[i]) / 2 : swing[i]
            let to = joined(i + 1) ? (swing[i] + swing[i + 1]) / 2 : swing[i]
            if !joined(i) { section += 1 }
            for row in slice(rows, turn.start, turn.end) {
                if let last = out.last, row.t <= last.t { continue }
                let u = (row.t - turn.start) / turn.duration
                let heading = -(turn.isRight ? 1 : -1) * (from + (to - from) * u) * cos(.pi * u)
                if let last = out.last, last.section == section {
                    let dt = row.t - last.t
                    if dt > bridge { section += 1 } else {
                        let mid = (heading + last.heading) / 2 * .pi / 180
                        x += pace * dt * sin(mid)
                        z += pace * dt * cos(mid)
                    }
                }
                let e = row.edges()
                out.append(MotionTrailPoint(t: row.t, x: x, z: z, heading: heading, left: e.left, right: e.right,
                                            doubtful: turn.reliable != true, section: section))
            }
        }
        return out
    }

    private static func slice(_ rows: [TrackPoint], _ a: Double, _ b: Double) -> ArraySlice<TrackPoint> {
        var lo = after(a, rows) { $0.t }
        if lo > 0, rows[lo - 1].t == a { lo -= 1 }
        return rows[lo..<max(lo, after(b, rows) { $0.t })]
    }

    /// Index of the first element that is later than `t`.
    private static func after<T>(_ t: Double, _ list: [T], _ time: (T) -> Double) -> Int {
        var lo = 0, hi = list.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if time(list[mid]) <= t { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
}
