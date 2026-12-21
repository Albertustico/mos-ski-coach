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

public struct ActiveCoach: Sendable {
    public private(set) var streak = 0
    public private(set) var target: Double?
    public private(set) var axis: SkillAxis?
    public private(set) var count = 0
    private var baseline = [[Double]]()
    private var tier = 0
    public init() {}
    public mutating func interrupt() {
        streak = 0
        if target == nil { self = Self() }
    }
    public mutating func turn(_ scores: [Double], selected: SkillAxis? = nil, adjustment: Double = 0) -> (ping: Bool, raised: Bool) {
        guard scores.count == 4, scores.allSatisfy({ (0...100).contains($0) }) else {
            interrupt()
            return (false,false)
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
            return (false,false)
        }
        guard scores[index] >= target else { streak = 0; return (false,false) }
        streak += 1
        let up = tier < 3 && streak == (tier+1)*10
        if up { tier += 1; self.target = target+1 }
        return (true,up)
    }
}

public struct LiftReview: Codable, Sendable {
    public let iq: Int
    public let previous: Int?
    public let left, right: Double?
    public let scores: [Double]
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
        var tip = focus.advice
        if focus == .rhythm {
            let line = DebriefCueRouter.Line(id:"rhythm",mode:"lift",stage:"debrief",trigger:"rhythm_focus",text:tip,speech:"stationary_only")
            if let data = try? JSONEncoder().encode([line]), var router = try? DebriefCueRouter(data:data) {
                tip = router.reserve(runID:String(iq),mode:"lift",selection:.feedback(.rhythmSpread,.improveFocus))?.text ?? tip
            }
        }
        return ["Ski IQ \(iq). \(trend)", "Your strongest area was \(SkillAxis.allCases[high].rawValue).",
                "\(focus.rawValue) scored \(Int(low.rounded())) out of a hundred. \(tip)",
                "Try \(focus.drill.rawValue) next? Tap to accept."]
    }
    public static func answer(_ phrase: String, review: Self?, temperatures: [Int]) -> String? {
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
        if has("train","next","näch") { return review.parts.suffix(2).joined(separator:" ") }
        return review.parts.prefix(3).joined(separator:" ")
    }
}
