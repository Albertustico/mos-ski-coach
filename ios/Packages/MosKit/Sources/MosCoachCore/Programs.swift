import Foundation
import MosFusion

public enum Metric: String, CaseIterable, Sendable {
    case centered = "Centered Balance", stability = "Fore/Aft Stability", pressure = "Outside Ski Pressure Proxy"
    case angle = "Edge Angle", early = "Early Edging", similarity = "Edge Similarity"
    case parallel = "Parallel", shape = "Turn Shape", separation = "Upper/Lower Body Separation"
    case duration = "Turn Duration", transition = "Transition Speed", rhythm = "Tempo Consistency"
    case sync = "Edge Sync", rotation = "Boot Rotation"
    public static let pillars = ["Balance", "Edging", "Rotary", "Rhythm"]
    /// What Adaptive and Fixed may ask for, the first one is the default. Edge angle, force and pace are only shown.
    public static let targets: [Metric] = [.similarity,.parallel,.early,.shape,.rhythm]
    public static let groups: [[Metric]] = [[.centered,.stability,.pressure],[.angle,.early,.similarity],
        [.parallel,.shape,.separation],[.duration,.transition,.rhythm]]
    public var unit: String {
        switch self {
        case .centered,.stability,.angle,.separation,.sync: return "°"
        case .transition: return "ms"
        case .duration: return "s"
        case .rotation: return "°/s"
        default: return "%"
        }
    }
    public func reading(_ m: TurnMetrics) -> Double? {
        guard m.reliable == true else { return nil }
        switch self {
        case .centered: return abs(m.lean)
        case .stability: return m.pitchScatter
        case .pressure: return m.outsideLoadShare
        case .angle: return m.maxEdge
        case .early: return m.earlyEdging
        case .similarity: return m.edgeSimilarity
        case .parallel: return m.parallelism
        case .shape: return m.edgeReversal.map { 100*max(0,1-$0/25) }
        case .separation: return m.separationChange
        case .duration: return m.duration
        case .transition: return m.transitionMS.map(Double.init)
        case .rhythm: return m.consistency
        case .sync: return m.syncRMS
        case .rotation: return m.rotationDPS
        }
    }
    public func meanValue(_ rows: [TurnMetrics]) -> Double? {
        let values = rows.compactMap(reading).filter(\.isFinite)
        return values.isEmpty ? nil : values.reduce(0,+)/Double(values.count)
    }
    public func message(_ t: TurnMetrics) -> String? {
        guard let value = reading(t), value.isFinite else { return nil }
        if self == .sync {
            guard let ms = t.syncMS else { return nil }
            return "\(Int(value.rounded())) degrees, \(ms) milliseconds"
        }
        let suffix = ["°":"degrees","ms":"milliseconds","s":"seconds","%":"percent","°/s":"degrees per second"]
        let format = self == .duration ? "%.2f" : (self == .stability || self == .centered ? "%.1f" : "%.0f")
        return String(format:format,value)+" "+(suffix[unit] ?? unit)
    }
}

public enum Exercise: String, CaseIterable, Sendable {
    case outside = "Outside Ski Drill", leapers = "Carving Leapers", pivot = "Pivot Slips", steps = "Thousand Steps"
    case javelin = "Javelin Turns", tracks = "Railroad Tracks"
    public var instruction: String {
        switch self {
        case .javelin: return "Stay steady over the outside ski. This scores how quiet your boot stays fore and aft, not the ski crossing."
        case .tracks: return "Draw two parallel tracks. Roll both skis onto edge early and evenly."
        case .outside: return "Keep both boots tipping together. This scores the angle between them, not pressure."
        case .leapers: return "Change both edges at the same moment. This measures the timing gap, not a jump."
        case .pivot: return "Turn both boots smoothly. The goal is to pivot them together while the skis stay fairly flat."
        case .steps: return "Keep your steps small and in rhythm. This only scores your turn rhythm."
        }
    }
    public func check(_ t: TurnMetrics, level: Int) -> Bool? {
        guard t.reliable == true else { return nil }
        let x = Double(level-1)/19
        switch self {
        case .javelin: return t.pitchScatter.map { $0 <= 8-5*x && !t.backseat }
        case .tracks: return t.edgeSimilarity >= 55+35*x && t.earlyEdging >= 30+45*x
        case .outside: return t.syncRMS.map { $0 <= 14-9*x }
        case .leapers: return t.syncMS.map { Double($0) <= 220-150*x }
        case .pivot: return t.rotationDPS.map { $0 > 8 && t.parallelism >= 55+30*x && t.maxEdge <= 30-10*x }
        case .steps: return t.consistency.map { $0 >= 55+35*x }       // only the length of the turns, no quicker edge change
        }
    }
}

