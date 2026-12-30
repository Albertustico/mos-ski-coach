import Foundation
import MosFusion

public enum SkillAxis: String, CaseIterable, Codable, Sendable {
    case balance, edging, rotary, rhythm
    public var drill: Exercise {
        switch self {
        case .balance: return .javelin
        case .edging: return .tracks
        case .rotary: return .outside
        case .rhythm: return .steps
        }
    }
    public var advice: String {
        switch self {
        case .balance: return "Keep your stance centered through the finish."
        case .edging: return "Build both edges gradually from the start."
        case .rotary: return "Steer both skis together."
        case .rhythm: return "Aim for evenly spaced edge changes."
        }
    }
}

public extension TurnQuality {
    var axes: [Double] { [balance, edging, rotary, rhythm] }
}

public extension Metric {
    /// Metrics that Active Coach can take as the only focus, by area. Edge angle, G-force, turn time and speed are left
    /// out on purpose: a rising target there would push for more risk instead of better technique.
    static let focusGroups: [(axis: SkillAxis, metrics: [Metric])] = [
        (.balance,[.stability]), (.edging,[.early,.similarity]), (.rotary,[.parallel,.shape,.sync]), (.rhythm,[.rhythm])]
    static var focusable: [Metric] { focusGroups.flatMap(\.metrics) }
    var lowerIsBetter: Bool { self == .stability || self == .sync || self == .centered }
}
private extension Metric {
    /// What one point of a score is worth in the unit of the metric, and the best target that is still asked for.
    var step: Double { self == .stability ? 0.1 : self == .sync ? 0.25 : 1 }
    var limit: Double { self == .stability ? 1 : self == .sync ? 3 : 97 }
}

extension SkillAxis {
    /// The area with the lowest score. If `usual` is about as low, the order is not clear and the focus stays there. "About" is what
    /// `FocusTarget` takes for no change.
    /// `even`: the turns took the same time, so rhythm is no area to work on, see `LiftReview.focus`.
    static func weakest(_ scores: [Double], even: Bool, usual: SkillAxis?) -> SkillAxis? {
        let open = allCases.indices.filter { scores.indices.contains($0) && (!even || allCases[$0] != .rhythm) }
        guard let low = open.min(by: { scores[$0] < scores[$1] }) else { return nil }
        if let usual, let i = open.first(where: { allCases[$0] == usual }), scores[i]-scores[low] < FocusTarget.smallest { return usual }
        return allCases[low]
    }
}

