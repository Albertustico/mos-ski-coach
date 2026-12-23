import Foundation
import MosFusion

/// Under which conditions hits belong to one streak. Anything that differs starts a new one.
public struct StreakScope: Equatable, Sendable {
    public let run: Int
    /// Kind of turns: the style of the chosen card, or `TrainingContext.version`.
    public let context: String
    /// What is practised, for example "active.Edge Similarity" or the key of a `PathSkill`.
    public let goal: String
    /// Version of the target (`ActiveCoach.version`, `FocusTarget.version`) or the level.
    public let version: Int
    public init(run: Int, context: String, goal: String, version: Int) {
        self.run = run; self.context = context; self.goal = goal; self.version = version
    }
}

/// Confirmed hits in a row, for the rewards at 5 and 10. It has nothing to do with the level rule 16 of 20, whose
/// window (`SkillTraining.hits`) goes on over misses, gaps and several runs.
public struct TurnStreak: Sendable {
    public private(set) var count = 0
    public private(set) var scope: StreakScope?
    private var lastEnd: Double?
    /// Seconds two turns may overlap because of rounding.
    static let overlap = 0.05
    public init() {}

    /// Unclear or unreliable turn, a gap, a pause, another mode. The turns counted so far stay used up.
    public mutating func interrupt() { count = 0 }
    /// A new time base: old times can no longer be compared with new ones.
    public mutating func newClock() { self = Self() }

    /// The streak including this turn. nil: the turn was already counted or arrived late, and nothing has changed.
    /// `hit` nil: unclear. It must have been judged by the target that was valid before the turn.
    public mutating func record(_ turn: TurnMetrics, hit: Bool?, scope: StreakScope) -> Int? {
        guard turn.start.isFinite, turn.duration.isFinite, turn.duration > 0 else { interrupt(); return 0 }
        if let lastEnd {
            guard turn.end > lastEnd + Self.overlap, turn.start >= lastEnd - Self.overlap else { return nil }
            if turn.start - lastEnd > SkillSegment.longestGap { count = 0 }
        }
        lastEnd = turn.end
        if scope != self.scope { count = 0; self.scope = scope }
        count = turn.reliable == true && hit == true ? count + 1 : 0
        return count
    }
}

/// Which kind of turns is being skied. A single turn of another kind does not change the target yet, three in a row do.
public struct TrainingContext: Sendable {
    public enum Change: Equatable, Sendable {
        case same
        /// Unknown style, or not yet sure that it changed: the turn does not count.
        case unclear
        /// Another style: baseline and target have to start again with this turn.
        case changed
    }
    public static let needed = 3
    public private(set) var style: TurnStyle?
    /// Changes with the style. A streak belongs to one version.
    public private(set) var version = 0
    private var next: TurnStyle?
    private var seen = 0
    public init() {}
    /// `turn`: a medium turn fits short and long ones, because it lies between them.
    public mutating func observe(_ turn: TurnMetrics) -> Change { observe(turn.reliable == true ? turn.prediction?.style : nil) }
    mutating func observe(_ new: TurnStyle?) -> Change {
        guard let new else { next = nil; seen = 0; return .unclear }
        guard let style else { style = new; return .same }
        if new == style || (new == .medium && style != .skidded) { next = nil; seen = 0; return .same }
        if style == .medium && new != .skidded { self.style = new; next = nil; seen = 0; return .same }
        seen = new == next ? seen + 1 : 1
        next = new
        guard seen >= Self.needed else { return .unclear }
        self.style = new
        version += 1
        next = nil; seen = 0
        return .changed
    }
}

/// The tones for confirmed hits. The recordings are private and not part of the repository.
public enum RewardTone: String, CaseIterable, Sendable {
    case hit = "reward_hit", five = "reward_streak_5", ten = "reward_streak_10"

    /// Moritz chose the tone for a hit himself. The two others are candidates nobody has listened to yet, so they stay
    /// silent. Set them to true only after Moritz has approved them.
    public var approved: Bool { self == .hit }
    /// The tone that may really be played: without approval the normal one.
    public var audible: Self { approved ? self : .hit }

    static func after(_ streak: Int) -> Self { streak == 5 ? .five : streak == 10 ? .ten : .hit }
}

/// The one reaction to a hit during the descent. There is no sound for a miss.
public enum TurnReward: Equatable, Sendable {
    case tone(RewardTone)
    /// "20 in a row." From 20 on, every tenth hit, in place of the tone.
    case spoken(Int)

    /// `streak`: result of `TurnStreak.record`. nil: nothing to say, also for a turn that was already counted.
    public static func after(streak: Int?, sounds: Bool, speech: Bool) -> Self? {
        guard let streak, streak > 0 else { return nil }
        if speech, streak >= 20, streak.isMultiple(of: 10) { return .spoken(streak) }
        return sounds ? .tone(.after(streak)) : nil
    }
}

public extension Metric {
    /// More edge angle, force, load share or rotation, or faster turns, must never be rewarded with a tone or a streak.
    var rewardable: Bool { Metric.focusable.contains(self) || self == .centered }
    /// Largest target that makes sense in the unit of the metric.
    var targetLimit: Double {
        switch unit {
        case "%": return 100
        case "°": return 90
        default: return .greatestFiniteMagnitude
        }
    }
}

public extension PathSkill {
    /// Same rule for the skills. Levels for edge angle and force can still be shown, but nothing sounds for them.
    var rewardable: Bool {
        switch source {
        case .skill(let s): return s != .angle && s != .force
        case .metric(let m): return m.rewardable
        case .none: return false
        }
    }
}
