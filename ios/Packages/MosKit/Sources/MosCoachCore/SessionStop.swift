import MosFusion

public extension VoicePhase {
    static let stopSpeedAge = 3.0       // seconds, as long as a speed counts as current

    /// What the voice may be told after STOP. The tap is no proof that the rider stands still: only a current measurement is.
    /// `age`: seconds since `live` arrived. `uncertain` means silence, the screen then confirms the saving.
    static func afterStop(_ live: LiveState?, age: Double) -> VoicePhase {
        guard let live, age >= 0, age <= stopSpeedAge, live.state != .run,
              let speed = live.knownSpeed, speed.isFinite, speed >= 0 else { return .uncertain }
        if speed < 1 { return .stopped }
        // a recognised lift ride, no faster than a lift goes
        return live.state == .lift && speed <= 8 ? .lift : .uncertain
    }
}