public struct ActiveCoach: Sendable {
    public private(set) var streak = 0
    public private(set) var target: Double?
    public private(set) var axis: SkillAxis?
    /// Set while a single metric is the focus. Then `target` is in its unit and `axis` is nil.
    public private(set) var metric: Metric?
    public private(set) var count = 0
    /// Changes with every new target. A streak belongs to one version.
    public private(set) var version = 0
    private var baseline = [[Double]](), durations = [Double]()
    private var tier = 0
    /// The area before the last restart.
    private var last: SkillAxis?
    /// The answer to one turn, judged by the target that was valid before it.
    public struct Result: Equatable, Sendable {
        public let ping, raised: Bool
        /// Hits in a row for that target, including this turn.
        public let streak: Int
        fileprivate static let none = Self(ping: false, raised: false, streak: 0)
    }
    public init() {}
    public mutating func interrupt() {
        streak = 0
        if target == nil { restart() }
    }
    /// A turn was missed or fits no style: nobody knows whether it was a hit. The target and the baseline so far stay.
    public mutating func breakStreak() { streak = 0 }
    /// Another focus or style: a new baseline, and the target after it is a new version.
    public mutating func restart() {
        let next = version + 1, before = axis ?? last
        self = Self()
        version = next
        last = before
    }
    /// `duration`: of the turn. Even turns are not asked for more rhythm unless the rider chose it, see `LiftReview.focus`.
    /// `usual`: what the last run was about. It stays the focus if another area is hardly lower.
    public mutating func turn(_ scores: [Double], duration: Double? = nil, selected: SkillAxis? = nil, usual: SkillAxis? = nil, adjustment: Double = 0) -> Result {
        if metric != nil { restart() }
        guard scores.count == 4, scores.allSatisfy({ (0...100).contains($0) }) else {
            interrupt()
            return .none
        }
        count += 1
        guard let axis, let target, let index = SkillAxis.allCases.firstIndex(of:axis) else {
            baseline.append(scores)
            if let duration { durations.append(duration) }
            if baseline.count == 10 {
                let even = durations.count == 10 && LiftReview.isEven(durations) == true
                let medians = (0..<4).map { i in OfflineCoach.median(baseline.map { $0[i] }) ?? 0 }
                let area = selected ?? SkillAxis.weakest(medians,even:even,usual:last ?? usual)
                let index = area.flatMap { SkillAxis.allCases.firstIndex(of:$0) } ?? 0
                self.axis = SkillAxis.allCases[index]
                self.target = min(97,max(1,medians[index].rounded()+2+adjustment))
            }
            return .none
        }
        guard scores[index] >= target else { streak = 0; return .none }
        return hit(next:min(97,target+1))
    }
    /// The same with one metric as the focus. A turn without a reliable reading breaks the streak and never counts as a
    /// miss of 0. A metric outside `Metric.focusable` is not coached.
    public mutating func turn(_ turn: TurnMetrics, focus: Metric, adjustment: Double = 0) -> Result {
        if metric != focus { restart() }
        guard Metric.focusable.contains(focus), let value = focus.reading(turn), value.isFinite, value >= 0 else {
            interrupt()
            return .none
        }
        metric = focus
        count += 1
        let sign = focus.lowerIsBetter ? -1.0 : 1.0
        func bounded(_ x: Double) -> Double { focus.lowerIsBetter ? max(focus.limit,x) : min(focus.limit,max(1,x)) }
        guard let target else {
            baseline.append([value])
            if baseline.count == 10, let median = OfflineCoach.median(baseline.map { $0[0] }) {
                let start = focus.lowerIsBetter ? median : median.rounded()
                self.target = bounded(start + sign*(2+adjustment)*focus.step)
            }
            return .none
        }
        guard sign*value >= sign*target else { streak = 0; return .none }
        return hit(next:bounded(target + sign*focus.step))
    }
    private mutating func hit(next: Double) -> Result {
        streak += 1
        let reached = streak
        // the hits so far belong to the old target
        let up = tier < 3 && streak == 10 && next != target
        if up { tier += 1; target = next; version += 1; streak = 0 }
        return Result(ping: true, raised: up, streak: reached)
    }
    /// "Edge Similarity" or "Balance", nil during the baseline of the recommended area.
    public var focusName: String? { metric?.rawValue ?? axis?.rawValue.capitalized }
    /// Rounded to the side where it is certainly a hit: with a target of 62.5 a turn of 62 is a miss.
    private func shown(_ target: Double) -> String {
        metric?.lowerIsBetter == true ? String(format:"%.1f",((target*10+1e-6).rounded(.down))/10) : String(Int((target-1e-6).rounded(.up)))
    }
    /// "62", "62 %" or "4.5°", with the direction: "at least 62 %", "at most 4.5°".
    public var targetText: String? {
        guard let target else { return nil }
        guard let metric else { return "at least \(shown(target))" }
        let number = shown(target)
        return "\(metric.lowerIsBetter ? "at most" : "at least") \(number)\(metric.unit == "%" ? " %" : metric.unit)"
    }
    /// Spoken once, right after the baseline.
    public var announcement: String? {
        guard count == 10, let target else { return nil }
        if let axis { return "\(axis.rawValue) target, \(shown(target))." }
        guard let metric else { return nil }
        return metric.lowerIsBetter ? "\(metric.rawValue) target, \(shown(target)) degrees or less."
            : "\(metric.rawValue) target, \(shown(target)) percent."
    }
}

