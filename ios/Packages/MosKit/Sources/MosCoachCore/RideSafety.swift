import MosFusion

/// The one rule for sound during the descent, for every mode, for speech as well as for tones.
/// The limits are assumptions and not validated on snow.
public enum RideSafety {
    public static let maximumSpeed = 17.0       // m/s. Faster than that the skier needs the attention for the slope

    /// `speed` in m/s, nil: unknown or out of date. `turn`: the last reliable turn of this run, for the snow.
    public static func allowsSound(speed: Double?, turn: TurnMetrics?) -> Bool {
        guard let speed = known(speed), speed <= maximumSpeed else { return false }
        return !difficultSnow(turn)
    }

    static func difficultSnow(_ turn: TurnMetrics?) -> Bool {
        guard let p = turn?.prediction else { return false }
        // uneven snow is measured on its own. How well the vibration fits a type of snow says nothing about it
        return p.chopped == true || p.surface == .ice && (p.surfaceConfidence ?? 0) >= 55
    }

    static func known(_ speed: Double?) -> Double? {
        speed.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }
}

/// What one live state means for the voice.
public struct RideMoment: Sendable {
    public let phase: VoicePhase
    /// Neither a run nor a lift ride is recognised, and no measured speed says that the rider moves. The speed may be
    /// unknown, for example indoors. That is enough for the voice test the rider asks for, and for nothing else.
    public let allowsVoiceTest: Bool

    /// `turn`: the last reliable turn of this run.
    public init(_ live: LiveState, turn: TurnMetrics?) {
        phase = VoicePhase(live, turn: turn)
        allowsVoiceTest = live.state == .pause && (RideSafety.known(live.knownSpeed) ?? 0) < 1
    }
}

public extension VoicePhase {
    /// What `MosVoice.enter` has to be told. `uncertain` is silence: nothing starts, and what is running stops.
    init(state: SkiState, speed: Double?, turn: TurnMetrics?) {
        switch state {
        case .run: self = RideSafety.allowsSound(speed: speed, turn: turn) ? .ride : .uncertain
        case .lift: self = .lift
        case .pause: self = RideSafety.known(speed).map { $0 < 1 } == true ? .stopped : .uncertain
        }
    }

    init(_ live: LiveState, turn: TurnMetrics?) { self.init(state: live.state, speed: live.knownSpeed, turn: turn) }

    /// Only here is there time for debriefs, questions and results.
    var resting: Bool { self == .lift || self == .stopped }
}

/// The top speed is information after the run. It is never announced while skiing and never compared with a record,
/// because it must not become a goal.
public enum TopSpeed {
    /// nil: say nothing, because the skier is moving or the speed was not measured.
    public static func sentence(_ metersPerSecond: Double?, phase: VoicePhase) -> String? {
        guard phase.resting, let v = RideSafety.known(metersPerSecond), v > 0 else { return nil }
        return "Top speed \(Int((v * 3.6).rounded())) kilometers per hour."
    }
}

public extension RunSummary {
    /// The engine starts both at 0 and only counts up, so 0 means that nothing was measured.
    var measuredTopSpeed: Double? { topSpeed.isFinite && topSpeed > 0 ? topSpeed : nil }
    var measuredDescent: Double? { descent.isFinite && descent > 0 ? descent : nil }
}
