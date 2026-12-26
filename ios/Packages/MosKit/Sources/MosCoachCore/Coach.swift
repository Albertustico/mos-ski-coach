import Foundation
import MosFusion

/// One announcement. `id` is a phrase of audio/phrases_de.json.
public struct Cue: Equatable, Sendable {
    public var spoken: String?
    public static func speech(_ text: String) -> Cue { var cue = Cue("local"); cue.spoken = text; return cue }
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
public enum CoachingFocus: String, CaseIterable, Codable, Sendable {
    case automatic = "Auto-Fokus"
    case angle = "Kantenwinkel"
    case symmetry = "Symmetrie"
    case parallel = "Parallelität"
    case transition = "Kantenwechsel"
    case rhythm = "Rhythmus"
    /// The raw values are stored in the settings and stay German. Show this.
    public var title: String {
        switch self {
        case .automatic: return "Auto Focus"
        case .angle: return "Edge Angle"
        case .symmetry: return "Symmetry"
        case .parallel: return "Parallel Skis"
        case .transition: return "Edge Change"
        case .rhythm: return "Rhythm"
        }
    }
}

public struct Coach: Sendable {
    public var selection = CoachingFocus.automatic {
        didSet { pendingAFrame = nil; straightSince = nil }
    }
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
    /// iPhone in the pocket: only rhythm, sides, speed and inclination are known. Targets and focus plan stay untouched.
    public let usesPhone: Bool
    private var lastUneven = -1e9

    public init(memory: CoachMemory = CoachMemory(), phone: Bool = false) { self.memory = memory; usesPhone = phone }

    public var focus: Focus { usesPhone ? .rhythm : memory.plan.focus }

    // MARK: while skiing

    /// Run started: announce the focus.
    public mutating func runStarted(t: Double) -> Cue? {
        recent = []; streak = 0; pendingAFrame = nil
        guard t - lastCue >= Self.cueInterval else { return nil }
        lastCue = t
        let id: [Focus: String] = [.edges: "focus_edges", .balance: "focus_balance",
                                   .parallel: "focus_parallel", .rhythm: "focus_rhythm"]
        if !usesPhone && selection != .automatic { return Cue("select_" + selection.rawValue) }
        return Cue(id[focus]!)
    }

    /// The profile as it was before each turn of the open run.
    private var beforeTurn = [(end: Double, profile: SkierProfile)]()
    /// The turns with `end >= from` were none. Nothing is said about it.
    public mutating func withdraw(from: Double) {
        recent.removeAll { $0.end >= from }
        streak = 0; pendingAFrame = nil
        guard let first = beforeTurn.firstIndex(where: { $0.end >= from }) else { return }
        memory.profile = beforeTurn[first].profile
        beforeTurn.removeSubrange(first...)
    }

    /// What was measured last says nothing about the moment any more, so no hint may still follow from it.
    public mutating func interrupt() { recent = []; streak = 0; pendingAFrame = nil; straightSince = nil }