public struct LiftReview: Codable, Sendable {
    public let iq: Int
    /// Only from a comparable run, see `ScoreContext`.
    public private(set) var previous: Int?
    public let left, right: Double?
    public let scores: [Double]
    public var focusReading:String?
    public var terrain:String?
    public var recordBefore:Int?
    public var personalBest:Bool?
    public var peakKPH: Int?
    public var previousScores: [Double]?
    public var evidence: String?
    public var shortRhythm: Bool?
    public var lateSwitch: Bool?
    public var edgeGap: Bool?
    /// The turns took about the same time. nil: not measured, or saved by an older version.
    public var evenTiming: Bool?
    /// Median edge angle of the outside boot in left and in right turns, only if the two sides are clearly apart. nil: alike or not known.
    public var sides: [Double]?
    /// The area the rider chose, otherwise that of the run before. It stays the focus if another one is hardly lower.
    public var usual: SkillAxis?
    /// Which wording of the advice is due, see `SkillAxis.advices`. nil: the first one.
    public var variant: Int?
    /// nil: saved by an older version, or not clear enough. Then nothing is compared with it.
    public var context: ScoreContext?

    /// `chosen`: the area the rider picked for this run.
    public mutating func analyze(_ valid: [TurnMetrics], prior: Self?, chosen: SkillAxis? = nil) {
        usual = chosen ?? prior?.focus
        let lag = valid.compactMap { $0.syncMS.map { abs(Double($0)) } }
        let durations = valid.map(\.duration)
        if valid.count >= 6 {
            lateSwitch = lag.count*2 >= valid.count && (OfflineCoach.median(lag) ?? 0) > 140
            evenTiming = Self.isEven(durations)
            sides = Self.unlike(valid)
        }
        // the same theme as last time: say it another way
        variant = prior.flatMap { $0.focus == focus && (focus != nil || theme != nil && $0.theme == theme) ? ($0.variant ?? 0) + 1 : nil }
        guard valid.count >= 6 else { return }
        let same = prior.flatMap { p in context.flatMap { $0.comparable(to: p.context) ? p : nil } }
        previous = same?.iq
        previousScores = same?.scores
        let gaps = valid.map { abs($0.edgeDifference) }
        let missed = valid.filter(\.backseat).count
        let gap = OfflineCoach.median(gaps) ?? 0
        edgeGap = gap >= 8
        shortRhythm = evenTiming == true && (OfflineCoach.median(durations) ?? .infinity) < 1.5
        if focus == .rhythm, let spread = Self.spread(durations) { evidence = String(format:"Your turns differed in length by %.0f percent.",100*spread) }
        if focus == .balance, missed > 0 { evidence = "Possible backseat finish on \(missed) of \(valid.count) turns." }
        if focus == .rotary {
            evidence = theme == .switching ? String(format:"One ski changed its edge %.0f milliseconds after the other.",OfflineCoach.median(lag) ?? 0)
                : String(format:"Median boot angle difference was %.0f degrees.",gap)
        }
        if focus == .edging { evidence = String(format:"Early edging was %.0f percent.",OfflineCoach.median(valid.map(\.earlyEdging)) ?? 0) }
    }

