import MosFusion

/// A second view of an older run: its stored turns, chosen and weighted by today's rules. It changes nothing. The run keeps
/// its value and version, and this number counts in no best value, level, trophy or ranking.
public enum Rescore {
    /// nil if the run already has today's version, is not rated, has not kept every turn, or no 8 turns count.
    /// How each turn was detected and measured is not redone, that would need the raw data.
    public static func today(_ summary: RunSummary, turns: [TurnMetrics]) -> AltoScore? {
        guard summary.rated, summary.scoreVersion != AltoScore.currentVersion,
              !turns.isEmpty, turns.count == summary.turnCount else { return nil }
        return AltoScore.best(turns.sorted { $0.start < $1.start })
    }

    public static let note = "Your stored turns with today's selection and weighting. How each turn was measured is unchanged. This number is not saved and counts nowhere."
}
