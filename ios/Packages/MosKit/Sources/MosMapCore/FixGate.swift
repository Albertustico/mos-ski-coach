/// Which GPS positions belong to the recording. iOS hands over several at once and also late ones: after a pause the first
/// may still be from the pause, and after a change of the clock a position can seem to come from the future.
public struct FixGate: Sendable {
    /// iOS and the clock of the app may differ by this much without anything being wrong, s.
    static let slack = 0.5
    private let from: Double
    private var last: Double?

    /// `from`: START or the end of a pause, on the clock of the recording.
    public init(from: Double) { self.from = from }

    /// The time the position counts with, never later than `now`. nil: it is from before, from the future, or not newer than the one before.
    public mutating func accept(_ t: Double, now: Double) -> Double? {
        guard t.isFinite, t >= from, t <= now + Self.slack else { return nil }
        let time = min(t, now)
        guard time > last ?? -.infinity else { return nil }
        last = time
        return time
    }
}
