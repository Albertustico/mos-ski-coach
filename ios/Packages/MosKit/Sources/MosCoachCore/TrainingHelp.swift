import Foundation
import MosFusion

/// Why a turn did not count for the level in training. It is neither a hit nor a miss.
public enum TrainingBlocker: Hashable, Codable, Sendable {
    /// The turn was not measured reliably, for example because readings are missing.
    case unreliable
    case styleUnknown
    /// Neither clearly short nor clearly long.
    case mediumTurn
    case otherStyle(Discipline)
    /// The turn was measured, but the value this skill is made of was not.
    case noValue

    public var text: String {
        switch self {
        case .unreliable: return "it was not measured reliably, for example because sensor readings are missing"
        case .styleUnknown: return "its style could not be told"
        case .mediumTurn: return "it was neither clearly short nor clearly long"
        case .otherStyle(let style): return "it was a \(style.rawValue) turn"
        case .noValue: return "the value of this skill could not be measured"
        }
    }

    /// nil: the turn counts.
    public init?(_ turn: TurnMetrics, skill: PathSkill) {
        guard turn.reliable == true, turn.quality != nil else { self = .unreliable; return }
        guard let style = Discipline(turn, chosen: skill.discipline) else {
            self = turn.prediction?.style == .medium ? .mediumTurn : .styleUnknown
            return
        }
        if style != skill.discipline { self = .otherStyle(style); return }
        if skill.measurement(turn) == nil { self = .noValue; return }
        return nil
    }
}

public extension SkillTraining {
    /// What is still missing for this level, and why the last turn did not count.
    func explanation(_ card: PathSkill) -> String {
        guard let target = card.target(level) else { return card.basis }
        if finished { return "All \(Self.top) levels are earned. There is no further level." }
        let value = card.unit == "°" ? String(format: "%.1f°", target) : "\(Int(target.rounded()))\(card.unit)"
        var text = "Level \(level) needs \(Self.needed) hits in your last \(Self.turns) counted turns, with \(card.lowerIsBetter ? "at most" : "at least") \(value). "
        text += "So far \(hitCount) hit\(hitCount == 1 ? "" : "s") in \(hits.count) counted turn\(hits.count == 1 ? "" : "s")."
        if let lastSkip { text += " The last turn did not count: \(lastSkip.text)." }
        if skippedCount > 0 { text += " Not counted in this training: \(skippedCount)." }
        return text
    }
}

public extension Exercise {
    /// Why a turn does not count for this drill. nil: it counts.
    func notCounted(_ turn: TurnMetrics) -> String? {
        guard check(turn, level: 1) == nil else { return nil }
        let reason = turn.reliable == true ? "the value of this drill could not be measured" : TrainingBlocker.unreliable.text
        return "Turn not counted: \(reason)."
    }
}

/// Other words for the same theme, for a tip that was given before or did not help. All of them are texts the app
/// already had. The first one is the advice as it always was.
public extension SkillAxis {
    var advices: [String] {
        switch self {
        case .balance: return [advice, Drill.center.prompt, SkiSkill.balance.tip]
        case .edging: return [advice, TeachingCard.progressiveEdging.steps[1], SkiSkill.dynamic.tip, Drill.early.prompt]
        case .rotary: return [advice, Drill.parallel.prompt, SkiSkill.control.tip]
        case .rhythm: return [advice, SkiSkill.linking.tip, Drill.rhythm.prompt, TeachingCard.shortRhythm.steps[1]]
        }
    }
    func advice(_ variant: Int) -> String { advices[max(0, variant) % advices.count] }

    /// The other tips for the theme of a written recommendation, the next one first. Empty: it is no such tip.
    static func otherAdvices(in text: String) -> [String] {
        for axis in allCases {
            let all = axis.advices
            if let i = all.firstIndex(where: { text.hasSuffix($0) }) { return Array(all[(i + 1)...] + all[..<i]) }
        }
        return []
    }
}

/// Which skills were trained on which day, and what was really earned then. Written while it happens, never rebuilt
/// from runs, so days before this existed stay empty. Stored in "trainingDays.v1".
public struct TrainingDays: Codable, Equatable, Sendable {
    public struct Work: Codable, Equatable, Sendable {
        /// Turns that counted as a hit or a miss.
        public var turns = 0
        /// The highest level completed on that day. nil: none.
        public var earned: Int?
    }
    public struct Entry: Equatable, Identifiable, Sendable {
        public let practice: Practice
        public let turns: Int
        public let earned: Int?
        public var id: String { practice.key }
    }
    private var days = [String: [String: Work]]()
    public init() {}
    /// Call it once for every turn that counted. `earned`: the level this turn completed.
    public mutating func record(_ practice: Practice, earned: Int?, at date: Date, _ zone: TimeZone = .current) {
        if case .card(let card) = practice, !card.leveled { return }
        var work = days[SkiDayBook.key(date, zone)]?[practice.key] ?? Work()
        work.turns += 1
        if let earned { work.earned = max(earned, work.earned ?? 0) }
        days[SkiDayBook.key(date, zone), default: [:]][practice.key] = work
    }
    /// In the order of the training paths, then the exercises.
    public func entries(on date: Date, _ zone: TimeZone = .current) -> [Entry] {
        guard let day = days[SkiDayBook.key(date, zone)] else { return [] }
        return (PathSkill.all.map(Practice.card) + Exercise.allCases.map(Practice.drill))
            .compactMap { item in day[item.key].map { Entry(practice: item, turns: $0.turns, earned: $0.earned) } }
    }
}
