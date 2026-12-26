import Foundation

/// Mo's Ski-Index (MSI), 0...160.
public enum SkiIndex {
    public struct SubScores: Codable, Equatable, Sendable {
        public var edge = 0.0, early = 0.0, similarity = 0.0, parallel = 0.0
        public var balance = 0.0, dynamics = 0.0, rhythm = 0.0
        public init() {}
        public init(edge: Double, early: Double, similarity: Double, parallel: Double,
                    balance: Double, dynamics: Double, rhythm: Double) {
            self.edge = edge; self.early = early; self.similarity = similarity; self.parallel = parallel
            self.balance = balance; self.dynamics = dynamics; self.rhythm = rhythm
        }
    }

    public static let weights = SubScores(edge: 0.15, early: 0.12, similarity: 0.10, parallel: 0.18,
                                          balance: 0.20, dynamics: 0.15, rhythm: 0.10)

    public static func index(score s: Double) -> Int { Int((160 * pow(clamp(s / 100), 0.92)).rounded()) }

    public static func subScores(_ turns: [TurnMetrics]) -> SubScores {
        guard !turns.isEmpty else { return SubScores() }
        let n = Double(turns.count)
        let backseat = Double(turns.filter { $0.backseat }.count) / n
        let durations = turns.map(\.duration)
        let cv = standardDeviation(durations) / max(mean(durations), 1e-9)
        return SubScores(
            edge: 100 * clamp((median(turns.map(\.maxEdge)) - 15) / 45),
            early: median(turns.map(\.earlyEdging)),
            similarity: median(turns.map(\.edgeSimilarity)),
            parallel: median(turns.map(\.parallelism)),
            // without `forwardMove`: it shows how the boots slow down, not where the body is
            balance: 100 * clamp(1 - backseat / 0.5),
            dynamics: 100 * clamp((median(turns.map(\.gPeak)) - 1.0) / 1.2),
            rhythm: 100 * clamp(1 - cv / 0.5))
    }

    /// Weighted score 0...100. Rough terrain (moguls, powder) leaves out edge angle and early edging.
    public static func score(_ s: SubScores, rough: Bool = false) -> Double {
        let w = weights
        var sum = w.similarity * s.similarity + w.parallel * s.parallel
        sum += w.balance * s.balance + w.dynamics * s.dynamics + w.rhythm * s.rhythm
        var total = w.similarity + w.parallel + w.balance + w.dynamics + w.rhythm
        if !rough {
            sum += w.edge * s.edge + w.early * s.early
            total += w.edge + w.early
        }
        return sum / total
    }

    /// Longest chain of consecutive turns that were not rejected, nil if shorter than the minimum.
    public static func scoredSegment(_ turns: [TurnMetrics], config: FusionConfig = FusionConfig()) -> [TurnMetrics]? {
        var best: [TurnMetrics] = [], current: [TurnMetrics] = []
        for t in turns {
            // a rejected turn ends the chain, the turns around it do not follow each other
            guard t.reliable != false else { current = []; continue }
            if let l = current.last, t.start - l.end > config.maxTurnGap { current = [] }
            current.append(t)
            if current.count > best.count { best = current }
        }
        return best.count >= config.minScoredTurns ? best : nil
    }
}

