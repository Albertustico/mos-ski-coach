import MosFusion

public extension RunSummary {
    /// How the four parts count in the `altoIQ` of this run, for the score details. nil without a score.
    var scoreWeighting: String? {
        guard altoIQ != nil else { return nil }
        guard let score, score.version == AltoScore.currentVersion else {
            return "This run was scored by an earlier version. Its score stays as it is and is not compared with newer ones."
        }
        let c = ScoreContract.of(score.style)
        let parts = zip(Metric.pillars, [c.balance, c.edging, c.rotary, c.rhythm])
            .map { "\($0) \(Int(($1 * 100).rounded()))%" }.joined(separator: ", ")
        let reason = c == .standard
            ? "These are the standard weights. There is not enough evidence for special ones in this style."
            : "In short turns, turning both legs together counts a little more and edging a little less than usual. That follows ski teaching. How much is our own assumption and not tested on snow."
        return "\(score.style.title): \(parts). \(reason) Speed is not part of the score. On ice, soft and uneven snow Edging and Rotary get a small allowance, 8% of what is missing to 100. How steep the slope is does not count."
    }
}
