import Foundation
import MosFusion

/// One announcement. `id` is a phrase of audio/phrases_de.json.
public struct Cue: Equatable, Sendable {
    public var id: String
    public var numbers: [Int]
    public var side: Side?
    public var focus: Focus?
    public init(_ id: String, _ numbers: [Int] = [], side: Side? = nil, focus: Focus? = nil) {
        self.id = id; self.numbers = numbers; self.side = side; self.focus = focus
    }
}

/// Everything that survives between sessions.
public struct CoachMemory: Codable, Equatable, Sendable {
    public var targets = CoachTargets()
    public var profile = SkierProfile()
    public var plan = FocusPlan()
    public var runsTotal = 0
    public init() {}
}

/// Trigger matrix of docs/SPEC.md 7.5. Returns what to say, never plays audio itself.
/// While skiing the short "_run" versions are used (at most 3.5 s), the full sentences follow in the lift.
public struct Coach: Sendable {
    public static let cueInterval = 20.0
    public static let praiseInterval = 30.0

    public private(set) var memory: CoachMemory
    public private(set) var runNumber = 0
    private var recent: [TurnMetrics] = []      // last 6 turns
    private var streak = 0
    private var lastCue = -1e9
    private var lastPraise = -1e9
    private var pendingAFrame: Double?          // waits for a straight section
    private var straightSince: Double?
    private var batteryWarned: Set<Side> = []

    public init(memory: CoachMemory = CoachMemory()) { self.memory = memory }

    public var focus: Focus { memory.plan.focus }

    // MARK: while skiing

    /// Run started: announce the focus.
    public mutating func runStarted(t: Double) -> Cue? {
        recent = []; streak = 0; pendingAFrame = nil
        lastCue = t
        let id: [Focus: String] = [.edges: "focus_edges", .balance: "focus_balance",
                                   .parallel: "focus_parallel", .rhythm: "focus_rhythm"]
        return Cue(id[focus]!)
    }

    /// A turn ended, which is the moment of the edge change.
    public mutating func turn(_ m: TurnMetrics, t: Double) -> Cue? {
        recent.append(m)
        if recent.count > 6 { recent.removeFirst() }
        memory.profile.add(m)
        streak = memory.targets.edgeInZone(m) ? streak + 1 : 0

        let cueFree = t - lastCue >= Self.cueInterval
        guard cueFree else { return nil }

        // corrections follow the focus of the run
        switch focus {
        case .balance where isBackseat:
            return say(Cue("backseat_run"), t)
        case .edges where recent.count >= 3 && median(recent.suffix(3).map(\.rollRate)) < 0.6 * memory.targets.rollRate.value:
            return say(Cue("slow_edge_run"), t)
        case .parallel where aFrameCount >= 3:
            if pendingAFrame == nil { pendingAFrame = t }
            if t - pendingAFrame! > 6 { return say(Cue("aframe_run"), t) }   // no straight section came
            return nil
        default:
            break
        }

        guard t - lastPraise >= Self.praiseInterval else { return nil }
        if streak >= 5 {
            let n = streak
            streak = 0
            lastPraise = t
            return say(Cue("streak_run", [n]), t)
        }
        if isGood(m) {
            lastPraise = t
            return say(Cue("good_turn_run", [Int(m.maxEdge.rounded())]), t)
        }
        return nil
    }

    /// Call regularly with the mean roll angle: detects straight sections.
    public mutating func roll(_ phi: Double, t: Double) -> Cue? {
        guard abs(phi) < 5 else { straightSince = nil; return nil }
        if straightSince == nil { straightSince = t }
        guard pendingAFrame != nil, t - straightSince! >= 0.5, t - lastCue >= Self.cueInterval else { return nil }
        return say(Cue("aframe_run"), t)
    }

    public mutating func jump(_ j: Jump, t: Double) -> Cue? {
        guard t - lastCue >= Self.cueInterval else { return nil }
        return say(Cue("jump", [Int((j.airTime * 10).rounded())]), t)
    }

    /// Warnings are always allowed.
    public mutating func slipped(_ side: Side, t: Double) -> Cue {
        lastCue = t
        return Cue("shifted_run", side: side)
    }

    // MARK: in the lift

    /// Run finished: summary plus at most two explanations, then the targets adapt.
    public mutating func runFinished(_ run: FinishedRun, battery: [Side: Int] = [:]) -> [Cue] {
        let turns = run.turns, s = run.summary
        runNumber += 1
        memory.runsTotal += 1
        if memory.runsTotal == 1, let msi = s.msi { memory.targets = CoachTargets(msi: msi) }
        let inZone = turns.filter { memory.targets.edgeInZone($0) }.count
        let findings = self.findings(run)

        memory.plan.record(hitRate: focusHitRate(run), sub: s.sub)
        memory.targets.record(turns)

        // without 8 turns in a row there is no index, so the short version leaves it out
        let numbers = [runNumber, s.turnCount, inZone, Int(s.maxEdge.rounded())]
        var cues = [s.msi.map { Cue("run_summary", numbers + [$0], focus: focus) }
            ?? Cue("run_summary_short", numbers, focus: focus)]
        cues += findings.prefix(2)
        for side in Side.allCases where (battery[side] ?? 100) < 15 && !batteryWarned.contains(side) {
            batteryWarned.insert(side)
            cues.append(Cue("battery", side: side))
        }
        return cues
    }

