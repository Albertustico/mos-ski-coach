import Foundation

/// One motion sample of the iPhone in the thigh pocket. All vectors in the frame of the phone.
public struct PhoneSample: Sendable {
    public var t: Double
    /// Direction of gravity (points down), length 1.
    public var gravity: Vec3
    /// rad/s, bias already removed by iOS.
    public var rotation: Vec3
    /// Total acceleration without the rest offset, in g: gravity + user acceleration.
    public var acceleration: Vec3
    public init(t: Double, gravity: Vec3, rotation: Vec3, acceleration: Vec3) {
        self.t = t; self.gravity = gravity; self.rotation = rotation; self.acceleration = acceleration
    }
}

/// Only the GPS-connected part observed while the detector was in the lift state.
/// No coordinates in the summary, no extrapolation to the station or over a dropout.
public struct PhoneLift: Codable, Equatable, Sendable {
    public let start: Double
    public private(set) var end: Double
    public private(set) var seconds = 0.0
    public private(set) var distance = 0.0
    public private(set) var fixes = 1

    init(_ first: LocationFix) { start = first.t; end = first.t }

    mutating func record(_ point: LocationFix, after previous: LocationFix?) {
        guard point.t > end else { return }
        if let previous, previous.t == end, GPSLink.connected(previous, point) {
            seconds += point.t - previous.t
            distance += GPSLink.metres(previous, point)
        }
        fixes += 1
        end = point.t
    }
}

/// Results of a run that was recorded with the phone only. They are not edge angles.
public struct PhoneSummary: Codable, Equatable, Sendable {
    /// Estimated inclination of the body in degrees, median and maximum over the turns whose speed was known. nil without any: that is
    /// unknown and not upright.
    public var inclination: Double?, maxInclination: Double?
    /// Median duration of the turns to each side in seconds, nil without such turns.
    public var leftSeconds: Double?, rightSeconds: Double?
    /// 0...100, nil with fewer than 8 turns in a row.
    public var rhythm: Double?
    /// The user saved the whole recording, because no descent was recognised.
    public var manual: Bool?
    /// Standalone phone-only activity, excluded from downhill performance totals at capture.
    public var isLift: Bool?
    /// Duration supported by connected positions only, excluding GPS holes.
    public var liftSeconds: Double?
    /// Legacy observations preceding this run in the same recording.
    public var liftsBefore: [PhoneLift]?
    public init() {}

    /// Of the turns with a known inclination.
    public mutating func lean(_ turns: [TurnMetrics]) {
        let known = turns.compactMap(\.inclination)
        inclination = known.isEmpty ? nil : median(known)
        maxInclination = known.max()
    }

    /// Runs saved before the values could be unknown contain 0 for it.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        maxInclination = try c.decodeIfPresent(Double.self, forKey: .maxInclination).flatMap { $0 > 0 ? $0 : nil }
        inclination = maxInclination == nil ? nil : try c.decodeIfPresent(Double.self, forKey: .inclination)
        leftSeconds = try c.decodeIfPresent(Double.self, forKey: .leftSeconds)
        rightSeconds = try c.decodeIfPresent(Double.self, forKey: .rightSeconds)
        rhythm = try c.decodeIfPresent(Double.self, forKey: .rhythm)
        manual = try c.decodeIfPresent(Bool.self, forKey: .manual)
        isLift = try c.decodeIfPresent(Bool.self, forKey: .isLift)
        liftSeconds = try c.decodeIfPresent(Double.self, forKey: .liftSeconds)
        liftsBefore = try c.decodeIfPresent([PhoneLift].self, forKey: .liftsBefore)
    }
}

/// What arrived during a session with the phone. Shows after STOP whether the sensors work, also at home.
public struct PhoneCheck: Equatable, Sendable {
    public var seconds = 0.0
    public var samples = 0
    /// Changes of the direction of rotation, with or without speed. Not the same as ski turns.
    public var swings = 0
    /// Best accuracy of the location in metres, nil without a location.
    public var accuracy: Double?
    public var barometer = false
    public init() {}
}

/// Turns the pocket motion into a signed inclination. How the phone lies in the pocket does not matter: only the
/// rotation about the vertical axis is used, and gravity shows where the vertical is.
struct PhoneMotion: Sendable {
    private let cfg: FusionConfig
    private var last: Double?
    private(set) var swings = 0
    private var side = 0.0
    private var a = 0.0, b = 0.0        // two low passes in a row, deg/s, right turns positive

    init(config: FusionConfig) { cfg = config }

    /// Do not blend rotations across a pause, a pocket change during a stop or a motion outage.
    /// The diagnostic counts already observed in this session remain valid.
    mutating func breakContinuity() {
        // Keep only the previous timestamp. A long gap gives the new sample
        // full weight instead of a fabricated zero at the next turn boundary.
        a = 0; b = 0; side = 0
    }

    /// Roll is the inclination that keeps the balance in a turn with this speed and turn rate: atan(v * w / g).
    mutating func push(_ s: PhoneSample, speed: Double) -> BodySample {
        let down = s.gravity.unit
        // counterclockwise about "up" is a left turn, so the rate about "down" is positive to the right
        let right = s.rotation.dot(down) * deg
        let k = 1 - exp(-2 * .pi * cfg.phoneLowPass * max(s.t - (last ?? s.t), 0))      // after a hole the old rate fades with it
        last = s.t
        a += k * (right - a)
        b += k * (a - b)
        if abs(b) > cfg.phoneSwing, (b > 0) != (side > 0) || side == 0 {
            if side != 0 { swings += 1 }
            side = b
        }
        return BodySample(roll: Self.inclination(speed, b, cfg), yawRate: -b, g: s.acceleration.norm)
    }

    private static func inclination(_ speed: Double, _ rate: Double, _ cfg: FusionConfig) -> Double { atan2(speed * rate * rad, cfg.g) * deg }

    /// Largest inclination of a whole turn from its change of direction. Bending and stretching the leg in a turn also
    /// rotates the thigh about the vertical, but cancels out over the turn, so this is steadier than the highest sample.
    static func inclination(turn: TurnMetrics, samples: [PairedSample], speed: Double, config cfg: FusionConfig) -> Double {
        let rates = samples.filter { $0.t >= turn.start && $0.t <= turn.end }.map(\.left.yawRate)
        // mean to peak of a half sine, then undo the two low passes at the frequency of the turn
        let f = 1 / (2 * max(turn.duration, 0.1)) / cfg.phoneLowPass
        return inclination(speed, abs(mean(rates)) * .pi / 2 * (1 + f * f), cfg)
    }
}

extension RunSummary {
    /// Summary of a phone run. Everything that needs the boot sensors stays empty, above all edges and the index.
    public static func phone(turns: [TurnMetrics], config: FusionConfig) -> RunSummary {
        var s = RunSummary(), p = PhoneSummary()
        s.turnCount = turns.count
        if !turns.isEmpty {
            p.lean(turns)
            s.gPeak = median(turns.map(\.gPeak))
            let l = turns.filter { !$0.isRight }.map(\.duration), r = turns.filter(\.isRight).map(\.duration)
            if !l.isEmpty { p.leftSeconds = median(l) }
            if !r.isEmpty { p.rightSeconds = median(r) }
            // a turn that a hole in the data has swallowed ends the row
            var unbroken = config
            unbroken.maxTurnGap = AltoScore.maxPause
            if let best = SkiIndex.scoredSegment(turns, config: unbroken) {
                p.rhythm = SkiIndex.subScores(best).rhythm
                s.sub.rhythm = p.rhythm ?? 0
            }
        }
        s.phone = p
        return s
    }
}
