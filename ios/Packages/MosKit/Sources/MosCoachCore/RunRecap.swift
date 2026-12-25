import MosFusion

/// The last run of the recording, for the screen on the lift, at a stop and after STOP. It says the same as the voice, for
/// everyone who did not hear it, and it is there in every mode.
public struct RunRecap: Equatable, Sendable {
    public let run: Int
    /// nil: the run has none, or focus mode hides it.
    public let iq: Int?
    /// Against the last comparable run, with the reason.
    public let change: String?
    /// A new best of this style.
    public let best: String?
    /// What to do on the next run, or why this one has no score.
    public let text: String?
    /// The exercise that fits `text`, the same one the voice offers. nil in a mode that offers none.
    public let drill: Exercise?
    /// What was practised in this run and how often it was on target.
    public let practice: String?

    /// `review`: the one of this run. `scoreOnly`: the rider wants no advice. nil: a run with the iPhone, or nothing may be shown.
    public init?(run: Int, summary: RunSummary, review: LiftReview?, mode: SkiMode, practice: String? = nil, scoreOnly: Bool, hidingScore: Bool) {
        guard summary.phone == nil else { return nil }
        self.run = run
        self.practice = scoreOnly ? nil : practice
        guard let score = summary.altoIQ, let review, review.iq == score else {
            iq = nil; change = nil; best = nil; drill = nil
            text = summary.needsConfirmation ? "No turns were recognised. Confirm under Activity that it was a ski run."
                : summary.unratedReason ?? "No \(ScoreName.title). It needs \(AltoScore.turnsNeeded) measured turns in a row in one style."
            return
        }
        if scoreOnly && hidingScore { return nil }
        iq = hidingScore ? nil : score
        change = hidingScore ? nil : review.change
        best = hidingScore || review.personalBest != true ? nil : review.recordLines().last
        text = scoreOnly ? nil : hidingScore ? review.partsWithoutScore.dropFirst().first : review.advice
        drill = scoreOnly ? nil : review.exercise(in: mode)
    }
}
