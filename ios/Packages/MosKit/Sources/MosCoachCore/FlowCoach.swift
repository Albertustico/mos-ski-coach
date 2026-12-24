import Foundation
import MosFusion

public enum SkillAxis: String, CaseIterable, Sendable {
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

public struct ActiveCoach: Sendable {
    public private(set) var streak = 0
    public private(set) var target: Double?
    public private(set) var axis: SkillAxis?
    /// Set while a single metric is the focus. Then `target` is in its unit and `axis` is nil.
    public private(set) var metric: Metric?
    public private(set) var count = 0
    /// Changes with every new target. A streak belongs to one version.
    public private(set) var version = 0
    private var baseline = [[Double]]()
    private var tier = 0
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
    /// Another focus or style: a new baseline, and the target after it is a new version.
    public mutating func restart() {
        let next = version + 1
        self = Self()
        version = next
    }
    public mutating func turn(_ scores: [Double], selected: SkillAxis? = nil, adjustment: Double = 0) -> Result {
        if metric != nil { restart() }
        guard scores.count == 4, scores.allSatisfy({ (0...100).contains($0) }) else {
            interrupt()
            return .none
        }
        count += 1
        guard let axis, let target, let index = SkillAxis.allCases.firstIndex(of:axis) else {
            baseline.append(scores)
            if baseline.count == 10 {
                let medians = (0..<4).map { i in OfflineCoach.median(baseline.map { $0[i] }) ?? 0 }
                let index = selected.flatMap { SkillAxis.allCases.firstIndex(of:$0) }
                    ?? medians.indices.min(by:{ medians[$0] < medians[$1] }) ?? 0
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
    /// "62", "62 %" or "4.5°", with the direction: "at least 62 %", "at most 4.5°".
    public var targetText: String? {
        guard let target else { return nil }
        guard let metric else { return "at least \(Int(target))" }
        let number = metric.lowerIsBetter ? String(format:"%.1f",target) : String(Int(target))
        return "\(metric.lowerIsBetter ? "at most" : "at least") \(number)\(metric.unit == "%" ? " %" : metric.unit)"
    }
    /// Spoken once, right after the baseline.
    public var announcement: String? {
        guard count == 10, let target else { return nil }
        if let axis { return "\(axis.rawValue) target, \(Int(target))." }
        guard let metric else { return nil }
        return metric.lowerIsBetter ? "\(metric.rawValue) target, \(String(format:"%.1f",target)) degrees or less."
            : "\(metric.rawValue) target, \(Int(target)) percent."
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
    /// Which wording of the advice is due, see `SkillAxis.advices`. nil: the first one.
    public var variant: Int?
    /// nil: saved by an older version, or not clear enough. Then nothing is compared with it.
    public var context: ScoreContext?

    public mutating func analyze(_ valid: [TurnMetrics], prior: Self?) {
        // the same theme as last time: say it another way
        variant = prior.flatMap { $0.focus == focus && focus != nil ? ($0.variant ?? 0) + 1 : nil }
        guard valid.count >= 6 else { return }
        let same = prior.flatMap { p in context.flatMap { $0.comparable(to: p.context) ? p : nil } }
        previous = same?.iq
        previousScores = same?.scores
        let durations = valid.map(\.duration)
        let gaps = valid.map { abs($0.edgeDifference) }
        let lag = valid.compactMap { $0.syncMS.map { abs(Double($0)) } }
        let missed = valid.filter(\.backseat).count
        let gap = OfflineCoach.median(gaps) ?? 0
        edgeGap = gap >= 8
        lateSwitch = lag.count*2 >= valid.count && (OfflineCoach.median(lag) ?? 0) > 140
        if let period = OfflineCoach.median(durations), period > 0 {
            let spread = OfflineCoach.median(durations.map { abs($0-period) }) ?? 0
            shortRhythm = period < 1.5 && spread/period < 0.08
            if focus == .rhythm { evidence = String(format:"Typical timing variation was %.0f percent.",100*spread/period) }
        }
        if focus == .balance, missed > 0 { evidence = "Possible backseat finish on \(missed) of \(valid.count) turns." }
        if focus == .rotary { evidence = String(format:"Median boot angle difference was %.0f degrees.",gap) }
        if focus == .edging { evidence = String(format:"Early edging was %.0f percent.",OfflineCoach.median(valid.map(\.earlyEdging)) ?? 0) }
    }

    public init(iq: Int, previous: Int?, left: Double?, right: Double?, scores: [Double]) {
        self.iq = iq
        self.previous = previous
        self.left = left
        self.right = right
        self.scores = scores.count == 4 && scores.allSatisfy({ $0.isFinite }) ? scores : []
    }
    public var focus: SkillAxis? {
        scores.indices.min(by:{scores[$0] < scores[$1]}).map { SkillAxis.allCases[$0] }
    }
    public var parts: [String] {
        let trend = previous.map { iq == $0 ? "Unchanged." : "\(abs(iq-$0)) points \(iq > $0 ? "up" : "down")." } ?? ""
        guard let focus, let high = scores.indices.max(by:{scores[$0] < scores[$1]}), let low = scores.min() else { return [] }
        let tip = focus.advice(variant ?? 0)
        let observation = evidence ?? "\(focus.rawValue) scored \(Int(low.rounded())) out of a hundred."
        return ["\(ScoreName.title) \(iq). \(trend)", "Your strongest area was \(SkillAxis.allCases[high].rawValue).",
                "\(observation) \(tip)",
                "Try \(focus.drill.rawValue) next? Tap to accept."]
    }
    /// What was measured and what to do about it. nil: the parts of the score are not known.
    public var advice: String? { parts.count == 4 ? parts[2] : nil }
    /// The measured area that fell most since the last comparable run. It does not claim to be the cause of the score.
    public var decline: String? {
        guard let previous, previous > iq, let old = previousScores, old.count == 4, scores.count == 4 else { return nil }
        let changes = (0..<4).map { old[$0]-scores[$0] }
        guard let i = changes.indices.max(by:{changes[$0] < changes[$1]}), changes[i] > 0 else { return nil }
        return "The biggest measured change was \(SkillAxis.allCases[i].rawValue), from \(Int(old[i].rounded())) to \(Int(scores[i].rounded()))."
    }

    /// `hidingScore`: focus mode, see `ScoreCurtain`.
    public static func answer(_ phrase: String, review: Self?, temperatures: [Int], hidingScore: Bool = false) -> String? {
        let s = phrase.lowercased()
        func has(_ words: String...) -> Bool { words.contains { s.contains($0) } }
        if has("warm","temperatur","sensor","cold") {
            return temperatures.isEmpty ? "No current sensor readings." :
                "Sensor readings: " + temperatures.map(String.init).joined(separator:" and ") + " degrees Celsius."
        }
        guard has("link","left","right","recht","train","next","näch","warum","why","lower","niedrig","run","abfahrt") else { return nil }
        guard let review, review.parts.count == 4 else { return "No reliable run recorded yet." }
        if has("link","left","right","recht") {
            let left = has("link","left")
            guard let edge = left ? review.left : review.right else { return "No reliable edge reading." }
            return "\(left ? "Left" : "Right") peak edge angle: \(Int(edge.rounded())) degrees."
        }
        if has("warum","why","lower","niedrig") {
            if hidingScore { return ScoreCurtain.answer }
            if let reason = review.decline { return review.parts[0] + " " + reason }
            if review.previous == nil { return review.parts[0] + "There is no comparable earlier run." }
        }
        let parts = hidingScore ? review.partsWithoutScore : review.parts
        if has("train","next","näch") { return parts.suffix(2).joined(separator:" ") }
        return parts.dropLast().joined(separator:" ")
    }
}

/// A: score/trend, B: strength, C: measured issue, D: next drill.
/// Use recorded speech only where the telemetry supports the recording.
public struct LiftBuilder {
    private var router = DebriefCueRouter(lines:[
        .init(id:"sum_037",mode:"lift",stage:"debrief",trigger:"edge_gap_focus",text:"Edge angle gap",speech:"stationary_only"),
        .init(id:"sum_034",mode:"lift",stage:"debrief",trigger:"lag_focus",text:"Uneven edge timing",speech:"stationary_only"),
        .init(id:"sum_059",mode:"lift",stage:"debrief",trigger:"rhythm_focus",text:"Even changes",speech:"stationary_only")
    ])
    private var lastRun: String?
    public init() {}
    /// One recorded idea for the next run, after the debrief. nil: the measured values do not support one.
    public static func next(_ review: LiftReview) -> VoiceEvent? {
        guard let focus = review.focus, let low = review.scores.min() else { return nil }
        if review.lateSwitch == true { return .nextSwitch }
        if low >= 85 { return .nextKeep }
        switch focus {
        case .balance: return .nextBalance
        case .edging: return .nextEdging
        case .rotary: return .nextRotary
        case .rhythm: return .nextRhythm
        }
    }
    /// `hidingScore`: without the first line and without a number of the score.
    public mutating func build(_ review: LiftReview, runID: String, stopped: Bool, enabled: Bool, hidingScore: Bool = false) -> [Cue] {
        let parts = review.parts
        guard enabled, stopped, parts.count == 4, !runID.isEmpty, runID != lastRun else { return [] }
        lastRun = runID
        var result = parts.map(Cue.speech)
        if hidingScore { result.replaceSubrange(1..., with: review.partsWithoutScore.map(Cue.speech)) }
        if review.shortRhythm == true && review.scores[3] == review.scores.max() { result[1] = Cue("sum_025") }
        let metric: OfflineCoach.Metric?
        if review.lateSwitch == true { metric = .switchLag }
        else if review.edgeGap == true { metric = .edgeGap }
        else if review.focus == .rhythm { metric = .rhythmSpread }
        else { metric = nil }
        if let metric {
            let item = OfflineCoach.Finding(status:.improveFocus,metric:metric,current:nil,reference:nil,margin:nil,
                                            baselineRuns:[],reason:"currentRunFocus")
            let choice = OfflineCoach.select([item],taskMetric:metric,phase:.safelyStationary,modeFreeSki:false,
                                             optedIn:enabled,selfReportsTired:false,hardwareProblem:false)
            if let clip = router.reserve(runID:runID,mode:"lift",selection:choice) {
                if metric == .rhythmSpread { result.insert(Cue(clip.id),at:3) }
                else { result[2] = Cue(clip.id) }
            }
        }
        if hidingScore { result.removeFirst() }
        return result
    }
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
    private static let smallest = 2.0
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
