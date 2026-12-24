import Foundation
import MosFusion

/// What is said when the rider stops, from the choices under "When you stop".
public struct StopSummary: Equatable, Sendable {
    public var scoreOnly, score, focus, terrain, achievements, angles, speed: Bool
    public init(scoreOnly: Bool, score: Bool, focus: Bool, terrain: Bool, achievements: Bool, angles: Bool, speed: Bool) {
        self.scoreOnly = scoreOnly; self.score = score; self.focus = focus; self.terrain = terrain
        self.achievements = achievements; self.angles = angles; self.speed = speed
    }

    /// `debrief`: what `LiftBuilder` made of the run, its first line is the score. It is not used with `scoreOnly`.
    /// A value that was not measured adds nothing.
    /// `hidingScore`: focus mode. `debrief` then comes without the score line, and no best value is added.
    public func cues(_ review: LiftReview, debrief: [Cue], phase: VoicePhase, hidingScore: Bool = false) -> [Cue] {
        var cues = !scoreOnly ? debrief : hidingScore ? [] : [Cue.speech("\(ScoreName.title) \(review.iq)")]
        if !score && !scoreOnly && !hidingScore && !cues.isEmpty { cues.removeFirst() }
        if focus, let value = review.focusReading { cues.append(.speech(value)) }
        if terrain, let kind = review.terrain { cues.append(.speech("Mostly " + kind)) }
        if scoreOnly, !hidingScore, achievements, review.personalBest == true, let line = review.recordLines().first { cues.append(.speech(line)) }
        if angles, let left = review.left, let right = review.right {
            cues.append(.speech("Left \(Int(left.rounded())), right \(Int(right.rounded())) degrees."))
        }
        if speed, let text = TopSpeed.sentence(review.peakKPH.map { Double($0) / 3.6 }, phase: phase) { cues.append(.speech(text)) }
        return cues
    }

    /// The ways to say how the run stands against the best of its style, for the one that was not heard lately.
    public func recordLines(_ review: LiftReview, hidingScore: Bool = false) -> [String] {
        !hidingScore && !scoreOnly && achievements ? review.recordLines() : []
    }
}
