import Foundation
import MosFusion

public enum Drill: String, Codable, CaseIterable, Sendable {
    case early = "Früh aufkanten", center = "Mittig bleiben", symmetry = "Beide Seiten angleichen"
    case parallel = "Parallel führen", rhythm = "Gleichmäßiger Takt"
    /// The raw values are keys of the stored rider profile and stay German.
    public var title: String {
        switch self {
        case .early: return "Early Edging"
        case .center: return "Stay Centered"
        case .symmetry: return "Match Both Sides"
        case .parallel: return "Parallel Skis"
        case .rhythm: return "Steady Rhythm"
        }
    }
    public var prompt: String {
        switch self {
        case .early: return "Build your edge before the fall line."
        case .center: return "Stay centered over your feet all the way through the turn."
        case .symmetry: return "Aim for similar edge angles left and right."
        case .parallel: return "Keep both skis parallel through the turn."
        case .rhythm: return "Keep your turns the same length."
        }
    }
}

public struct DrillProgress: Sendable {
    public var drill: Drill
    public var attempts = 0, hits = 0
    public var challenge = false
    public var complete: Bool { attempts >= 8 }
    public var target: Int { challenge ? 7 : 6 }
    public var result: String { hits >= target ? "Nailed it" : "One more try" }
}

private struct Evidence: Codable, Sendable {
    var count = 0, failures = 0
    mutating func add(_ pass: Bool) { count += 1; if !pass { failures += 1 } }
    var risk: Double { Double(failures+2)/Double(count+5) }
}

/// Beta-Bernoulli learner. Context estimates shrink toward the whole-profile failure rate when only a few observations
/// are available. It holds nothing but runs that are saved, each of them once.
public struct RiderProfile: Codable, Sendable {
    private var data: [String: Evidence] = [:]
    /// Runs something was learned from.
    public private(set) var runs = 0
    /// Every saved run that was looked at, also those that proved nothing. In the same file as the numbers, so both are
    /// saved together or not at all.
    public private(set) var learned: LearnedRuns
    /// `since`: runs that began earlier teach nothing, for example after a reset.
    public init(since: Date = .distantPast) { learned = LearnedRuns(since: since) }

    /// The profile for the first start with this version. The old one also counted unknown values as success, so it is
    /// not taken over but learned again from the saved runs. `oldRuns`: runs in the old profile, nil without one.
    /// `saved`: the runs with boot sensors. No run from before a reset comes back, so at most `oldRuns` are used.
    public static func successor(oldRuns: Int?, saved: [RunMark], now: Date) -> Self {
        guard let oldRuns else { return Self() }
        let starts = saved.map(\.start).sorted(by: >).prefix(max(0, oldRuns))
        return Self(since: starts.last ?? now)
    }
    /// How many runs a profile of an older version holds. nil: not readable.
    public static func oldRuns(_ data: Data) -> Int? {
        struct Old: Decodable { var runs: Int }
        return (try? PropertyListDecoder().decode(Old.self, from: data))?.runs
    }

    /// Call it only after the run is saved. Later calls with the same run change nothing.
    /// `turns`: all turns of the run in order of time, with the rejected ones. false: nothing was learned.
    @discardableResult public mutating func learn(_ turns: [TurnMetrics], of summary: RunSummary, mark: RunMark, afternoon: Bool) -> Bool {
        // a run that was still open during a reset is noted, but teaches nothing
        guard learned.admit(mark), mark.start >= learned.since else { return false }
        guard summary.measured, summary.hasGap != true, summary.interrupted != true, summary.countsInTotals,
              turns.filter({ $0.reliable == true }).count >= Self.turnsNeeded else { return false }
        var evidence = DrillEvidence(), any = false
        for m in turns {
            // a turn outside its run has a wrong clock
            guard m.start >= summary.start - 1, m.end <= summary.end + 1 else { evidence.interrupt(); continue }
            var contexts = ["all", afternoon ? "pm" : "am"]
            if let grade = m.prediction?.grade, grade.isFinite { contexts.append(grade >= 18 ? "steep" : "flat") }
            for (drill, pass) in evidence.checks(m) {
                any = true
                for context in contexts { data[context + drill.rawValue, default: Evidence()].add(pass) }
            }
        }
        if any { runs += 1 }
        return any
    }
    static let turnsNeeded = 6