    public init(iq: Int, previous: Int?, left: Double?, right: Double?, scores: [Double]) {
        self.iq = iq
        self.previous = previous
        self.left = left
        self.right = right
        self.scores = scores.count == 4 && scores.allSatisfy({ $0.isFinite }) ? scores : []
    }
    /// From here on an area needs no correction.
    static let good = 85.0
    /// How far the turns are from the middle one on average, as a share of its time. This is what `TurnQuality` measures as evenness.
    /// The middle distance would call a run even in which every second turn is much longer.
    static func spread(_ durations: [Double]) -> Double? {
        guard let period = OfflineCoach.median(durations), period > 0 else { return nil }
        return durations.reduce(0) { $0 + abs($1-period) }/Double(durations.count)/period
    }
    /// A quarter and 8 degrees apart, from four turns to each side. The limits are assumptions, not checked on snow.
    static func unlike(_ turns: [TurnMetrics]) -> [Double]? {
        let left = turns.filter { !$0.isRight }.map(\.maxEdge), right = turns.filter(\.isRight).map(\.maxEdge)
        guard min(left.count, right.count) >= 4, let l = OfflineCoach.median(left), let r = OfflineCoach.median(right),
              abs(l-r) >= 8, min(l, r) <= 0.75*max(l, r) else { return nil }
        return [l, r]
    }
    static func isEven(_ durations: [Double]) -> Bool? { spread(durations).map { $0 < 0.08 } }
    /// The one area to work on: the lowest score. If all are good, only skis that change their edges one after the other are left.
    /// If the turns are even, a low rhythm comes from the time of the edge change alone. Long turns take longer there, and nobody
    /// is asked to hurry, so that rhythm is no area to work on.
    /// nil: nothing to correct, or the areas are not known.
    public var focus: SkillAxis? {
        guard !scores.isEmpty, let low = SkillAxis.weakest(scores,even:evenTiming == true,usual:usual.flatMap { score($0) < Self.good ? $0 : nil }) else { return nil }
        return score(low) < Self.good ? low : lateSwitch == true ? .rotary : nil
    }
    /// What the words, the recording, the exercise and the idea for the next run are about. One run gets one theme.
    enum Theme: Equatable { case area(SkillAxis), switching, edgeGap, sides, keep }
    var theme: Theme? {
        guard !scores.isEmpty else { return nil }
        guard let focus else { return sides == nil ? .keep : .sides }
        guard focus == .rotary else { return .area(focus) }
        return lateSwitch == true ? .switching : edgeGap == true ? .edgeGap : .area(focus)
    }
    /// The exercise that fits. nil: nothing to correct.
    public var drill: Exercise? { theme == .switching ? .leapers : focus?.drill }

    /// Score, trend and reason. Then the strongest area, what to do, and the exercise if there is something to correct.
    /// Empty if the areas are not known.
    public var parts: [String] {
        words(["\(ScoreName.title) \(iq).", change].compactMap { $0 }.joined(separator:" "), unmeasured: focus.map { "\($0.rawValue) scored \(Int(score($0).rounded())) out of a hundred." })
    }
    private func score(_ axis: SkillAxis) -> Double { SkillAxis.allCases.firstIndex(of: axis).map { scores[$0] } ?? 0 }
    /// The question that offers an exercise, answered by a tap or by voice.
    public static func offer(_ drill: Exercise) -> String { "Try \(drill.rawValue) next? Tap to accept." }
    /// `headline` nil: focus mode. `unmeasured`: stands in for the evidence if there is none.
    func words(_ headline: String?, unmeasured: String?) -> [String] {
        guard let high = scores.indices.max(by:{scores[$0] < scores[$1]}) else { return [] }
        let tip = focus == nil && sides?.count == 2 ? sidesTip(sides!) : focus.map { "\(evidence ?? unmeasured ?? "") \($0.advice(variant ?? 0))" }
            ?? (scores.allSatisfy { $0 >= Self.good } ? "All four areas were good." : "Your turns were even and the other areas were good.")
                + ((variant ?? 0) % 2 == 1 ? " Nothing to change." : " Ski the next run the same way.")
        return [headline, "Your strongest area was \(SkillAxis.allCases[high].rawValue).", tip, drill.map(Self.offer)].compactMap { $0 }
    }
    /// The areas are good, but one side is skied differently. Both sides are named, none of them as the better one: a slope that
    /// falls to one side has the same effect.
    private func sidesTip(_ s: [Double]) -> String {
        "Your left turns had \(Int(s[0].rounded())) degrees of edge, your right turns \(Int(s[1].rounded())). "
            + ((variant ?? 0) % 2 == 1 ? "On an even slope, finish both turns the same way." : "If the slope was even, make both sides feel the same.")
    }
    /// The strongest area is the same as in the comparable run before. The voice then leaves it out, the screen still shows it.
    public var strengthRepeats: Bool {
        guard let old = previousScores, old.count == scores.count, let high = scores.max(), let before = old.max() else { return false }
        return scores.firstIndex(of: high) == old.firstIndex(of: before)
    }
    /// What was measured and what to do about it. nil: the parts of the score are not known.
    public var advice: String? { parts.isEmpty ? nil : parts[2] }

