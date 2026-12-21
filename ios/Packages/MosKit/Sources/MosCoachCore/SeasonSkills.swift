import Foundation
import MosFusion

public enum Discipline: String, CaseIterable, Codable, Sendable {
    case parallel = "Parallel", carving = "Carving", short = "Short Turns", moguls = "Moguls", powder = "Powder"

    public init?(_ turn: TurnMetrics) {
        guard turn.reliable == true, turn.quality != nil, let prediction = turn.prediction else { return nil }
        if (prediction.surfaceConfidence ?? 0) >= 55 {
            if prediction.chopped == true { self = .moguls; return }
            if prediction.surface == .soft { self = .powder; return }
        }
        switch prediction.kind {
        case .short: self = .short
        case .medium,.gs: self = .carving
        case .drift: self = .parallel
        }
    }

    // Local weights, ordered balance / edging / rotary / rhythm.
    public var weights: [Double] {
        switch self {
        case .parallel: return [0.30,0.15,0.35,0.20]
        case .carving: return [0.20,0.45,0.25,0.10]
        case .short: return [0.15,0.20,0.30,0.35]
        case .moguls: return [0.35,0.10,0.20,0.35]
        case .powder: return [0.40,0.10,0.15,0.35]
        }
    }
}

public enum SkiSkill: String, CaseIterable, Sendable {
    case control = "Turning without skidding"
    case grip = "Starting turns with grip"
    case dynamic = "Skiing dynamically"
    case linking = "Smoothly linking turns"
    case angle = "Getting lower to the snow"
    case force = "Dialing up the G-force"

    public var exercise: Exercise {
        switch self {
        case .control: return .outside
        case .grip,.angle: return .tracks
        case .dynamic: return .leapers
        case .linking: return .steps
        case .force: return .javelin
        }
    }
    public var unit: String {
        switch self {
        case .angle: return "°"
        case .force: return " g"
        default: return "%"
        }
    }
    public func measurement(_ t: TurnMetrics) -> Double? {
        guard t.reliable == true else { return nil }
        switch self {
        case .control: return t.quality?.rotary
        case .grip: return t.earlyEdging
        case .dynamic: return t.quality?.edging
        case .linking: return t.quality?.rhythm
        case .angle: return t.maxEdge
        case .force: return t.gPeak
        }
    }
    public func target(_ level: Int) -> Double {
        let factor = Double(min(30,max(1,level))-1)/29
        switch self {
        case .force: return 1.05+factor*1.45
        case .angle: return 10+factor*65
        default: return 25+factor*70
        }
    }
    public func level(_ value: Double) -> Int {
        (1...30).last { target($0) <= value } ?? 0
    }

    public var tip: String {
        switch self {
        case .control: return "Trace a rounded arc. Keep the two skis pointing together through the finish."
        case .grip: return "Release the old edges together and roll progressively into the next arc."
        case .dynamic: return "Let both legs soften through the transition. Build the new edge gradually."
        case .linking: return "Count each change. Keep the time between left and right turns even."
        case .angle: return "Tip both boots together within your range of control. Compare the two angles."
        case .force: return "Stay centered as load builds through the arc. Compare smooth turns at the same pace."
        }
    }
}

public struct SkillSegment: Sendable {
    public let discipline: Discipline
    public let iq: Int
    public let metrics: [SkiSkill:Double]
    public init(discipline: Discipline, iq: Int, metrics: [SkiSkill:Double]) {
        self.discipline = discipline
        self.iq = iq
        self.metrics = metrics
    }

    /// Input is one run in chronological order. Break at gaps and changes of style.
    public static func split(_ turns:[TurnMetrics]) -> [Self] {
        var segments = [Self]()
        var group = [TurnMetrics]()
        var style: Discipline?
        func emit() {
            defer { group.removeAll(keepingCapacity:true) }
            guard group.count >= 3, let style, let quality = TurnQuality.average(group.compactMap(\.quality)) else { return }
            let weighted = zip(quality.axes,style.weights).reduce(0.0) { $0 + $1.0 * $1.1 }
            var metrics = [SkiSkill:Double]()
            for skill in SkiSkill.allCases {
                let values = group.compactMap(skill.measurement).filter(\.isFinite)
                if !values.isEmpty { metrics[skill] = values.reduce(0,+)/Double(values.count) }
            }
            segments.append(Self(discipline:style,iq:Int((weighted*1.6).rounded()),metrics:metrics))
        }
        for t in turns {
            let next = Discipline(t)
            if next != style || (group.last.map { t.start-$0.end > 2 } ?? false) { emit() }
            style = next
            if style != nil { group.append(t) }
        }
        emit()
        return segments
    }
}

public struct SkillReport: Sendable {
    public let best: [Discipline:Int]
    public let averages: [SkiSkill:Double]
    public let included: Int
    public init(newestFirst: [SkillSegment], discipline: Discipline) {
        let window = newestFirst.prefix(50)
        best = Dictionary(grouping:newestFirst,by:\.discipline).compactMapValues { $0.map(\.iq).max() }
        let top = window.filter { $0.discipline == discipline }.sorted { $0.iq > $1.iq }.prefix(5)
        included = top.count
        var result = [SkiSkill:Double]()
        for skill in SkiSkill.allCases {
            let values = top.compactMap { $0.metrics[skill] }.filter(\.isFinite)
            if !values.isEmpty { result[skill] = values.reduce(0,+)/Double(values.count) }
        }
        averages = result
    }
    public var recommended: SkiSkill? {
        SkiSkill.allCases.filter { averages[$0] != nil }.min { $0.level(averages[$0] ?? 0) < $1.level(averages[$1] ?? 0) }
    }
}
