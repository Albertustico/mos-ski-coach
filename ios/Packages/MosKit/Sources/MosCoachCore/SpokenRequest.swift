import Foundation
import MosFusion

/// Something the rider asks to hear: a tip once more, or the Alto:IQ of the last run. This is the one rule for the screen
/// and for Siri. The voice still has the last word, for example during a call.
public struct SpokenRequest: Equatable, Sendable {
    public enum Refusal: Equatable, Sendable {
        case muted, silentMode, listening, moving, liftOnly, notRecording, nothing, scoreHidden
        /// For the screen. A refusal is never spoken.
        public var text: String {
            switch self {
            case .muted: return "The coach is muted."
            case .silentMode: return "The voice is off in this mode."
            case .listening: return "The coach is listening."
            case .moving: return "Only when you are known to stand still or sit on the lift."
            case .liftOnly: return "The coach only speaks on the lift."
            case .notRecording: return "Start a recording first."
            case .nothing: return "Nothing to repeat for this run."
            case .scoreHidden: return ScoreCurtain.answer
            }
        }
    }
    public var recording: Bool
    /// The present phase from a measurement that is not out of date.
    public var phase: VoicePhase
    /// Tapped on the screen. Without a recording nothing is known about the movement, so Siri then gets no answer.
    public var byTap: Bool
    public var muted: Bool
    public var silentMode: Bool
    public var liftOnly: Bool
    public var listening: Bool
    public init(recording: Bool, phase: VoicePhase, byTap: Bool, muted: Bool, silentMode: Bool, liftOnly: Bool, listening: Bool) {
        self.recording = recording; self.phase = phase; self.byTap = byTap; self.muted = muted
        self.silentMode = silentMode; self.liftOnly = liftOnly; self.listening = listening
    }

    /// nil: it may be spoken.
    public var refusal: Refusal? {
        if muted { return .muted }
        if silentMode { return .silentMode }
        if listening { return .listening }
        guard recording else { return byTap ? nil : .notRecording }
        guard phase.resting else { return .moving }
        return liftOnly && phase != .lift ? .liftOnly : nil
    }
}

/// The Alto:IQ of the run that ended last in this recording. It comes from `RunSummary.altoIQ` and never from a single turn.
public struct LastRunScore: Equatable, Sendable {
    public let run: Int
    public let iq: Int?
    public init(run: Int, summary: RunSummary) { self.run = run; iq = summary.altoIQ }

    /// `run`: number of the last run that began. A score of an earlier run is not passed off as the last one.
    public static func sentence(_ score: Self?, run: Int) -> String {
        guard run > 0 else { return "No finished run in this recording yet." }
        guard let score, score.run == run else { return "The last run is not saved yet." }
        return score.iq.map { "\(ScoreName.title) \($0) for your last run." } ?? "No \(ScoreName.title) for your last run."
    }
}