    /// A turn ended, which is the moment of the edge change. `now`: the time of the call. A turn that comes later than a second after its
    /// end teaches the profile, but nothing is said about it.
    public mutating func turn(_ m: TurnMetrics, t: Double, now: Double? = nil, motion: MotionAnalyzer? = nil) -> Cue? {
        guard m.reliable != false else {        // no feedback on doubtful data, and no evidence from before it
            interrupt()
            return nil
        }
        if let now, !m.justEnded(at: now) {
            interrupt()
            if !usesPhone { beforeTurn.append((m.end, memory.profile)); memory.profile.add(m) }
            return nil
        }
        // a missing turn is dropped without a word, the turns around it do not follow each other
        if let last = recent.last, m.start - last.end > AltoScore.maxPause { recent = []; streak = 0 }
        recent.append(m)
        if recent.count > 6 { recent.removeFirst() }
        if usesPhone { return phoneTurn(m, t: t) }
        beforeTurn.append((m.end, memory.profile))
        memory.profile.add(m)
        streak = memory.targets.edgeInZone(m) ? streak + 1 : 0

        // whoever may be in a wedge by now is not told to leave it
        let maybeWedge = m.wedge == true || m.apartAtChange == true
        if maybeWedge { pendingAFrame = nil }
        let cueFree = t - lastCue >= Self.cueInterval
        guard cueFree else { return nil }

        if let motion {
            if motion.snow == .hard {
                streak = 0
                let aligned = (m.edgeReversal ?? .infinity) <= 6 && m.edgeSimilarity >= 85 && !m.aFrame && !m.backseat
                return say(Cue(aligned ? "ice_clean" : "ice_hold"), t)
            }
            if selection != .automatic { return focused(m, t) }
            let limit = motion.snow == .soft ? 550 : 350
            if let duration = motion.transitionMS, duration > limit && !m.backseat {
                return say(Cue("change_early"), t)
            }
        }
        if selection != .automatic { return focused(m, t) }
        // corrections follow the focus of the run
        switch focus {
        case .balance where isBackseat:
            return say(Cue("backseat_run"), t)
        case .edges where recent.count >= 3 && median(recent.suffix(3).map(\.rollRate)) < 0.6 * memory.targets.rollRate.value:
            return say(Cue("slow_edge_run"), t)
        case .parallel where aFrameCount >= 3 && !maybeWedge:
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

    private mutating func focused(_ m: TurnMetrics, _ t: Double) -> Cue? {
        switch selection {
        case .automatic: return nil
        case .symmetry:
            let left = recent.filter { !$0.isRight }.map(\.maxEdge)
            let right = recent.filter { $0.isRight }.map(\.maxEdge)
            guard !left.isEmpty, !right.isEmpty else { return nil }
            let a = mean(left), b = mean(right)
            let score = Int((100 * min(a,b)/max(1,max(a,b))).rounded())
            return say(.speech("Symmetry, \(score) percent."), t)
        case .angle:
            return say(Cue("angle_result", [Int(m.maxEdge.rounded())], side: m.isRight ? .left : .right), t)
        case .parallel:
            let aligned = !m.aFrame && m.wedge != true && m.parallelism >= 80
            return say(Cue(aligned ? "parallel_ok" : "parallel_fix"), t)
        case .transition:
            guard let ms = m.transitionMS else { return nil }
            return say(Cue("transition_result", [ms]), t)
        case .rhythm:
            guard recent.count >= 3, let q = m.quality, q.rhythmKnown != false else { return nil }
            return say(Cue(q.rhythm >= 75 ? "rhythm_ok" : "rhythm_fix"), t)
        }
    }

    public static func liftCue(_ run: FinishedRun) -> Cue? {
        guard let q = run.summary.quality,
              let best = run.measuredTurns.max(by: { $0.maxEdge < $1.maxEdge }) else { return nil }
        let left = run.measuredTurns.filter { !$0.isRight && $0.backseat }.count
        let right = run.measuredTurns.filter { $0.isRight && $0.backseat }.count
        let issue: Int
        if max(left,right) > 0 { issue = left == right ? 3 : (left > right ? 1 : 2) }
        else if min(q.balance,q.edging,q.rotary,q.rhythm) >= 85 { issue = 0 }
        else { issue = 4 + ([q.balance,q.edging,q.rotary,q.rhythm].enumerated().min { $0.element < $1.element }?.offset ?? 0) }
        return Cue("lift_iq", [q.iq, Int(best.maxEdge.rounded()), issue], side: best.isRight ? .left : .right)
    }

    /// Call regularly with the mean roll angle: detects straight sections. `apart`: degrees by which the boots tip to the inside against
    /// each other. A straight section in a wedge is somebody braking.
    public mutating func roll(_ phi: Double, apart: Double = 0, t: Double) -> Cue? {
        guard abs(phi) < 5, apart <= FusionConfig().aFrameDiff else { straightSince = nil; return nil }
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
        let turns = run.measuredTurns, s = run.summary
        beforeTurn = []
        if s.countsInTotals { runNumber += 1 }
        if usesPhone { return phoneRunFinished(s) }
        if s.countsInTotals { memory.runsTotal += 1 }
        guard s.measured else { return batteryCues(battery) }
        // the first rated run sets the targets, even if an unusable run came before it
        if Self.teaches(run), memory.targets == CoachTargets(), let msi = s.msi { memory.targets = CoachTargets(msi: msi) }
        let inZone = turns.filter { memory.targets.edgeInZone($0) }.count
        let findings = self.findings(run)

        if Self.teaches(run) {
            // the stored balance also contains `forwardMove`, which shows how the boots slow down and not where the body is
            var sub = s.sub
            sub.balance = 100 * max(0, 1 - s.backseatShare / 0.5)
            memory.plan.record(hitRate: focusHitRate(run), sub: sub)
            memory.targets.record(turns)
        }

        // without 8 turns in a row there is no index, so the short version leaves it out
        let numbers = [runNumber, turns.count, inZone, Int(s.maxEdge.rounded())]
        var cues = [s.msi.map { Cue("run_summary", numbers + [$0], focus: focus) }
            ?? Cue("run_summary_short", numbers, focus: focus)]
        cues += findings.prefix(2)
        return cues + batteryCues(battery)
    }

    private mutating func batteryCues(_ battery: [Side: Int]) -> [Cue] {
        var cues: [Cue] = []
        for side in Side.allCases where (battery[side] ?? 100) < 15 && !batteryWarned.contains(side) {
            batteryWarned.insert(side)
            cues.append(Cue("battery", side: side))
        }
        return cues
    }

    /// Enough reliable turns, and no gap or swapped boots, to judge technique and progress. A few good turns between
    /// rejected ones do not represent the run.
    static func teaches(_ run: FinishedRun) -> Bool {
        run.summary.measured && run.summary.hasGap != true && run.measuredTurns.count >= 6
    }

    /// Full-sentence analysis, most important first.
    public func findings(_ run: FinishedRun) -> [Cue] {
        let turns = run.measuredTurns, s = run.summary
        guard Self.teaches(run) else { return [] }
        var out: [(Focus, Cue)] = []
        // the edges tell it, not boots that turn at a different rate: the turn types would say something else
        let wedges = turns.filter { $0.suspectsSnowplow == true }.count
        if wedges >= 3 && Double(wedges) >= 0.4 * Double(turns.count) { out.append((.parallel, Cue("wedge"))) }
        if s.backseatShare > 0.4 { out.append((.balance, Cue("backseat"))) }
        let frames = turns.filter(\.isClearAFrame)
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

    // MARK: iPhone in the pocket

    private mutating func phoneTurn(_ m: TurnMetrics, t: Double) -> Cue? {
        let before = recent.dropLast().suffix(4).map(\.duration)
        let usual = mean(before)
        streak = before.count >= 2 && abs(m.duration - usual) <= 0.25 * usual ? streak + 1 : 0
        guard t - lastCue >= Self.cueInterval else { return nil }
        if streak >= 8, t - lastPraise >= Self.praiseInterval {
            let n = streak
            streak = 0
            lastPraise = t
            return say(Cue("phone_rhythm", [n]), t)
        }
        let d = recent.map(\.duration)
        if d.count == 6, standardDeviation(d) > 0.4 * mean(d), t - lastUneven >= 60 {
            lastUneven = t
            return say(Cue("phone_uneven"), t)
        }
        return nil
    }

    private func phoneRunFinished(_ s: RunSummary) -> [Cue] {
        // the sentences name the top speed and one of them the lean, so without these they are left out
        let speed = s.measuredTopSpeed.map { Int(($0 * 3.6).rounded()) }
        guard let p = s.phone, s.turnCount > 0 else { return speed.map { [Cue("phone_glide", [runNumber, $0])] } ?? [] }
        var cues: [Cue] = []
        if let speed, let lean = p.maxInclination { cues.append(Cue("phone_summary", [runNumber, s.turnCount, speed, Int(lean.rounded())])) }
        if s.turnCount >= 10, let l = p.leftSeconds, let r = p.rightSeconds, abs(l - r) > 0.25 * max(l, r) {
            cues.append(Cue("phone_asym", side: l < r ? .left : .right))
        }
        return cues
    }

    // MARK: rules

    private var isBackseat: Bool {
        guard recent.count >= 5 else { return false }
        let back = recent.filter { $0.lean < -memory.targets.backseat.value }.count
        return Double(back) > 0.4 * Double(recent.count)
    }

    private var aFrameCount: Int { recent.suffix(5).filter(\.isClearAFrame).count }

    private func isGood(_ m: TurnMetrics) -> Bool {
        memory.targets.edgeInZone(m) && m.edgeSimilarity >= 85 && m.earlyEdging >= 70 && !m.aFrame && !m.backseat
    }

    private func focusHitRate(_ run: FinishedRun) -> Double {
        let turns = run.measuredTurns
        let n = Double(max(turns.count, 1)), t = memory.targets
        switch focus {
        case .edges: return Double(turns.filter { t.edgeInZone($0) }.count) / n
        case .balance: return Double(turns.filter { $0.lean >= -t.backseat.value }.count) / n
        case .parallel: return Double(turns.filter { $0.edgeSimilarity >= t.similarity.value && !$0.aFrame }.count) / n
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
    public static let suggestions = ["How did I ski today?", "What's my focus?", "How good are my edges?",
                                     "Am I in the backseat?", "How fast was I?"]

    /// `all`: the runs of today, oldest first. A descent that may have been a gondola or a bus counts only after a yes.
    /// `hidingScore`: focus mode, see `ScoreCurtain`.
    public static func answer(_ question: String, runs all: [RunSummary], memory: CoachMemory, hidingScore: Bool = false) -> String {
        let runs = all.filter(\.countsInTotals)
        if runs.isEmpty, all.contains(where: \.needsConfirmation) {
            return "I only have a descent without recognized turns today. It counts once you confirm that it was a ski run."
        }
        let q = question.lowercased()
        func has(_ w: String...) -> Bool { w.contains { q.contains($0) } }
        guard let last = runs.last else { return "No runs yet today. Go ski one and I'll take a look." }
        let asksLast = has("last run", "last descent", "letzte abfahrt", "letzten abfahrt", "letzter lauf", "letzten lauf", "letztem lauf", "letzte fahrt", "letzten fahrt")
        // never the run before it instead
        if asksLast, all.last?.needsConfirmation == true { return "Your last descent has no recognized turns. It counts once you confirm that it was a ski run." }
        // the day is the sum of all runs, also if the iPhone alone recorded the last one
        let isDay = has("today", "heute", " day", "tag ", "tag?") && !asksLast
        let asksMore = isDay && runs.count > 1 || has("fokus", "focus")
        if let p = last.phone, let a = phoneAnswer(q, last, p, onlyTechnique: asksMore) { return a }
        let t = memory.targets
        let focus = memory.plan.focus
        if has("fokus", "üben", "ueben", "tipp", "verbesser", "focus", "practice", "work on", "tip", "improve") {
            return "Your focus: \(focus.title). \(advice(focus))"
                + (last.phone != nil && focus != .rhythm ? " I can only check that with both boot sensors." : "")
        }
        if !last.measured || last.hasGap == true, has("kante", "kantenwinkel", "aufkant", "edge", "edging", "rücklage", "ruecklage", "balance", "vorlage",
                               "backseat", "leaning back", "sitting back", "parallel", "pflug", "innenski", "wedge", "inside ski") {
            return "The sensor data from your last run isn't good enough to judge your technique."
        }
        if has("kante", "kantenwinkel", "aufkant", "edge", "edging") {
            return "Edge angle on your last run: median \(i(last.medianEdge)) degrees, peak \(i(last.maxEdge)) degrees. "
                + "Your target is \(i(t.edge.value)) degrees. Early edging: \(i(last.earlyEdging)) out of 100."
        }
        if has("rücklage", "ruecklage", "balance", "vorlage", "backseat", "leaning back", "sitting back") {
            return "Possible backseat in \(i(last.backseatShare * 100))% of your turns. \(advice(.balance))"
        }
        if has("parallel", "pflug", "innenski", "wedge", "inside ski") {
            return "Parallel skis: \(i(last.parallelism))%, by how alike your boots move. Edge similarity: \(i(last.edgeSimilarity)) out of 100. \(advice(.parallel))"
        }
        if has("schnell", "geschwindigkeit", "tempo", "km", "fast", "speed") {
            if asksLast {
                guard let top = last.measuredTopSpeed else { return "I have no speed reading for your last run." }
                return "Top speed on your last run: \(i(top * 3.6)) km/h."
            }
            guard let top = runs.compactMap(\.measuredTopSpeed).max() else { return "I have no speed reading for today." }
            return "Top speed today: \(i(top * 3.6)) km/h."
        }
        if asksLast {
            return "Last run: \(turns([last])), \(vertical(last.measuredDescent.map { [$0] } ?? [], of: 1)). "
                + (hidingScore ? ScoreCurtain.answer : last.altoIQ.map { "\(ScoreName.title) \($0)." } ?? "No \(ScoreName.title), it needs more reliable turns.")
                + " Next up: \(focus.title). \(advice(focus))"
        }
        let scores = runs.comparableScores
        let heights = runs.compactMap(\.measuredDescent)
        var text = "Today: \(count(runs.count, "run")), \(turns(runs)), \(vertical(heights, of: runs.count))."
        if hidingScore {
            text += " " + ScoreCurtain.answer
        } else if let best = scores.max(), let now = scores.last {
            text += " Best \(ScoreName.title) \(best), "
                + (last.altoIQ == nil ? "the last one with a score \(now). Your last run has none." : "most recent \(now).")
        } else {
            text += " I need more reliable turns for your \(ScoreName.title)."
        }
        return text + " Next up: \(focus.title). \(advice(focus))"
    }

    /// Questions about technique after a run with the phone only. nil: the general answers fit.
    private static func phoneAnswer(_ q: String, _ s: RunSummary, _ p: PhoneSummary, onlyTechnique: Bool) -> String? {
        func has(_ w: String...) -> Bool { w.contains { q.contains($0) } }
        if has("schnell", "geschwindigkeit", "tempo", "km", "fast", "speed") { return nil }
        if has("kante", "kantenwinkel", "aufkant", "rücklage", "ruecklage", "balance", "vorlage", "parallel", "pflug", "innenski",
               "edge", "edging", "backseat", "leaning back", "sitting back", "wedge", "inside ski") {
            return "I can't measure that with the iPhone in your pocket. I need the sensors on both boots for that."
        }
        if onlyTechnique { return nil }
        var text = "Last run: \(turns([s])), \(vertical(s.measuredDescent.map { [$0] } ?? [], of: 1)), "
            + (s.measuredTopSpeed.map { "top speed \(i($0 * 3.6)) km/h." } ?? "top speed unknown.")
        if s.turnCount > 0, let lean = p.maxInclination { text += " Estimated lean up to \(i(lean)) degrees." }
        if let r = p.rhythm { text += " Rhythm \(i(r)) out of 100. \(advice(.rhythm))" } else { text += " I need at least 8 turns in a row to judge your rhythm." }
        return text
    }

    static func advice(_ f: Focus) -> String {
        switch f {
        case .edges: return "Tip the skis right at the start of the turn, then let the arc build."
        case .balance: return "Light shin contact, hands forward, and stay over the middle of your skis."
        case .parallel: return "Tip your inside knee into the turn too, so both skis edge the same."
        case .rhythm: return "Count along evenly and make every turn the same length."
        }
    }

    private static func i(_ v: Double) -> Int { Int(v.rounded()) }
    /// 0 turns means that none were recognized, not that the skier made none.
    private static func turns(_ runs: [RunSummary]) -> String {
        let sum = runs.map(\.turnCount).reduce(0, +)
        guard sum > 0 else { return "no turns recognized" }
        return (runs.contains { $0.turnCount == 0 } ? "at least " : "") + count(sum, "turn")
    }
    /// A sum is a lower limit as soon as the height of one run is missing.
    private static func vertical(_ known: [Double], of runs: Int) -> String {
        guard !known.isEmpty else { return "vertical meters unknown" }
        return (known.count < runs ? "at least " : "") + "\(i(known.reduce(0, +))) vertical meters"
    }
    private static func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
}
