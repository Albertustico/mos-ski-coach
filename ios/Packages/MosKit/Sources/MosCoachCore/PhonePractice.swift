import MosFusion

/// Two duration drills. These bands are practice targets, not technique grades.
public enum PhoneExercise: String, CaseIterable, Sendable {
    case steady, pairs

    public var title: String { self == .steady ? "Steady eight" : "Even pairs" }
    public var instruction: String {
        switch self {
        case .steady: return "Choose a comfortable pace. Count one beat per turn. Try eight turns within 20% of your own median time."
        case .pairs: return "Count one, two at your natural pace. In each of four pairs, aim for the shorter turn to last at least 80% of the longer one."
        }
    }

    public func message(met: Bool) -> String {
        switch (self, met) {
        case (.steady, true): return "Eight steady turns."
        case (.steady, false): return "Turn times varied."
        case (.pairs, true): return "Four even pairs."
        case (.pairs, false): return "Pair timing varied."
        }
    }
}

/// One complete block of consecutive alternating turns. The source supplies timestamps in seconds.
/// No edge, angle or pressure inputs, no ranking by speed.
public struct PhoneBlock: Equatable, Sendable {
    public let start, end, medianSeconds: Double
    public let durations: [Double]
    public let firstRight: Bool
    public let steadyTurns, evenPairs: Int

    fileprivate init(_ rows: [TurnMetrics]) {
        let d = rows.map(\.duration), ordered = d.sorted()
        let center = (ordered[3] + ordered[4]) / 2
        start = rows[0].start
        end = rows[7].end
        firstRight = rows[0].isRight
        durations = d
        medianSeconds = center
        steadyTurns = d.filter { abs($0 - center) <= center * 0.20 + 1e-9 }.count
        evenPairs = stride(from: 0, to: 8, by: 2).filter { i in
            min(d[i], d[i+1]) + 1e-9 >= 0.80 * max(d[i], d[i+1])
        }.count
    }

    public func meets(_ exercise: PhoneExercise) -> Bool {
        exercise == .steady ? steadyTurns == 8 : evenPairs == 4
    }
}

/// A live exercise never catches up with audio for an old turn. The finished-run
/// analysis below uses the stored measurements independently, without a playback clock.
public struct PhonePractice: Sendable {
    private static let config = FusionConfig()
    private var row: [TurnMetrics] = []
    private var last: TurnMetrics?
    private var admittedAfter = -Double.infinity
    private var lastHint = -Double.infinity
    public private(set) var latest: PhoneBlock?
    public var count: Int { row.count }
    public init() {}

    /// Clearing a row never removes a safety cooldown or admits an already handled sample.
    public mutating func interrupt(at time: Double) {
        row.removeAll(keepingCapacity: true)
        last = nil
        latest = nil
        if time.isFinite { admittedAfter = max(admittedAfter, time) }
    }

    public mutating func turn(_ m: TurnMetrics, live: LiveState, now: Double,
                              exercise: PhoneExercise, audio: Bool) -> String? {
        guard now.isFinite, live.state == .run, !live.stale,
              let v = live.knownSpeed, v >= Self.config.runSpeed,
              RideSafety.allowsSound(speed: v, turn: nil),
              m.speed <= RideSafety.maximumSpeed,
              live.t >= m.end, live.t <= now + 0.1, now >= m.end,
              LiveMoment.turn(m).isCurrent(now) else {
            interrupt(at: now)
            return nil
        }
        guard let block = append(m), audio, now - lastHint >= 45 else { return nil }
        lastHint = now
        return exercise.message(met: block.meets(exercise))
    }

    fileprivate mutating func append(_ m: TurnMetrics) -> PhoneBlock? {
        // Phone turns do not carry the boot classifier's reliable=true flag.
        guard m.start.isFinite, m.end.isFinite, m.start >= admittedAfter,
              m.reliable != false, m.speed.isFinite, m.speed >= Self.config.runSpeed,
              m.speed <= Self.config.maxPlausibleSpeed,
              (Self.config.minTurn...Self.config.maxTurn).contains(m.duration) else {
            interrupt(at: m.end)
            return nil
        }
        if let prev = last {
            let gap = m.start - prev.end
            if gap < -1e-6 {
                interrupt(at: max(prev.end, m.end))
                return nil
            }
            if gap > AltoScore.maxPause || m.isRight == prev.isRight {
                interrupt(at: prev.end)
            }
        }
        last = m
        row.append(m)
        guard row.count == 8 else { return nil }
        let block = PhoneBlock(row)
        latest = block
        row.removeAll(keepingCapacity: true)
        return block
    }
}

/// Recomputed on demand from the final run. No new history, no mutation of old scores.
/// Blocks do not overlap. Changing drills only changes how the same observations are read.
public struct PhoneRunTiming: Sendable {
    public let blocks: [PhoneBlock]
    public let turns: Int
    public init?(_ summary: RunSummary, turns values: [TurnMetrics]) {
        guard Self.usable(summary), values.count == summary.turnCount else { return nil }
        turns = values.count
        var practice = PhonePractice(), result = [PhoneBlock]()
        for m in values {
            if let block = practice.append(m) { result.append(block) }
        }
        blocks = result
    }

    public static func usable(_ s: RunSummary) -> Bool {
        s.phone != nil && s.phone?.manual != true && s.countsInTotals && s.hasGap != true &&
            s.interrupted != true && s.damaged != true && s.turnCount >= 0
    }

    public func successes(_ exercise: PhoneExercise) -> Int {
        blocks.filter { $0.meets(exercise) }.count
    }

    /// The last complete block, not a result cherry-picked from the day.
    public func debrief(_ exercise: PhoneExercise) -> String? {
        guard let block = blocks.last else { return nil }
        let result = exercise.message(met: block.meets(exercise))
        return result + " " + (exercise == .steady
            ? "On your next run, count one beat per turn when the slope allows."
            : "On your next run, count one, two at a comfortable pace.")
    }
}
