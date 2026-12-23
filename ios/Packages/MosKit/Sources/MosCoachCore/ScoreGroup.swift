import MosFusion

public extension RunSummary {
    /// Alto:IQ of two runs may only be compared, as a trend or a record, within the same group: the same way of
    /// computing it and the same kind of turn.
    var scoreGroup: String { "\(scoreVersion ?? "")|\(score?.style.rawValue ?? "")" }
}
