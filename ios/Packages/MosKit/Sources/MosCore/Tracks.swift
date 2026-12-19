import Foundation

public struct GeoPoint: Codable, Equatable, Sendable {
    public var lat, lon: Double
    public var alt: Double?
    public var time: Double         // seconds since 1970
    public var speed: Double        // m/s, < 0 = unknown
    public var accuracy: Double     // m, < 0 = invalid
    public var course: Double
    public init(lat: Double, lon: Double, alt: Double? = nil, time: Double, speed: Double = -1, accuracy: Double = 5, course: Double = -1) {
        self.lat = lat; self.lon = lon; self.alt = alt; self.time = time; self.speed = speed; self.accuracy = accuracy; self.course = course
    }
}

public enum GeoMath {
    public static func distance(_ aLat: Double, _ aLon: Double, _ bLat: Double, _ bLon: Double) -> Double {
        let r = 6_371_008.8, k = Double.pi / 180
        let dLat = (bLat - aLat) * k, dLon = (bLon - aLon) * k
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(aLat * k) * cos(bLat * k) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, h.squareRoot()))
    }
    public static func distance(_ a: GeoPoint, _ b: GeoPoint) -> Double { distance(a.lat, a.lon, b.lat, b.lon) }
    /// Degrees clockwise from north.
    public static func bearing(_ aLat: Double, _ aLon: Double, _ bLat: Double, _ bLon: Double) -> Double {
        let k = Double.pi / 180
        let y = sin((bLon - aLon) * k) * cos(bLat * k)
        let x = cos(aLat * k) * sin(bLat * k) - sin(aLat * k) * cos(bLat * k) * cos((bLon - aLon) * k)
        return (atan2(y, x) / k + 360).truncatingRemainder(dividingBy: 360)
    }
    public static func kmh(_ ms: Double) -> Double { ms * 3.6 }
    /// Seconds per kilometre, nil when standing.
    public static func pace(_ ms: Double) -> Double? { ms > 0.3 ? 1000 / ms : nil }
    public static func paceText(_ secondsPerKm: Double?) -> String {
        guard let s = secondsPerKm, s.isFinite, s < 3600 else { return "–" }
        let n = Int(s.rounded())
        return String(format: "%d:%02d", n / 60, n % 60)
    }
}

/// Rejects positions that cannot be true. Raw points are stored separately by the recorder.
public struct GpsFilter: Sendable {
    public enum Verdict: Equatable, Sendable { case accepted, inaccurate, old, jump }
    public var maxAccuracy: Double
    public var maxSpeed: Double
    public var maxAcceleration: Double
    public private(set) var last: GeoPoint?
    private var rejected = 0

    public init(maxAccuracy: Double = 30, maxSpeed: Double = 45, maxAcceleration: Double = 12) {
        self.maxAccuracy = maxAccuracy; self.maxSpeed = maxSpeed; self.maxAcceleration = maxAcceleration
    }

    public mutating func check(_ p: GeoPoint) -> Verdict {
        guard p.accuracy >= 0, p.accuracy <= maxAccuracy, abs(p.lat) <= 90, abs(p.lon) <= 180 else { return .inaccurate }
        guard let l = last else { last = p; return .accepted }
        let dt = p.time - l.time
        guard dt > 0 else { return .old }
        let d = GeoMath.distance(l, p)
        // the positions may be wrong by their accuracy, so this part of the distance is no speed
        let v = max(0, d - l.accuracy - p.accuracy) / dt
        let dv = p.speed >= 0 && l.speed >= 0 ? (p.speed - l.speed) / dt : 0
        if v > maxSpeed || p.speed > maxSpeed || dv > maxAcceleration {
            rejected += 1
            // after several "jumps" to the same area the old point was the wrong one
            if rejected >= 5 { last = p; rejected = 0; return .accepted }
            return .jump
        }
        rejected = 0
        last = p
        return .accepted
    }
}

public struct TrackStats: Codable, Equatable, Sendable {
    public var distance = 0.0, duration = 0.0, moving = 0.0, ascent = 0.0, descent = 0.0, top = 0.0
    public var minAlt: Double?, maxAlt: Double?
    public init() {}
    public var average: Double { moving > 0 ? distance / moving : 0 }
}

/// Adds points one by one. Height uses a 4 m threshold because GPS height is noisy.
public struct TrackBuilder: Sendable {
    public private(set) var stats = TrackStats()
    public private(set) var last: GeoPoint?
    private var anchor: Double?
    private var smooth: Double?
    public var pauseSpeed = 0.5
    public init() {}

