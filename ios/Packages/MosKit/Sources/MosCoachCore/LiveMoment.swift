import MosFusion

/// The moment something live is about. Every hint and tone of the descent carries it as far as the audio output, because each step on the
/// way can take time: the radio, the queue of the engine, the main thread, a sentence that still runs, a call that has the audio.
public struct LiveMoment: Equatable, Sendable {
    /// On the clock of the samples (`MosClock`).
    public let measured: Double
    /// s after which nobody may hear it any more.
    public let limit: Double
    public init(measured: Double, limit: Double) { self.measured = measured; self.limit = limit }

    /// What is said about a turn, the same limit as `TurnMetrics.justEnded(at:)`.
    public static func turn(_ m: TurnMetrics) -> LiveMoment { LiveMoment(measured: m.end, limit: SessionEngine.maxDelay) }
    /// The tone at the apex marks the moment itself.
    public static func tone(at t: Double) -> LiveMoment { LiveMoment(measured: t, limit: SessionEngine.maxToneDelay) }

    /// s that are left at `now`, 0 if it is too late or the time cannot be right. Boots and caller do not read the clock at the same
    /// moment, so 0.1 s in the future are allowed.
    public func remaining(_ now: Double) -> Double {
        let age = now - measured
        return age >= -0.1 && age < limit ? limit - max(age, 0) : 0
    }
    public func isCurrent(_ now: Double) -> Bool { remaining(now) > 0 }
}