public struct RunSummary: Codable, Equatable, Sendable {
    /// Alto:IQ of the run. nil in new runs without 8 consecutive reliable turns, and in all runs of older versions.
    public var score: AltoScore?
    /// How the score of this run was made, also if there is none. nil: older version, its stored values stay as they are.
    public var scoreVersion: String?
    /// The one Alto:IQ of a run for every view, record, comparison and export. Compare only runs with the same `scoreVersion`.
    public var altoIQ: Int? {
        guard measured, hasGap != true else { return nil }
        // a damaged old summary can hold numbers that no turn ever gave and that do not even fit into an Int
        return scoreVersion == nil ? moIQ ?? quality.flatMap { $0.isPossible ? $0.iq : nil } : score?.value
    }
    /// The four parts that belong to `altoIQ`. `quality` is the mean of the whole run and no score.
    public var scoredQuality: TurnQuality? {
        guard measured, hasGap != true else { return nil }
        return scoreVersion == nil ? quality : score?.quality
    }
    public var baselineIQ: Int?
    public var moIQ: Int?
    public var hasGap: Bool?
    public var interrupted: Bool?
    /// The rider's answer to whether this was a ski run. nil: not answered. Runs saved before this existed have none.
    public var confirmed: Bool?
    /// Whether height, distance, speed and the run itself count in totals, records, trophies and Health. A descent
    /// without recognised turns may as well have been a gondola or a bus, so it counts only when the rider says so.
    public var countsInTotals: Bool { dayUnknown != true && confirmed ?? (damaged != true && (turnCount > 0 || phone != nil)) }
    /// The journal could not tell when this was recorded, so it belongs to no day and no season and never counts. nil in all other runs.
    public var dayUnknown: Bool?
    /// The stored summary cannot be read, and this is what is left of it. Something else than `hasGap`, a fault of the measurement. An
    /// earlier answer of the rider may be lost, so nothing counts until there is one. Never stored.
    public var damaged: Bool?
    /// The rider should be asked. Not true any more after a no.
    public var needsConfirmation: Bool { confirmed == nil && dayUnknown != true && !countsInTotals }
    public var start = 0.0, end = 0.0
    /// s between `start` and `end` in which the recording was paused by hand. Both stay the real times, the replay needs them. nil: none,
    /// or saved before this was known.
    public var paused: Double?
    /// The time to show as duration and to calculate with.
    public var activeSeconds: Double { max(0, end - start - (paused ?? 0)) }
    public var turnCount = 0
    public var medianEdge = 0.0, maxEdge = 0.0
    public var medianEdgeLeftTurns = 0.0, medianEdgeRightTurns = 0.0
    public var earlyEdging = 0.0, edgeSimilarity = 0.0, parallelism = 0.0, rollRate = 0.0
    public var gPeak = 1.0
    public var backseatShare = 0.0, forwardShare = 0.0
    public var rough = false
    public var quality: TurnQuality?
    public var sub = SkiIndex.SubScores()
    public var msi: Int?                // nil with fewer than 8 consecutive turns
    public var topSpeed = 0.0, distance = 0.0, descent = 0.0
    /// Set if the run was recorded with the phone in the pocket: edges, technique and index are then not measured.
    public var phone: PhoneSummary?
    /// The boot sensors that measured in the run. nil: not known, as in all runs saved before this was recorded, or a run of the phone.
    public var sensors: [SensorUsed]?
    /// False if no turn was measured reliably or the phone recorded the run. The edge and technique values are then 0
    /// because they are unknown, so they must not be shown, spoken, compared or learned from. `hasGap` alone does not
    /// say this: a run with a gap can still have measured turns.
    public var measured: Bool { phone == nil && maxEdge > 0 }
    public init() {}

    public init(turns: [TurnMetrics], config: FusionConfig = FusionConfig()) {
        scoreVersion = AltoScore.currentVersion
        guard !turns.isEmpty else { return }
        turnCount = turns.count
        score = AltoScore.best(turns)
        let scored = SkiIndex.scoredSegment(turns, config: config)
        quality = TurnQuality.average(turns.compactMap(\.quality))
        // Rejected turns are counted, but their numbers are not shown as measurements.
        let turns = turns.filter { $0.reliable != false }
        guard !turns.isEmpty else { hasGap = true; return }
        medianEdge = median(turns.map(\.maxEdge))
        maxEdge = turns.map(\.maxEdge).max() ?? 0
        medianEdgeLeftTurns = median(turns.filter { !$0.isRight }.map(\.maxEdge))
        medianEdgeRightTurns = median(turns.filter { $0.isRight }.map(\.maxEdge))
        earlyEdging = median(turns.map(\.earlyEdging))
        edgeSimilarity = median(turns.map(\.edgeSimilarity))
        parallelism = median(turns.map(\.parallelism))
        rollRate = median(turns.map(\.rollRate))
        gPeak = median(turns.map(\.gPeak))
        let n = Double(turns.count)
        backseatShare = Double(turns.filter { $0.backseat }.count) / n
        forwardShare = Double(turns.filter { $0.forwardMove }.count) / n
        let speeds = turns.compactMap(\.knownSpeed)
        rough = standardDeviation(turns.map(\.gPeak)) > config.roughGStd && !speeds.isEmpty && mean(speeds) < config.roughSpeed
        sub = SkiIndex.subScores(scored ?? turns)
        msi = scored == nil ? nil : SkiIndex.index(score: SkiIndex.score(sub, rough: rough))
    }
}
