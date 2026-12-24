import Foundation
import MosFusion

/// A finished run that may unlock a milestone.
public struct ScoreEvidence: Equatable, Sendable {
    /// ID of the run. It counts once, however often it is saved, recovered or analysed.
    public let run: UUID
    public let discipline: Discipline
    public let iq: Int
    public let version: String
    init(run: UUID, discipline: Discipline, iq: Int, version: String) {
        self.run = run; self.discipline = discipline; self.iq = iq; self.version = version
    }
    /// nil: the run cannot unlock anything. It needs the best eight turns in a row of a complete run with boot sensors
    /// (`AltoScore`), all in one known style. `chosen`: what the rider was training.
    public init?(_ run: RunSummary, id: UUID, chosen: Discipline? = nil) {
        guard run.countsInTotals, run.interrupted != true, let iq = run.altoIQ, let score = run.score,
              score.version == AltoScore.currentVersion, let discipline = Discipline(score, chosen: chosen) else { return nil }
        self.init(run: id, discipline: discipline, iq: iq, version: score.version)
    }
}

/// Personal Alto:IQ marks of each style. They are not a rank and not a level of ability.
public struct Milestone: Codable, Equatable, Sendable, Identifiable {
    public let discipline: Discipline
    public let goal: Int
    /// Where it comes from: the score, its version and the run.
    public let iq: Int
    public let version: String
    public let run: UUID
    public var id: String { "\(discipline.rawValue).\(goal)" }
    public var title: String { "\(ScoreName.title) \(goal), \(discipline.rawValue)" }
    public var spoken: String { "\(ScoreName.title) \(goal) in \(discipline.rawValue.lowercased()). That is a personal milestone." }
}

/// Every mark is unlocked once for each style and then kept, also after a new score version or a deleted run.
public struct MilestoneLedger: Codable, Equatable, Sendable {
    public static let goals = [80, 100, 120, 140, 150]
    public private(set) var unlocked: [Milestone] = []
    private var runs: Set<UUID> = []
    /// Waits for a stop or the lift. Not saved: after the session it is no news any more.
    public private(set) var pending: Milestone?
    private enum CodingKeys: String, CodingKey { case unlocked, runs }
    public init() {}

    /// Returns what is new. All reached marks are kept, but only the highest one is announced.
    /// `silent`: focus mode. The marks are kept, and none of them is announced later.
    @discardableResult public mutating func record(_ evidence: ScoreEvidence, silent: Bool = false) -> [Milestone] {
        guard runs.insert(evidence.run).inserted else { return [] }
        let fresh = Self.goals.filter { goal in
            goal <= evidence.iq && !unlocked.contains { $0.discipline == evidence.discipline && $0.goal == goal }
        }.map { Milestone(discipline: evidence.discipline, goal: $0, iq: evidence.iq, version: evidence.version, run: evidence.run) }
        unlocked += fresh
        if !silent, let top = fresh.last, top.goal >= pending?.goal ?? 0 { pending = top }
        return fresh
    }
    /// The announcement, once, and only while the rider is known to stand or to sit in the lift.
    public mutating func announce(in phase: VoicePhase) -> Milestone? {
        guard phase.resting else { return nil }
        defer { pending = nil }
        return pending
    }
    /// The session is over.
    public mutating func expire() { pending = nil }
}