    public mutating func add(_ p: GeoPoint) {
        defer { last = p }
        if let a = p.alt {
            let s = smooth.map { $0 + 0.3 * (a - $0) } ?? a
            smooth = s
            stats.minAlt = min(stats.minAlt ?? s, s)
            stats.maxAlt = max(stats.maxAlt ?? s, s)
            if let h = anchor {
                if s - h >= 4 { stats.ascent += s - h; anchor = s }
                if h - s >= 4 { stats.descent += h - s; anchor = s }
            } else { anchor = s }
        }
        guard let l = last else { return }
        let dt = p.time - l.time
        guard dt > 0 else { return }
        stats.duration += dt
        let d = GeoMath.distance(l, p)
        let v = p.speed >= 0 ? p.speed : d / dt
        // after a gap of more than 30 s (tunnel, pause) nobody knows whether the time was spent moving
        if v >= pauseSpeed, dt <= 30 { stats.moving += dt }
        if v >= pauseSpeed || dt > 30 { stats.distance += d }
        stats.top = max(stats.top, v)
    }

    /// After a pause: the next point starts a new piece of the track.
    public mutating func breakTrack() { last = nil }

    public static func stats(_ points: [GeoPoint]) -> TrackStats {
        var b = TrackBuilder()
        for p in points { b.add(p) }
        return b.stats
    }
}

// MARK: splits and ghost

public enum Splits {
    /// Seconds for each full kilometre, interpolated.
    public static func perKilometre(_ points: [GeoPoint]) -> [Double] {
        var out: [Double] = [], d = 0.0, lastMark = points.first?.time ?? 0, next = 1000.0
        for (a, b) in zip(points, points.dropFirst()) {
            let step = GeoMath.distance(a, b)
            while step > 0, d + step >= next {
                let t = a.time + (b.time - a.time) * (next - d) / step
                out.append(t - lastMark)
                lastMark = t
                next += 1000
            }
            d += step
        }
        return out
    }
}

/// Compares the running session with an older track or with a constant pace.
public struct Ghost: Sendable {
    private let distance: [Double], time: [Double]
    public let total: Double
    public let name: String

    public init?(points: [GeoPoint], name: String) {
        guard points.count >= 2 else { return nil }
        var d = [0.0], t = [0.0]
        for (a, b) in zip(points, points.dropFirst()) {
            let s = GeoMath.distance(a, b)
            guard s > 0, b.time > a.time else { continue }
            d.append(d[d.count - 1] + s)
            t.append(b.time - points[0].time)
        }
        guard d.count >= 2 else { return nil }
        distance = d; time = t; total = d[d.count - 1]; self.name = name
    }

    /// A computed partner, not a real position.
    public init(pace secondsPerKm: Double, kilometres: Double = 100) {
        distance = [0, kilometres * 1000]; time = [0, secondsPerKm * kilometres]; total = kilometres * 1000
        name = "Zielpace \(GeoMath.paceText(secondsPerKm))"
    }

    public func distance(at t: Double) -> Double { Self.interpolate(t, time, distance) }
    public func time(at d: Double) -> Double { Self.interpolate(d, distance, time) }
    /// Positive: the runner is ahead.
    public func lead(distance d: Double, time t: Double) -> (metres: Double, seconds: Double) {
        (d - distance(at: t), d <= total ? time(at: d) - t : 0)
    }

    static func interpolate(_ x: Double, _ xs: [Double], _ ys: [Double]) -> Double {
        guard x > xs[0] else { return ys[0] }
        guard x < xs[xs.count - 1] else { return ys[ys.count - 1] }
        var lo = 0, hi = xs.count - 1
        while hi - lo > 1 {
            let m = (lo + hi) / 2
            if xs[m] <= x { lo = m } else { hi = m }
        }
        let w = xs[hi] - xs[lo]
        return w > 0 ? ys[lo] + (ys[hi] - ys[lo]) * (x - xs[lo]) / w : ys[lo]
    }
}

/// Matches two descents on the same piste by position and compares the time at common points.
public enum RunCompare {
    public struct Gate: Equatable, Sendable { public var fraction: Double; public var reference: Double; public var own: Double }
    public struct Result: Equatable, Sendable { public var coverage: Double; public var gates: [Gate] }

    /// nil if the tracks do not cover the same route (less than 70 % within `within` metres).
    public static func compare(reference: [GeoPoint], own: [GeoPoint], within: Double = 40, gates n: Int = 5) -> Result? {
        guard reference.count >= 5, own.count >= 5 else { return nil }
        let step = max(reference.count / 100, 1)
        let samples = stride(from: 0, to: reference.count, by: step).map { $0 }
        var hits: [(Int, Int)] = [], from = 0
        for i in samples {
            let r = reference[i]
            var best = within, at: Int?
            // forwards only: a piste that crosses itself must not jump back
            for j in from..<min(own.count, from + max(own.count / 3, 30)) {
                let d = GeoMath.distance(r, own[j])
                if d < best { best = d; at = j }
            }
            if let a = at { hits.append((i, a)); from = a }
        }
        let coverage = Double(hits.count) / Double(samples.count)
        guard coverage >= 0.7, let first = hits.first else { return nil }
        let t0 = reference[first.0].time, u0 = own[first.1].time
        let result = (1...n).map { g -> Gate in
            let h = hits[min(g * hits.count / n, hits.count) - 1]
            return Gate(fraction: Double(g) / Double(n), reference: reference[h.0].time - t0, own: own[h.1].time - u0)
        }
        return Result(coverage: coverage, gates: result)
    }
}

