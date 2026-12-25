import Foundation

/// What was counted before each turn of the running run. The engine may take turns back, for example after a hard stop or on
/// the way to the lift. Everything they had earned goes back as well. A turn is final when its run is finished.
public struct TurnMarks<State> {
    private var marks = [(end: Double, state: State)]()
    public init() {}
    /// Call it before the turn is counted.
    public mutating func keep(_ state: State, before turn: Double) { marks.append((turn, state)) }
    /// The states before all turns that ended at `time` or later, the oldest first. Empty: nothing to take back.
    public mutating func withdraw(from time: Double) -> [State] {
        guard let first = marks.firstIndex(where: { $0.end >= time }) else { return [] }
        let gone = marks[first...].map(\.state)
        marks.removeSubrange(first...)
        return gone
    }
    /// The run is finished or a new recording begins.
    public mutating func clear() { marks = [] }
}
