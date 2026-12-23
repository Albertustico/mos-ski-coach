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

/// Beta-Bernoulli online learner. Context estimates shrink toward the
/// whole-profile failure rate when only a few observations are available.
public struct RiderProfile: Codable, Sendable {
    private var data: [String: Evidence] = [:]
    public private(set) var runs = 0
    public init() {}
    fileprivate mutating func learn(_ drill: Drill, pass: Bool, contexts: [String]) {
        for context in contexts { data[context + drill.rawValue, default: Evidence()].add(pass) }
    }
    fileprivate mutating func finish() { runs += 1 }
    public func risk(_ drill: Drill, steep: Bool, afternoon: Bool) -> Double {
        var risk = (data["all"+drill.rawValue] ?? Evidence()).risk
        for key in [steep ? "steep" : "flat", afternoon ? "pm" : "am"] {
            guard let e = data[key+drill.rawValue] else { continue }
            let weight = Double(e.count)/Double(e.count+12)
            risk += 0.55 * weight * (e.risk-risk)
        }
        return risk
    }
    public func encoded() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(self)
    }
    public static func decode(_ data: Data) throws -> Self {
        try PropertyListDecoder().decode(Self.self, from: data)
    }
}

public struct AdaptiveCoachAgent: Sendable {
    public private(set) var profile: RiderProfile
    public private(set) var progress: DrillProgress?
    private var last: TurnMetrics?
    private var previousSide: [Bool:Double] = [:]
    private var observed = 0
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

    public mutating func observe(_ m: TurnMetrics, afternoon: Bool) -> DrillProgress? {
        guard m.reliable != false else {        // nothing is learned from it, and no comparison reaches across it
            last = nil
            previousSide.removeAll()
            return progress
        }
        var contexts = ["all",afternoon ? "pm" : "am"]
        if let grade = m.prediction?.grade { contexts.append(grade >= 18 ? "steep" : "flat") }
        var checks: [Drill:Bool] = [
            .center: !m.backseat && (m.quality?.balance ?? 100) >= 70,
            .early: m.engagementMS.map { $0 <= 0 } ?? (m.earlyEdging >= 65),
            .parallel: !m.aFrame && m.wedge != true && m.parallelism >= 80
        ]
        if let other = previousSide[!m.isRight] {
            checks[.symmetry] = abs(m.maxEdge-other) <= max(4,0.12*max(other,m.maxEdge))
        }
        if let last { checks[.rhythm] = abs(m.duration-last.duration) < 0.2*last.duration }
        previousSide[m.isRight] = m.maxEdge
        last = m
        observed += 1
        for (d,pass) in checks { profile.learn(d,pass: pass,contexts: contexts) }
        guard var p = progress, !p.complete, let ok = checks[p.drill] else { return progress }
        p.attempts += 1
        if ok && (!p.challenge || (m.drift != true && m.edgeSimilarity >= 85)) { p.hits += 1 }
        progress = p
        return p
    }

    public mutating func end() {
        if observed > 0 { profile.finish() }
        last = nil
        observed = 0
        previousSide.removeAll()
        progress = nil
    }
}

public enum CoachCommand: Equatable, Sendable {
    case lastRun, focus(CoachingFocus), mode(SkiMode), unknown
    public init(_ phrase: String) {
        let s = phrase.lowercased()
        if s.contains("flow") || s.contains("free ski") { self = .mode(.flow) }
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
    public init(_ runs: [RunSummary]) {
        iq = runs.filter { $0.phone?.manual != true && $0.countsInTotals }.comparableScores.max()
        for r in runs where r.phone?.manual != true && r.countsInTotals {
            if r.measured && r.hasGap != true { edge = max(edge,r.maxEdge) }
            speed = max(speed,r.topSpeed)
            descent = max(descent,r.descent)
        }
    }
}