    /// How the score stands against the last comparable run, and why. nil: there is no such run.
    public var change: String? {
        guard let previous else { return nil }
        let trend = iq == previous ? "Unchanged." : "\(points(abs(iq-previous))) \(iq > previous ? "up" : "down")."
        return [trend, isNotable ? reason : nil].compactMap { $0 }.joined(separator:" ")
    }
    /// A point more or less needs no reason, unless two areas moved against each other.
    private var isNotable: Bool {
        guard let previous else { return false }
        return abs(iq-previous) >= 2 || worth?.contains { abs($0) >= 2 } == true
    }
    /// What each area gave or took since the last comparable run, in points of the score. nil: the weights are not known.
    private var worth: [Double]? {
        guard let old = previousScores, old.count == 4, scores.count == 4, let contract = ScoreContract.named(context?.contract) else { return nil }
        return (0..<4).map { 1.6*(scores[$0]-old[$0])*contract.weights[$0] }
    }
    func points(_ n: Int) -> String { "\(n) point\(n == 1 ? "" : "s")" }
    /// Why the score changed since the last comparable run: what the areas gave and took by the weights of the score.
    /// nil: there is no such run. Without known weights only the area that changed most, which is no cause.
    public var reason: String? {
        guard let previous, let old = previousScores, old.count == 4, scores.count == 4 else { return nil }
        let changes = (0..<4).map { scores[$0]-old[$0] }
        func name(_ i: Int) -> String { SkillAxis.allCases[i].rawValue }
        guard let worth else {
            let sign = Double((iq-previous).signum())
            guard let i = changes.indices.max(by:{sign*changes[$0] < sign*changes[$1]}), sign*changes[i] > 0 else { return nil }
            return "The biggest measured change was \(name(i)), from \(Int(old[i].rounded())) to \(Int(scores[i].rounded()))."
        }
        guard let up = worth.indices.max(by:{worth[$0] < worth[$1]}), let down = worth.indices.min(by:{worth[$0] < worth[$1]}) else { return nil }
        let gain = Int(worth[up].rounded()), loss = -Int(worth[down].rounded())
        if gain < 1 && loss < 1 { return previous == iq ? nil : "No area changed by more than a point." }
        let rise = gain < 1 ? nil : "\(name(up).capitalized) added \(points(gain)).", fall = loss < 1 ? nil : "\(name(down).capitalized) cost \(points(loss))."
        return (iq < previous ? [fall, rise] : [rise, fall]).compactMap { $0 }.joined(separator:" ")
    }

    /// `hidingScore`: focus mode, see `ScoreCurtain`. `mode`: decides whether another exercise is offered, see `tasks`.
    public static func answer(_ phrase: String, review: Self?, temperatures: [Int], mode: SkiMode = .flow, hidingScore: Bool = false) -> String? {
        let s = phrase.lowercased()
        func has(_ words: String...) -> Bool { words.contains { s.contains($0) } }
        if has("warm","temperatur","sensor","cold") {
            return temperatures.isEmpty ? "No current sensor readings." :
                "Sensor readings: " + temperatures.map(String.init).joined(separator:" and ") + " degrees Celsius."
        }
        guard has("link","left","right","recht","train","next","näch","warum","why","lower","niedrig","run","abfahrt") else { return nil }
        guard let review, !review.parts.isEmpty else { return "No reliable run recorded yet." }
        if has("link","left","right","recht") {
            let left = has("link","left")
            guard let edge = left ? review.left : review.right else { return "No reliable edge reading." }
            return "\(left ? "Left" : "Right") peak edge angle: \(Int(edge.rounded())) degrees."
        }
        if has("warum","why","lower","niedrig") {
            if hidingScore { return ScoreCurtain.answer }
            if review.previous == nil { return review.parts[0] + " There is no comparable earlier run." }
            return ([review.parts[0]] + (review.isNotable ? [] : [review.reason].compactMap { $0 }) + review.parts(in: mode).dropFirst(2)).joined(separator:" ")
        }
        let parts = review.parts(in: mode, hidingScore: hidingScore)
        if has("train","next","näch") { return parts.dropFirst(hidingScore ? 1 : 2).joined(separator:" ") }
        return parts.prefix(hidingScore ? 2 : 3).joined(separator:" ")
    }
}

