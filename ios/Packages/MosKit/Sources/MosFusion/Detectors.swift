import Foundation

public enum SkiState: String, Codable, Sendable {
    case pause = "Pause", run = "Abfahrt", lift = "Lift"
    /// Shown in the app. The raw value stays as it is, because saved runs contain it.
    public var title: String {
        switch self {
        case .pause: return "Pause"
        case .run: return "Run"
        case .lift: return "Lift"
        }
    }
}

/// State machine, one step per second.
public struct LiftDetector: Sendable {
    public private(set) var state = SkiState.pause
    public private(set) var climbRate = 0.0
    private let cfg: FusionConfig
    private var altitude: Double?
    private var hasRate = false
    private var quietAscent = 0.0
    private var afterRun = false
    private var climb = 0.0, near = 0.0, stop = 0.0, since = 1e9

    public init(config: FusionConfig = FusionConfig()) { cfg = config }

    /// Drop vertical-rate evidence across a phone height outage. The current phase and
    /// independent GPS stop/line evidence survive. The next valid height is a new anchor.
    mutating func forgetHeight() {
        altitude = nil
        hasRate = false
        climbRate = 0
        climb = 0
        quietAscent = 0
    }

    /// `speed` nil: unknown. It is neither standing nor moving then.
    /// `quiet`: other sensors have shown for long enough that the run is over.
    public mutating func step(altitude alt: Double?, speed: Double? = 0, rollVariance: Double = 0,
                              edgeChanges: Int = 0, onLiftLine: Bool = false, dt: Double = 1,
                              quickLift: Bool = false, quiet: Bool = false) -> SkiState {
        var rising = false
        if let alt {
            if let old = altitude {
                let r = (alt - old) / dt
                rising = r > cfg.liftClimb && r < 8
                climbRate = hasRate ? climbRate + (r - climbRate) * dt / (10 + dt) : r
                hasRate = true
            }
            altitude = alt
        }
        let calm = rollVariance < 4 && edgeChanges == 0
        climb = climbRate > cfg.liftClimb && calm ? climb + dt : 0
        near = onLiftLine && calm && (speed ?? 0) > cfg.pauseSpeed ? near + dt : 0
        stop = speed.map { $0 < cfg.pauseSpeed } == true ? stop + dt : 0
        since += dt
        let descending = speed.map { climbRate < cfg.runSink && $0 > cfg.runSpeed && edgeChanges >= 2 }
            ?? (climbRate < cfg.blindSink && edgeChanges >= cfg.blindEdgeChanges)
        var want = state
        quietAscent = rising && calm && afterRun && dt <= 2 ? quietAscent + dt : 0
        let confirmed = quickLift && afterRun
            ? quietAscent > 15
            : (climb >= cfg.liftClimbSeconds || near >= cfg.stateHold)
        if confirmed {
            want = .lift
        } else if descending {
            want = .run
        } else if quiet || (stop > cfg.pauseSeconds && climbRate <= cfg.liftClimb) {
            want = .pause
        }
        if want != state && since >= cfg.stateHold {
            state = want
            if want == .run { afterRun = true }
            if want == .lift { afterRun = false; quietAscent = 0 }
            since = 0
        }
        return state
    }
}

/// A passive estimate, never checked with real jumps: nothing may praise, rank or ask for it. `t` is the take-off.
public struct Jump: Codable, Equatable, Sendable {
    public var t: Double
    public var airTime: Double
    public init(t: Double, airTime: Double) { self.t = t; self.airTime = airTime }
    /// Only for a landing as high as the take-off. On a slope this is not the height above the snow, so it is not shown.
    public var height: Double { 9.81 * airTime * airTime / 8 }
}

public struct JumpDetector: Sendable {
    private let cfg: FusionConfig
    private var start: Double?
    private var landingEnd: Double?
    private var air = 0.0
    private var last: Double?
    /// A force was measured since the last interruption. A flight whose beginning is unknown has no length.
    private var grounded = false
    public init(config: FusionConfig = FusionConfig()) { cfg = config }

    /// Forgets an open flight or landing. For everything that interrupts the measurement.
    public mutating func reset() { start = nil; landingEnd = nil; air = 0; last = nil; grounded = false }

