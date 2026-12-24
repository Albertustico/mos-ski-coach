import MosFusion

/// Focus mode: Alto:IQ, best values, places and trophies stay out of sight and out of hearing until the recording has ended.
/// Only the presentation changes. Recording, scoring, saving, sensor states and warnings know nothing about it, and it never
/// allows a sentence that another rule holds back.
public struct ScoreCurtain: Equatable, Sendable {
    public var on: Bool
    /// From START to STOP, also in a pause.
    public var recording: Bool
    /// STOP was tapped, the last run is still being saved.
    public var closing: Bool
    public init(on: Bool, recording: Bool, closing: Bool) { self.on = on; self.recording = recording; self.closing = closing }

    /// Screen, lock screen and answers. After STOP everything can be seen again.
    public var hides: Bool { on && recording }
    /// Voice, sounds and vibration that nobody asked for. The last run arrives after STOP and is not announced with its score either.
    public var silences: Bool { on && (recording || closing) }

    /// It can be switched on at any time. During a recording it only goes off in a pause, at a stop or on the lift.
    public static func maySwitch(on: Bool, recording: Bool, paused: Bool, phase: VoicePhase) -> Bool {
        on || !recording || paused || phase.resting
    }
    /// The answer to a question about a score.
    public static let answer = "Focus mode is on. Your score is back when you stop the recording."
}

public extension LiftReview {
    /// The same review without a number of the score. As in `parts`, nothing is there if the areas are not known.
    var partsWithoutScore: [String] {
        guard parts.count == 4, let focus else { return [] }
        return [parts[1], (evidence ?? "Next, work on \(focus.rawValue).") + " " + focus.advice(variant ?? 0), parts[3]]
    }
}