    /// Full-sentence analysis, most important first.
    public func findings(_ run: FinishedRun) -> [Cue] {
        let turns = run.turns, s = run.summary
        guard !turns.isEmpty else { return [] }
        var out: [(Focus, Cue)] = []
        if s.parallelism < 70 && s.medianEdge < 20 { out.append((.parallel, Cue("wedge"))) }
        let noForward = zip(turns.indices, turns).contains { i, _ in
            i >= 5 && turns[(i - 5)...i].filter { !$0.forwardMove }.count >= 4
        }
        if s.backseatShare > 0.4 || (noForward && s.forwardShare < 0.34) { out.append((.balance, Cue("backseat"))) }
        let frames = turns.filter { $0.aFrame }
        if frames.count >= 3 && Double(frames.count) >= 0.4 * Double(turns.count) {
            out.append((.parallel, Cue("aframe", [Int(median(frames.map(\.edgeDifference)).rounded())])))
        }
        if s.earlyEdging < 50 && s.medianEdge > 30 { out.append((.edges, Cue("late_edge"))) }
        let l = s.medianEdgeLeftTurns, r = s.medianEdgeRightTurns
        if l > 0 && r > 0 && abs(l - r) > 6 {
            out.append((.edges, Cue("asym", [Int(abs(l - r).rounded())], side: l < r ? .left : .right)))
        }
        if s.rollRate < 0.6 * memory.targets.rollRate.value { out.append((.edges, Cue("slow_edge"))) }
        // the current focus goes first, otherwise the order above holds
        return out.filter { $0.0 == focus }.map(\.1) + out.filter { $0.0 != focus }.map(\.1)
    }

    // MARK: rules

    private var isBackseat: Bool {
        guard recent.count >= 5 else { return false }
        let back = recent.filter { $0.lean < -memory.targets.backseat.value }.count
        let noForward = recent.count == 6 && recent.filter { !$0.forwardMove }.count >= 4
        return Double(back) > 0.4 * Double(recent.count) || noForward
    }

    private var aFrameCount: Int { recent.suffix(5).filter { $0.aFrame }.count }

    private func isGood(_ m: TurnMetrics) -> Bool {
        memory.targets.edgeInZone(m) && m.edgeSimilarity >= 85 && m.earlyEdging >= 70 && !m.aFrame && !m.backseat
    }

    private func focusHitRate(_ run: FinishedRun) -> Double {
        let n = Double(max(run.turns.count, 1)), t = memory.targets
        switch focus {
        case .edges: return Double(run.turns.filter { t.edgeInZone($0) }.count) / n
        case .balance: return Double(run.turns.filter { $0.lean >= -t.backseat.value }.count) / n
        case .parallel: return Double(run.turns.filter { $0.edgeSimilarity >= t.similarity.value && !$0.aFrame }.count) / n
        case .rhythm: return run.summary.sub.rhythm / 100
        }
    }

    private mutating func say(_ c: Cue, _ t: Double) -> Cue {
        lastCue = t
        pendingAFrame = nil
        return c
    }
}

/// Rule-based answers for the coach chat. No online model involved.
public enum CoachChat {
    public static let suggestions = ["Wie war ich heute?", "Was ist mein Fokus?", "Wie gut sind meine Kanten?",
                                     "Fahre ich in Rücklage?", "Wie schnell war ich?"]

    public static func answer(_ question: String, runs: [RunSummary], memory: CoachMemory) -> String {
        let q = question.lowercased()
        func has(_ w: String...) -> Bool { w.contains { q.contains($0) } }
        guard let last = runs.last else { return "Heute gibt es noch keinen Lauf. Fahr los, danach analysiere ich ihn." }
        let t = memory.targets
        let focus = memory.plan.focus
        if has("fokus", "üben", "ueben", "tipp", "verbesser") {
            return "Dein Fokus: \(focus.title). \(advice(focus))"
        }
        if has("kante", "kantenwinkel", "aufkant") {
            return "Kantenwinkel im letzten Lauf: Median \(i(last.medianEdge)) Grad, maximal \(i(last.maxEdge)) Grad. "
                + "Dein Ziel sind \(i(t.edge.value)) Grad. Frühes Aufkanten: \(i(last.earlyEdging)) von 100."
        }
        if has("rücklage", "ruecklage", "balance", "vorlage") {
            return "Rücklage in \(i(last.backseatShare * 100)) % der Schwünge, Vorwärtsbewegung beim Belastungswechsel in "
                + "\(i(last.forwardShare * 100)) %. \(advice(.balance))"
        }
        if has("parallel", "pflug", "innenski") {
            return "Parallelität \(i(last.parallelism)) %, Gleichheit der Kantenwinkel \(i(last.edgeSimilarity)) von 100. \(advice(.parallel))"
        }
        if has("schnell", "geschwindigkeit", "tempo", "km") {
            return "Höchstgeschwindigkeit heute: \(i((runs.map(\.topSpeed).max() ?? 0) * 3.6)) km/h."
        }
        let scores = runs.compactMap(\.msi)
        let turns = runs.map(\.turnCount).reduce(0, +)
        let height = runs.map(\.descent).reduce(0, +)
        var text = "Heute: \(runs.count) Läufe, \(turns) Schwünge, \(i(height)) Höhenmeter."
        if let best = scores.max(), let now = scores.last {
            text += " Bester Index \(best), zuletzt \(now)."
        } else {
            text += " Für den Index brauche ich mindestens 8 Schwünge am Stück."
        }
        return text + " Als Nächstes: \(focus.title). \(advice(focus))"
    }

    static func advice(_ f: Focus) -> String {
        switch f {
        case .edges: return "Kippe schon in der Einleitung: erst Kante, dann Druck."
        case .balance: return "Schienbein an die Zunge, Hände nach vorn, Körperschwerpunkt über die Skimitte."
        case .parallel: return "Kipp das Innenknie aktiv mit in die Kurve, beide Ski auf gleiche Kante."
        case .rhythm: return "Zähle gleichmäßig mit und halte jeden Schwung gleich lang."
        }
    }

    private static func i(_ v: Double) -> Int { Int(v.rounded()) }
}