    public func risk(_ drill: Drill, steep: Bool, afternoon: Bool) -> Double {
        var risk = (data["all"+drill.rawValue] ?? Evidence()).risk
        for key in [steep ? "steep" : "flat", afternoon ? "pm" : "am"] {
            guard let e = data[key+drill.rawValue] else { continue }
            let weight = Double(e.count)/Double(e.count+12)
            risk += 0.55 * weight * (e.risk-risk)
        }
        return risk
    }
    /// Turns that proved something about the drill.
    func count(_ drill: Drill) -> Int { data["all"+drill.rawValue]?.count ?? 0 }
    public func encoded() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(self)
    }
    public static func decode(_ data: Data) throws -> Self {
        try PropertyListDecoder().decode(Self.self, from: data)
    }
}

/// Lets every turn through once and in order of time. A turn that comes a second time or late counts for nothing.
/// It belongs to one clock, so every recording needs a new one.
public struct TurnOrder: Sendable {
    public private(set) var lastEnd: Double?
    public init() {}
    public mutating func admit(_ turn: TurnMetrics) -> Bool {
        guard turn.start.isFinite, turn.duration.isFinite, turn.duration > 0 else { return false }
        if let lastEnd, turn.end <= lastEnd + TurnStreak.overlap || turn.start < lastEnd - TurnStreak.overlap { return false }
        lastEnd = turn.end
        return true
    }
}

/// What one turn proves about the drills. A value that was not measured proves nothing, neither a hit nor a miss.
struct DrillEvidence: Sendable {
    private var last: TurnMetrics?
    private var order = TurnOrder()

    /// The next turn is not compared with the last one.
    mutating func interrupt() { last = nil }

    mutating func checks(_ m: TurnMetrics) -> [Drill: Bool] {
        guard m.reliable == true, let quality = m.quality, m.start.isFinite, m.duration.isFinite, m.duration > 0, m.maxEdge.isFinite else {
            interrupt()
            return [:]
        }
        let lastEnd = order.lastEnd
        guard order.admit(m) else { return [:] }
        if let lastEnd, m.start - lastEnd > SkillSegment.longestGap { interrupt() }
        var checks: [Drill: Bool] = [:]
        if m.backseat { checks[.center] = false } else if quality.balance.isFinite { checks[.center] = quality.balance >= 70 }
        if let ms = m.engagementMS { checks[.early] = ms <= 0 }
        if m.aFrame || m.wedge == true { checks[.parallel] = false }
        else if m.wedge == false, m.parallelism.isFinite { checks[.parallel] = m.parallelism >= 80 }
        if let last {
            checks[.rhythm] = abs(m.duration-last.duration) < 0.2*last.duration
            // only the turn right before can be the other side
            if last.isRight != m.isRight { checks[.symmetry] = abs(m.maxEdge-last.maxEdge) <= max(4,0.12*max(last.maxEdge,m.maxEdge)) }
        }
        last = m
        return checks
    }
}

/// Chooses the drill and counts its hits during the descent. The profile only learns from saved runs, see `learn`.
public struct AdaptiveCoachAgent: Sendable {
    public private(set) var profile: RiderProfile
    public private(set) var progress: DrillProgress?
    private var evidence = DrillEvidence()
    public init(profile: RiderProfile = RiderProfile()) { self.profile = profile }

    public mutating func start(steep: Bool, afternoon: Bool, challenge: Bool, focus: CoachingFocus) -> DrillProgress {
        let suggested = Drill.allCases.max {
            profile.risk($0,steep: steep,afternoon: afternoon) < profile.risk($1,steep: steep,afternoon: afternoon)
        } ?? .early
        let requested: [CoachingFocus:Drill] = [.angle:.early,.symmetry:.symmetry,.parallel:.parallel,
                                                .transition:.early,.rhythm:.rhythm]
        let drill = challenge ? Drill.parallel : (requested[focus] ?? suggested)
        let current = DrillProgress(drill: drill,challenge: challenge)
        progress = current
        return current
    }