// MARK: lift and descent without boot sensors

/// State machine for GPS and height only. With boot sensors the existing SessionEngine is used instead.
public struct DescentDetector: Sendable {
    public enum State: String, Codable, Sendable, CaseIterable {
        case idle, waiting, possibleLift, lift, possibleDescent, descent, paused
        public var title: String {
            switch self {
            case .idle: "Bereit"
            case .waiting: "Wartet"
            case .possibleLift: "Lift?"
            case .lift: "Lift"
            case .possibleDescent: "Abfahrt?"
            case .descent: "Abfahrt"
            case .paused: "Pause"
            }
        }
    }
    public struct Descent: Codable, Equatable, Sendable { public var start: Double; public var end: Double; public var drop: Double }
    public enum Event: Equatable, Sendable { case state(State), finished(Descent) }

    public private(set) var state = State.idle
    public private(set) var liftTime = 0.0, descentTime = 0.0, pauseTime = 0.0
    private var window: [(t: Double, alt: Double, v: Double)] = []
    private var since = 0.0, startAlt = 0.0, startTime = 0.0, lowest = 0.0, pauseStart = 0.0, lastT: Double?
    public init() {}

    public mutating func start(at t: Double) { self = DescentDetector(); state = .waiting; since = t }

    public mutating func add(t: Double, altitude: Double, speed: Double) -> [Event] {
        guard state != .idle else { return [] }
        if let l = lastT {
            guard t > l else { return [] }
            switch state {
            case .lift: liftTime += t - l
            case .descent: descentTime += t - l
            case .waiting, .paused: pauseTime += t - l
            default: break
            }
        }
        lastT = t
        window.append((t, altitude, speed))
        while let f = window.first, t - f.t > 20 { window.removeFirst() }
        guard let f = window.first, t - f.t >= 8 else { return [] }
        let rate = (altitude - f.alt) / (t - f.t)                      // m/s, positive = up
        let mean = window.map(\.v).reduce(0, +) / Double(window.count)
        let up = rate > 0.4 && mean < 12, down = rate < -0.35 && mean > 1.5, still = mean < 0.7
        var out: [Event] = []
        func go(_ s: State, _ out: inout [Event]) { state = s; since = t; out.append(.state(s)) }
        switch state {
        case .idle: break
        case .waiting:
            if up { go(.possibleLift, &out) } else if down { begin(); go(.possibleDescent, &out) }
        case .possibleLift:
            if !up { go(.waiting, &out) } else if t - since > 15 { go(.lift, &out) }
        case .lift:
            // a stopped lift stays a lift; only going down ends it
            if down { begin(); go(.possibleDescent, &out) } else if still && t - since > 300 { go(.waiting, &out) }
            if up { since = t }
        case .possibleDescent:
            lowest = min(lowest, altitude)
            if startAlt - altitude >= 15 { go(.descent, &out) } else if up || (still && t - since > 30) { go(.waiting, &out) }
        case .descent:
            lowest = min(lowest, altitude)
            if up && altitude - lowest > 12 { finish(&out); go(.possibleLift, &out) } else if still { pauseStart = t; go(.paused, &out) }
        case .paused:
            // a short stop on the piste belongs to the same descent
            if down { go(.descent, &out) } else if up && altitude - lowest > 12 { finish(&out); go(.possibleLift, &out) }
            else if t - pauseStart > 180 { finish(&out, end: pauseStart); go(.waiting, &out) }
        }
        return out
    }

    public mutating func stop(at t: Double) -> [Event] {
        var out: [Event] = []
        if state == .descent || state == .paused { finish(&out, end: state == .paused ? pauseStart : t) }
        state = .idle
        return out
    }

    private mutating func begin() {
        // the descent began at the highest point of the window
        let top = window.max { $0.alt < $1.alt }
        startAlt = top?.alt ?? 0; startTime = top?.t ?? 0; lowest = startAlt
    }
    private mutating func finish(_ out: inout [Event], end: Double? = nil) {
        let drop = startAlt - lowest
        if drop >= 15 { out.append(.finished(Descent(start: startTime, end: end ?? lastT ?? startTime, drop: drop))) }
    }
}

/// Factual speed messages. No targets, no records, no praise for going fast.
public struct SpeedAnnouncer: Sendable {
    public var interval: Double, change: Double     // seconds, km/h
    private var last: (t: Double, v: Double)?
    public init(interval: Double = 60, change: Double = 15) { self.interval = interval; self.change = change }
    public mutating func update(speed ms: Double, accuracy: Double, t: Double) -> String? {
        guard ms >= 0, ms < 45, accuracy >= 0, accuracy <= 25 else { return nil }
        let v = ms * 3.6
        guard v >= 5 else { return nil }
        if let l = last, t - l.t < 15 || (t - l.t < interval && abs(v - l.v) < change) { return nil }
        last = (t, v)
        return "\(Int(v.rounded())) Kilometer pro Stunde."
    }
}
