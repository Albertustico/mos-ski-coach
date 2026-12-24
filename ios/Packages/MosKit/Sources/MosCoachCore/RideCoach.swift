import Foundation
import MosFusion

/// The private instructor during the descent. It speaks rarely: one topic at a time, only about what both boots measured
/// reliably several times in a row, and it praises only what really became better after its own hint.
/// The limits are the ones the app already uses for its analysis. They are not validated on snow.
public struct RideCoach: Sendable {
    public enum Topic: String, CaseIterable, Sendable {
        case stance, edge, transition, pair, rhythm, leftStart, rightStart
        var correction: VoiceEvent {
            switch self {
            case .stance: return .rideStance
            // there is no recording for the right side, the one for both names no side
            case .edge, .rightStart: return .rideEdge
            case .transition: return .rideTransition
            case .pair: return .ridePair
            case .rhythm: return .rideRhythm
            case .leftStart: return .rideLeftStart
            }
        }
        var praise: VoiceEvent {
            switch self {
            case .stance: return .praiseStance
            case .edge, .rightStart: return .praiseEdge
            case .transition: return .praiseTransition
            case .pair: return .praisePair
            case .rhythm: return .praiseRhythm
            case .leftStart: return .praiseLeftStart
            }
        }
        var drill: Drill {
            switch self {
            case .stance: return .center
            case .edge, .transition: return .early
            case .pair: return .parallel
            case .rhythm: return .rhythm
            case .leftStart, .rightStart: return .symmetry
            }
        }
    }

    public static let window = 6
    public static let pause = 20.0              // between any two announcements
    public static let firstGap = 45.0           // doubles while nothing changes
    static let hintsPerRun = 2                  // the same topic, after that it rests until the next run

    private var recent: [TurnMetrics] = []
    private var lastSpoken = -Double.infinity
    private var nextHint = -Double.infinity
    private var gap = RideCoach.firstGap
    private var hints: [Topic: Int] = [:]
    /// The topic of the last hint and the turns since then.
    private var watching: Topic?
    private var since: [TurnMetrics] = []
    public init() {}

    public mutating func runStarted() { self = RideCoach() }

    /// Call at the end of each turn. nil: silence, which is the normal case.
    /// `speed`: the current speed in m/s, nil if it is unknown or out of date. Then the coach is silent.
    /// `personal`: how often the rider missed this drill in the past, 0...1.
    public mutating func turn(_ m: TurnMetrics, now: Double, speed: Double? = nil, personal: (Drill) -> Double = { _ in 0.4 }) -> VoiceEvent? {
        guard m.reliable == true, m.justEnded(at: now) else { return interrupt() }
        if let last = recent.last, m.start - last.end > 3 { recent = [] }      // stopped or lost turns in between
        recent = Array((recent + [m]).suffix(Self.window))
        if watching != nil { since = Array((since + [m]).suffix(Self.window)) }
        guard now - lastSpoken >= Self.pause, RideSafety.allowsSound(speed: speed, turn: m) else { return nil }

        if let topic = watching, let share = Self.missShare(topic, since) {
            if share <= 0.2 {
                watching = nil
                gap = Self.firstGap
                nextHint = now + gap
                lastSpoken = now
                return topic.praise
            }
            if since.count == Self.window && share >= 0.6 {
                watching = nil
                gap = min(180, gap * 2)
                nextHint = max(nextHint, lastSpoken + gap)
            }
        }
        guard now >= nextHint, watching == nil || since.count == Self.window else { return nil }

        let found = Topic.allCases.compactMap { topic -> (Topic, Double)? in
            guard hints[topic, default: 0] < Self.hintsPerRun, let share = Self.missShare(topic, recent), share >= 0.6 else { return nil }
            return (topic, share * (0.5 + personal(topic.drill)))
        }
        guard let topic = found.max(by: { $0.1 < $1.1 })?.0 else { return nil }
        hints[topic, default: 0] += 1
        watching = topic
        since = []
        lastSpoken = now
        nextHint = now + gap
        return topic.correction
    }

    /// Unreliable data: forget the evidence, keep the pauses.
    @discardableResult public mutating func interrupt() -> VoiceEvent? {
        recent = []
        since = []
        return nil
    }

    /// Share of missed turns. nil: fewer than five turns with a known result or one side missing.
    static func missShare(_ topic: Topic, _ turns: [TurnMetrics]) -> Double? {
        let right = turns.filter(\.isRight), left = turns.filter { !$0.isRight }
        guard turns.count >= 5, right.count >= 2, left.count >= 2 else { return nil }
        let results: [Bool]
        switch topic {
        case .stance: results = turns.map(\.backseat)
        case .edge: results = turns.map { $0.maxEdge > 30 && $0.earlyEdging < 50 }
        case .transition: results = turns.compactMap { t in t.transitionMS.map { $0 > (t.prediction?.surface == .soft ? 550 : 350) } }
        case .pair: results = turns.compactMap { $0.syncMS.map { abs($0) > 140 } }
        case .rhythm:
            guard let usual = OfflineCoach.median(turns.map(\.duration)), usual > 0 else { return nil }
            results = turns.map { abs($0.duration - usual) > 0.25 * usual }
            // half of the turns are always close to the median, so two of six already make an uneven rhythm
            return min(1, 2 * Double(results.filter { $0 }.count) / Double(results.count))
        case .leftStart, .rightStart:
            let (side, other) = topic == .leftStart ? (left, right) : (right, left)
            guard let usual = OfflineCoach.median(other.map(\.earlyEdging)) else { return nil }
            return Double(side.filter { $0.earlyEdging < usual - 20 }.count) / Double(side.count)
        }
        guard results.count >= 5 else { return nil }
        return Double(results.filter { $0 }.count) / Double(results.count)
    }
}

/// Maps the German cues of the engine to the recorded English announcements.
public extension VoiceEvent {
    /// `phone`: only with the iPhone in the pocket the coaching cues of the engine are used, otherwise `RideCoach` decides.
    init?(_ cue: Cue, phone: Bool) {
        switch cue.id {
        case "calib_start": self = .calibrationStart
        case "calib_done": self = .calibrationDone
        case "ready": self = .sensorBothReady
        case "shifted_run", "shifted": self = .sensorShifted
        case "lost_left": self = .sensorLeftMissing
        case "lost_right": self = .sensorRightMissing
        case "battery" where cue.side == .left: self = .sensorLeftBatteryLow
        case "phone_uneven" where phone: self = .rideRhythm
        case "phone_rhythm" where phone: self = .praiseRhythm
        default: return nil
        }
    }
}
