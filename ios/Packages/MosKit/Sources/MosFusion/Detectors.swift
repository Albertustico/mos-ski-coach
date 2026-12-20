import Foundation

public enum SkiState: String, Codable, Sendable {
    case pause = "Pause", run = "Abfahrt", lift = "Lift"
}

/// State machine, one step per second.
public struct LiftDetector: Sendable {
    public private(set) var state = SkiState.pause
    public private(set) var climbRate = 0.0
    private let cfg: FusionConfig
    private var altitude: Double?
    private var hasRate = false
    private var climb = 0.0, near = 0.0, stop = 0.0, since = 1e9

    public init(config: FusionConfig = FusionConfig()) { cfg = config }

    public mutating func step(altitude alt: Double?, speed: Double = 0, rollVariance: Double = 0,
                              edgeChanges: Int = 0, onLiftLine: Bool = false, dt: Double = 1) -> SkiState {
        if let alt {
            if let old = altitude {
                let r = (alt - old) / dt
                climbRate = hasRate ? climbRate + (r - climbRate) * dt / (10 + dt) : r
                hasRate = true
            }
            altitude = alt
        }
        let calm = rollVariance < 4 && edgeChanges == 0
        climb = climbRate > cfg.liftClimb && calm ? climb + dt : 0
        near = onLiftLine && calm && speed > cfg.pauseSpeed ? near + dt : 0
        stop = speed < cfg.pauseSpeed ? stop + dt : 0
        since += dt
        var want = state
        if climb >= cfg.liftClimbSeconds || near >= cfg.stateHold {
            want = .lift
        } else if climbRate < cfg.runSink && speed > cfg.runSpeed && edgeChanges >= 2 {
            want = .run
        } else if stop > cfg.pauseSeconds && climbRate <= cfg.liftClimb {
            want = .pause
        }
        if want != state && since >= cfg.stateHold {
            state = want
            since = 0
        }
        return state
    }
}

public struct Jump: Codable, Equatable, Sendable {
    public var t: Double
    public var airTime: Double
    public init(t: Double, airTime: Double) { self.t = t; self.airTime = airTime }
    public var height: Double { 9.81 * airTime * airTime / 8 }
}

public struct JumpDetector: Sendable {
    private let cfg: FusionConfig
    private var start: Double?
    private var landingEnd: Double?
    private var air = 0.0
    public init(config: FusionConfig = FusionConfig()) { cfg = config }

    public mutating func push(t: Double, gLeft: Double, gRight: Double) -> Jump? {
        if gLeft < cfg.freefallG && gRight < cfg.freefallG {
            if start == nil { start = t }
            return nil
        }
        if let s = start {
            if t - s > cfg.minAirTime {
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