public struct LevelWindow: Codable, Sendable {
    public private(set) var level = 1
    public private(set) var window: [Bool] = []
    public var hits: Int { window.filter { $0 }.count }
    public init() {}
    public mutating func select(_ target: Int) {
        guard (1...20).contains(target), target != level else { return }
        level = target
        window.removeAll()
    }
    public mutating func record(_ verdict: Bool?) {
        guard let verdict else { return }
        window.append(verdict)
        if window.count > 20 { window.removeFirst() }
        if window.count == 20 && hits >= 16 && level < 20 { level += 1; window.removeAll() }
    }
}

private func middle(_ a: [Double]) -> Double {
    guard !a.isEmpty else { return 0 }
    let b = a.sorted()
    return (b[(b.count-1)/2]+b[b.count/2])/2
}

public struct BeatSession: Sendable {
    public enum Phase: String, Sendable { case idle, acquiring, locked, paused, summary }
    public private(set) var phase = Phase.idle
    public private(set) var period: Double?
    private var recent = [Double](), ratios = [Double]()
    public var deviation: Double? { ratios.isEmpty ? nil : 100*(middle(ratios)-1) }
    public init() {}
    public mutating func pause() { phase = .paused; recent.removeAll(); period = nil }
    public mutating func finish() { phase = .summary }
    public mutating func turn(_ seconds: Double?) {
        guard let seconds, (0.4...6).contains(seconds) else { pause(); return }
        if let period {
            guard abs(seconds/period-1) <= 0.35 else { pause(); return }
            ratios.append(period/seconds)
            self.period = AdaptiveRhythm.refine(period:period,duration:seconds)
            return
        }
        phase = .acquiring
        recent = Array((recent + [seconds]).suffix(5))
        let m = middle(recent)
        if recent.count == 5 && recent.allSatisfy({ abs($0/m-1) <= 0.1 }) {
            period = m
            phase = .locked
        }
    }
}

public extension TurnMetrics {
    /// Both boots reached nearly the same edge angle, whatever that angle is. 90 % is an assumption, not checked on snow.
    var evenEdges: Bool { reliable == true && edgeSimilarity.isFinite && edgeSimilarity >= 90 }
}

public struct Consistency: Sendable {
    public private(set) var start: Double?
    /// nil also after the 30 seconds, if there were fewer than 5 turns to judge.
    public private(set) var score: Int?
    public private(set) var isOver = false
    private var samples = [Double]()
    public var turnCount:Int { samples.count }
    private var matches = [Double]()
    /// Mean similarity of the two edge angles over the counted turns, in percent.
    public var edgeMatch:Int? { matches.isEmpty ? nil : Int((matches.reduce(0,+)/Double(matches.count)).rounded(.down)) }
    public init() {}
    /// End of the last turn that counted.
    public private(set) var lastTurn: Double?
    public mutating func begin(_ now: Double) { self = Self(); start = now+3 }
    /// The 30 seconds have passed at `t`, but a turn of them may still arrive.
    public func isSettling(_ t: Double) -> Bool { !isOver && start.map { t >= $0+30 } == true }
    /// `now`: of a turn its end. `settle`: s to wait for turns that arrive late before the result is out.
    public mutating func tick(_ now: Double, duration: Double? = nil, similarity: Double? = nil, settle: Double = 0) -> Int? {
        guard let start, !isOver else { return nil }
        if now < start { return Int(ceil(start-now)) }
        if now < start+30 {
            if let d = duration, now-d >= start {
                samples.append(d)
                lastTurn = now
                if let similarity, similarity.isFinite { matches.append(similarity) }
            }
            return 0
        }
        guard now >= start+30+settle else { return nil }
        isOver = true
        guard samples.count >= 5 else { return nil }
        let m = middle(samples)
        score = 100*samples.filter { abs($0/m-1) <= 0.1 }.count/samples.count
        return nil
    }
}

