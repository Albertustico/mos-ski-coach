import Foundation
import MosFusion

/// What is practised in Train: a card of the path with its level, or one exercise with its own. Only its reading counts.
public enum Practice: Hashable, Sendable {
    case card(PathSkill), drill(Exercise)
    public init(card: PathSkill?, exercise: Exercise) { self = card.map(Practice.card) ?? .drill(exercise) }
    public var title: String {
        switch self {
        case .card(let card): return card.title
        case .drill(let drill): return drill.rawValue
        }
    }
    /// Key in `TrainingDays`.
    public var key: String {
        switch self {
        case .card(let card): return card.key
        case .drill(let drill): return "drill." + drill.rawValue
        }
    }
}

/// The hits of one run for what was practised last in it. Another choice begins again and never takes over a hit.
public struct PracticeRun: Equatable, Sendable {
    /// Turns that began earlier belong to the choice before.
    private var since = -Double.infinity
    public private(set) var practice: Practice?
    public private(set) var turns = 0, hits = 0
    public init() {}
    /// The rider has chosen something else, on the clock of the turns.
    public mutating func choose(at now: Double) { self = Self(); since = now }
    public mutating func newRun() { practice = nil; turns = 0; hits = 0 }
    /// Nothing else was chosen between the two.
    public func sameChoice(as other: PracticeRun) -> Bool { since == other.since }
    /// Whether the whole turn was skied after the choice.
    public func covers(_ turn: TurnMetrics) -> Bool { turn.start >= since }
    /// `hit` nil: the turn did not count.
    public mutating func record(_ practice: Practice, hit: Bool?) {
        guard let hit else { return }
        if practice != self.practice { newRun(); self.practice = practice }
        turns += 1
        if hit { hits += 1 }
    }
    /// For the end of the run. nil: no turn counted.
    public var text: String? {
        practice.map { "\($0.title): \(hits) of \(turns) counted turn\(turns == 1 ? "" : "s") on target." }
    }
}

/// The open windows of the cards, so that a change of card, another mode or a new start of the app loses no counted turn.
/// Stored in "skillTraining.v1". The windows of the exercises are stored on their own, see `LevelWindow`.
public struct SkillWindows: Codable, Equatable, Sendable {
    private var open = [String: SkillTraining]()
    public init() {}
    public mutating func keep(_ training: SkillTraining, for card: PathSkill) { open[card.key] = training }
    /// Goes on with the same level, otherwise it begins with an empty window.
    public func training(_ card: PathSkill, level: Int, finished: Bool) -> SkillTraining {
        let fresh = SkillTraining(level: level, finished: finished)
        guard let kept = open[card.key], kept.level == fresh.level, kept.finished == fresh.finished else { return fresh }
        return kept.resumed
    }
}