    public mutating func push(t: Double, gLeft: Double, gRight: Double) -> Jump? {
        guard t.isFinite, gLeft.isFinite, gRight.isFinite else { reset(); return nil }
        if let last, t <= last || t - last > cfg.jumpMaxGap { reset() }
        last = t
        if gLeft < cfg.freefallG && gRight < cfg.freefallG {
            if start == nil, grounded { start = t }
            return nil
        }
        grounded = true
        if let s = start {
            if t - s > cfg.minAirTime, t - s <= cfg.maxAirTime {
                landingEnd = t
                air = t - s
            }
            start = nil
        }
        guard let end = landingEnd else { return nil }
        if t - end > cfg.landingWindow {
            landingEnd = nil
        } else if max(gLeft, gRight) > cfg.landingG {
            landingEnd = nil
            return Jump(t: end - air, airTime: air)
        }
        return nil
    }
}

/// Pairs samples of both sensors by the nearest timestamp.
public struct SamplePairer: Sendable {
    private var left: [SensorSample] = [], right: [SensorSample] = []
    public var tolerance = 0.006
    public init() {}

    public mutating func add(_ samples: [SensorSample], side: Side) -> [(SensorSample, SensorSample)] {
        // After a time sync the clock may step back. Older samples from the future would block the queue for seconds.
        if let first = samples.first {
            if side == .left { left.removeAll { $0.t >= first.t } } else { right.removeAll { $0.t >= first.t } }
        }
        if side == .left { left += samples } else { right += samples }
        var out: [(SensorSample, SensorSample)] = []
        var i = 0, j = 0
        while i < left.count && j < right.count {
            let d = left[i].t - right[j].t
            // Independent 10 Hz clocks can differ in phase by up to 50 ms.
            let window = left[i].lowRate && right[j].lowRate ? 0.051 : tolerance
            if abs(d) > window {
                if d < 0 { i += 1 } else { j += 1 }
            } else if d < 0, i + 1 < left.count, abs(left[i + 1].t - right[j].t) < abs(d) {
                i += 1
            } else if d > 0, j + 1 < right.count, abs(left[i].t - right[j + 1].t) < abs(d) {
                j += 1
            } else {
                out.append((left[i], right[j]))
                i += 1
                j += 1
            }
        }
        left.removeFirst(i)
        right.removeFirst(j)
        // one sensor missing: do not let the other queue grow
        if left.count > 520 { left.removeFirst(left.count - 520) }
        if right.count > 520 { right.removeFirst(right.count - 520) }
        return out
    }

    public mutating func reset() { left = []; right = [] }
}

/// Quarter-second vibration windows, one vote per window, independent of BLE rate.
struct SnowNormalizer: Sendable {
    private var history: [(Double,Double)] = []
    private(set) var scale = 1.0
    mutating func update(_ t: Double, rms: Double) {
        guard t - (history.last?.0 ?? -1e9) >= 0.25 else { return }
        history.removeAll { t - $0.0 > 300 }
        guard rms >= 8 else { return }
        history.append((t,rms*rms))
        guard history.count >= 40 else { scale = 1; return }
        let energies = history.map { $0.1 }.sorted()
        let lo = sqrt(energies[energies.count/5])
        let hi = sqrt(energies[energies.count*4/5])
        // Retain absolute priors on homogeneous snow.
        let target = hi-lo < 15 ? 1 : clamp((lo/60 + hi/120)/2, 0.65, 1.45)
        scale += 0.08*(target-scale)
    }
}

/// Confirm a peak on the first small decline. Rearm only across neutral.
struct ApexDetector: Sendable {
    private var peak = 0.0, last = -1.0, lateral = 0.0
    private var sent = false
    private var cleanTime = 0.0
    mutating func push(_ s: PairedSample) -> Double? {
        let angle = abs(s.meanRoll - s.beta)
        let dt = s.t-last
        // smoothed as in `TurnQuality.evaluate`, so that the same limit means the same
        let jerk = ((s.left.linY+s.right.linY)/2 - lateral)/(0.055+max(dt,0))
        last = s.t
        lateral = dt > 0.06 || dt <= 0 ? (s.left.linY+s.right.linY)/2 : lateral + jerk*dt
        if angle < 6 || dt > 0.06 || dt <= 0 {
            peak = 0
            sent = false
            cleanTime = 0
            return nil
        }
        let aligned = abs(s.left.roll-s.right.roll) < 6 && abs(s.left.yawRate-s.right.yawRate) < 12
        cleanTime = aligned && abs(jerk) < 24 && s.g > 1.08 ? cleanTime + dt : 0
        peak = max(peak,angle)
        guard !sent, peak >= 25, peak-angle >= 0.35 else { return nil }
        sent = true
        guard peak-angle < 4, cleanTime >= 0.08,
              (s.left.pitch+s.right.pitch)/2 > -3 else { return nil }
        return peak
    }
}