/// A: score, trend and reason, B: strength, C: measured issue, D: next drill. Without an issue C is praise and D is missing.
/// Use recorded speech only where the telemetry supports the recording.
public struct LiftBuilder {
    private var router = DebriefCueRouter(lines:[
        .init(id:"sum_037",mode:"lift",stage:"debrief",trigger:"edge_gap_focus",text:"Edge angle gap",speech:"stationary_only"),
        .init(id:"sum_034",mode:"lift",stage:"debrief",trigger:"lag_focus",text:"Uneven edge timing",speech:"stationary_only"),
        .init(id:"sum_059",mode:"lift",stage:"debrief",trigger:"rhythm_focus",text:"Even changes",speech:"stationary_only")
    ])
    private var lastRun: String?
    public init() {}
    /// One recorded idea for the next run. nil: the measured values do not support one.
    static func next(_ review: LiftReview) -> VoiceEvent? {
        switch review.theme {
        case nil: return nil
        case .switching: return .nextSwitch
        case .sides: return nil     // no recording speaks about one side only
        case .keep: return .nextKeep
        case .area(.balance): return .nextBalance
        case .area(.edging): return .nextEdging
        case .area(.rotary), .edgeGap: return .nextRotary
        case .area(.rhythm): return .nextRhythm
        }
    }
    /// Without the exercise, which is one of the `tasks`. `hidingScore`: without the first line and without a number of the score.
    public mutating func build(_ review: LiftReview, runID: String, stopped: Bool, enabled: Bool, hidingScore: Bool = false) -> [Cue] {
        let parts = review.parts
        guard enabled, stopped, !parts.isEmpty, !runID.isEmpty, runID != lastRun else { return [] }
        lastRun = runID
        var result = parts.prefix(3).map(Cue.speech)
        if hidingScore { result.replaceSubrange(1..., with: review.partsWithoutScore.prefix(2).map(Cue.speech)) }
        if review.shortRhythm == true && review.scores[3] == review.scores.max() { result[1] = Cue("sum_025") }
        let metric: OfflineCoach.Metric? = switch review.theme {
        case .switching: .switchLag
        case .edgeGap: .edgeGap
        case .area(.rhythm): .rhythmSpread
        default: nil
        }
        // the same theme as last time: the written tip has other words then, a recording would repeat itself
        if let metric, (review.variant ?? 0) % 2 == 0 {
            let item = OfflineCoach.Finding(status:.improveFocus,metric:metric,current:nil,reference:nil,margin:nil,
                                            baselineRuns:[],reason:"currentRunFocus")
            let choice = OfflineCoach.select([item],taskMetric:metric,phase:.safelyStationary,modeFreeSki:false,
                                             optedIn:enabled,selfReportsTired:false,hardwareProblem:false)
            if let clip = router.reserve(runID:runID,mode:"lift",selection:choice) {
                if metric == .rhythmSpread { result.insert(Cue(clip.id),at:3) }
                else { result[2] = Cue(clip.id) }
            }
        }
        if review.strengthRepeats { result.remove(at:1) }
        if hidingScore { result.removeFirst() }
        return result
    }
    /// Where `build` puts the tip.
    public static func tipIndex(_ review: LiftReview, hidingScore: Bool) -> Int { (hidingScore ? 0 : 1) + (review.strengthRepeats ? 0 : 1) }
}