public struct RunReference: Codable, Sendable {
    public let iq: Int
    public let variation: Double
    public let context: String
    public let tip: String
    public init?(_ turns: [TurnMetrics], restart: Bool = false) {
        let good = turns.filter { $0.reliable == true && $0.quality != nil }
        guard good.count >= (restart ? 6 : 10), good.count*100 >= turns.count*95 else { return nil }
        let times = good.map(\.duration), m = middle(times)
        guard m > 0 else { return nil }
        variation = 1.4826 * middle(times.map { abs($0-m) }) / m
        guard let quality = TurnQuality.average(good.compactMap(\.quality)) else { return nil }
        iq = quality.iq
        let labels = good.compactMap { t -> String? in
            guard let p = t.prediction, p.confidence >= 45, let surface = p.surface, (p.surfaceConfidence ?? 0) >= 40 else { return nil }
            return p.kind.rawValue + surface.rawValue + ((p.grade ?? 0) >= 18 ? "steil" : "flach")
        }
        let groups = Dictionary(grouping: labels, by: { $0 })
        guard let key = groups.keys.sorted().first(where: { (groups[$0]?.count ?? 0)*2 > good.count }) else { return nil }
        // v5: the parts of the score changed with best8.4 and best8.6 to best8.8, older baselines are not compared
        context = "v5-" + (restart ? "restart-" : "") + key
        let l = good.filter { !$0.isRight }.map(\.duration), r = good.filter(\.isRight).map(\.duration)
        let difference = 2*(middle(r)-middle(l))/(middle(l)+middle(r))
        if restart {
            tip = middle(good.map(\.parallelism)) < 75 ? "On a run you know well, keep both skis working quietly together." : "On a run you know well, stick with that calm, centered stance."
        } else if l.count >= 5 && r.count >= 5 && abs(difference) > 0.15 {
            tip = "Your \(difference > 0 ? "left" : "right") turns were shorter on average. Notice both directions on the next run."
        } else if variation > 0.2 {
            tip = "Your rhythm was uneven. Try for even turns on the next open run."
        } else if middle(good.map(\.parallelism)) < 75 {
            tip = "Your boots moved differently from each other. Let both skis work together more quietly."
        } else { tip = "Keep the steady rhythm from that last run." }
    }
    public func brief(previous: Self?) -> String {
        var result = "\(ScoreName.title) \(iq). "
        if let previous, previous.context == context {
            result += "Last time \(previous.iq). "
            if previous.variation - variation >= 0.05 {
                result += "Your rhythm was steadier than on the last comparable run. "
            }
        } else { result += "Baseline saved. " }
        return result + tip
    }
}

public extension TurnQuality {
    /// The lowest part. A rhythm that nobody measured is no reason to work on it.
    var focusIndex: Int {
        let scores = [balance,edging,rotary] + (rhythmKnown == false ? [] : [rhythm])
        return scores.indices.min { scores[$0] < scores[$1] } ?? 0
    }
    var focusAdvice: String {
        ["Stay centered over your bindings and keep light contact at the shin.",
         "Build your edge angle earlier and more evenly.",
         "Keep both skis parallel as you change direction.",
         "Make your next few turns the same length."][focusIndex]
    }
}