    /// A turn that ended just now. Without evidence for the drill it is no attempt.
    public mutating func observe(_ m: TurnMetrics) -> DrillProgress? {
        let checks = evidence.checks(m)
        guard var p = progress, !p.complete, let ok = checks[p.drill], !p.challenge || m.drift != nil else { return progress }
        p.attempts += 1
        if ok && (!p.challenge || (m.drift == false && m.edgeSimilarity >= 85)) { p.hits += 1 }
        progress = p
        return p
    }
    /// A rejected, late or missing turn, a pause, or anything else after which the next turn has no neighbour.
    public mutating func interrupt() { evidence.interrupt() }

    /// The descent is over.
    public mutating func end() {
        evidence = DrillEvidence()
        progress = nil
    }
    /// See `RiderProfile.learn`.
    @discardableResult public mutating func learn(_ turns: [TurnMetrics], of summary: RunSummary, mark: RunMark, afternoon: Bool) -> Bool {
        profile.learn(turns,of: summary,mark: mark,afternoon: afternoon)
    }
    /// Forgets everything, so that the caller can learn again from the runs that are still saved. Runs from before a reset stay out.
    public mutating func forget() { profile = RiderProfile(since: profile.learned.since) }
    /// Goes on with a profile that was learned elsewhere. The drill of the descent stays.
    public mutating func adopt(_ profile: RiderProfile) { self.profile = profile }
    /// `now`: nothing recorded before is learned again, also not the rest of a run that is still open.
    public mutating func reset(now: Date) { self = Self(profile: RiderProfile(since: now)) }
}

public enum CoachCommand: Equatable, Sendable {
    case lastRun, focus(CoachingFocus), mode(SkiMode), unknown
    public init(_ phrase: String) {
        let s = phrase.lowercased(), words = CommandWords(phrase)
        // a question, "don't" or "off" must not switch a mode or a focus on
        if words.isQuestion || words.isNegated || words.ends([]) {
            self = s.contains("letzt") || s.contains("wie war") || s.contains("last run") || s.contains("how was") || s.contains("how did") ? .lastRun : .unknown
        }
        else if s.contains("flow") || s.contains("free ski") { self = .mode(.flow) }
        else if s.contains("challenge") { self = .mode(.challenge) }
        else if s.contains("pro coach") || s.contains("profi") || s.contains("skills training") || s.contains("training mode") { self = .mode(.pro) }
        else if s.contains("symmetr") { self = .focus(.symmetry) }
        else if s.contains("rhythm") { self = .focus(.rhythm) }
        else if s.contains("kantenwinkel") || s.contains("edge angle") || s.contains("edging") { self = .focus(.angle) }
        else if s.contains("parallel") { self = .focus(.parallel) }
        else if s.contains("wechsel") || s.contains("transition") || s.contains("edge change") { self = .focus(.transition) }
        else if s.contains("letzt") || s.contains("wie war") || s.contains("last run") || s.contains("how was") || s.contains("how did") { self = .lastRun }
        else { self = .unknown }
    }
    public static func report(_ s: RunSummary) -> String {
        let speed = s.measuredTopSpeed.map { "top speed \(Int(($0*3.6).rounded())) kilometers per hour" } ?? "top speed unknown"
        guard let iq = s.altoIQ, let q = s.scoredQuality else { return "Last run: \(s.turnCount == 0 ? "no turns recognized" : s.turnCount == 1 ? "1 turn" : "\(s.turnCount) turns"), \(speed). No \(ScoreName.title) available." }
        let values = [q.balance,q.edging,q.rotary,q.rhythm]
        let i = values.indices.min { values[$0] < values[$1] } ?? 0
        let tip = [Drill.center,.early,.parallel,.rhythm][i]
        return "\(ScoreName.title) \(iq), peak edge angle \(Int(s.maxEdge.rounded())) degrees, \(speed). \(tip.prompt)"
    }
}

public struct PersonalRecords: Equatable, Sendable {
    public var iq: Int?
    public var speed = 0.0, edge = 0.0, descent = 0.0
    /// `runs` in order of time, the oldest first. `iq` is of the style skied last.
    public init(_ runs: [RunSummary]) {
        iq = runs.filter { $0.phone?.manual != true && $0.countsInTotals }.comparableScores.max()
        for r in runs where r.phone?.manual != true && r.countsInTotals {
            if r.measured && r.hasGap != true { edge = max(edge,r.maxEdge) }
            speed = max(speed,r.topSpeed)
            descent = max(descent,r.descent)
        }
    }
}