public extension LiftReview {
    enum Task: Equatable, Sendable { case offer(Exercise), idea(VoiceEvent) }
    /// What the next run is for, said after the debrief: one thing, the first of these that can be said. A rider in the middle of an
    /// exercise is not sent to another one, and one who comes back after a break gets none. The same theme again: words before the exercise.
    func tasks(in mode: SkiMode) -> [Task] {
        if mode == .pro { return [.idea(.nextDrill)] }
        let idea = LiftBuilder.next(self).map { [Task.idea($0)] } ?? []
        guard let drill, mode != .restart else { return mode == .beat ? [.idea(.nextWithoutBeat)] : idea }
        return (variant ?? 0) % 2 == 1 ? idea + [.offer(drill)] : [.offer(drill)]
    }
    /// The words about the run, with the offer only in a mode that offers an exercise.
    func parts(in mode: SkiMode, hidingScore: Bool = false) -> [String] {
        let all = hidingScore ? partsWithoutScore : parts
        guard let drill, exercise(in: mode) == nil else { return all }
        return all.filter { $0 != Self.offer(drill) }
    }
    /// The exercise to choose after the run: the one the voice offers, and none where it offers none.
    func exercise(in mode: SkiMode) -> Exercise? {
        for case .offer(let drill) in tasks(in: mode) { return drill }
        return nil
    }
}

/// The exercise a tap or a yes accepts: only one that was heard to the end.
public struct HeardOffer: Equatable, Sendable {
    public private(set) var drill: Exercise?
    private var saying: Exercise?
    public init() {}
    /// A sentence begins. `drill`: the exercise of the last run.
    public mutating func begin(_ text: String, drill: Exercise?) {
        saying = drill.flatMap { text.hasSuffix(LiftReview.offer($0)) ? $0 : nil }
    }
    public mutating func end(completed: Bool) {
        if completed, let saying { drill = saying }
        saying = nil
    }
    /// Another run, another mode, silence, or it was accepted.
    public mutating func clear() { self = Self() }
}

public enum TargetStyle:String,CaseIterable,Sendable {
    case monitor = "Monitor", adaptive = "Adaptive", fixed = "Fixed"
}

/// Feedback targets in the unit of the metric. An adaptive target is checked after each block of ten valid turns.
public struct FocusTarget:Sendable {
    public private(set) var target:Double?
    public private(set) var streak = 0
    /// Changes with every new target. A streak belongs to one version.
    public private(set) var version = 0
    private var block = [Double]()
    /// Smaller changes than this keep the target, so that it does not jump back and forth.
    static let smallest = 2.0
    public init() {}
    /// Another style: an adaptive target starts again with a new baseline.
    public mutating func restart() {
        let next = version + 1
        self = Self()
        version = next
    }
    private mutating func set(_ next:Double) {
        guard next != target else { return }
        target = next
        version += 1
        streak = 0
    }
    /// A target chosen by the rider. Call it before `record`, so that the first turn already counts for it.
    public mutating func fix(_ value:Double,limit:Double) { set(min(limit,max(0,value))) }
    /// The turn is judged by the target that was valid before it.
    public mutating func record(_ reading:Double?,fixed:Double?,limit:Double,lowerIsBetter:Bool = false) -> Bool {
        guard let reading,reading.isFinite,reading >= 0 else {
            streak = 0
            block.removeAll()
            return false
        }
        if let fixed { fix(fixed,limit:limit) }
        let hit = target.map { lowerIsBetter ? reading <= $0 : reading >= $0 } ?? false
        streak = hit ? streak+1 : 0
        if fixed == nil {
            block.append(reading)
            if block.count == 10 {
                let middle = (OfflineCoach.median(block) ?? 0).rounded()
                let next = min(limit,max(1,middle+(lowerIsBetter ? -1 : 1)))
                if target.map({ abs($0-next) >= Self.smallest }) ?? true { set(next) }
                block.removeAll()
            }
        }
        return hit
    }
}
