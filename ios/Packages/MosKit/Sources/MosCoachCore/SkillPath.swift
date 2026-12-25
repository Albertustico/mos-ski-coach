import Foundation
import MosFusion

/// One card of the training path of a style. Carv's titles in Carv's order (R15 DISCIPLINE_CATALOG), but with a level
/// only where two boot sensors really measure something that belongs to it. All other cards are drills without a level.
public struct PathSkill: Hashable, Identifiable, Sendable {
    public enum Source: Hashable, Sendable { case skill(SkiSkill), metric(Metric), none }
    public let discipline: Discipline
    public let title: String
    public let source: Source
    public let exercise: Exercise
    public let tip: String
    /// What the level is made of, or what cannot be measured. Belongs next to the level or in its place.
    public let basis: String

    fileprivate init(_ discipline: Discipline, _ title: String, _ source: Source, _ exercise: Exercise, _ tip: String, _ basis: String) {
        self.discipline = discipline; self.title = title; self.source = source
        self.exercise = exercise; self.tip = tip; self.basis = basis
    }
    /// A skill that existed before the path, under its own name.
    public init(_ skill: SkiSkill, _ discipline: Discipline) {
        self.init(discipline, skill.rawValue, .skill(skill), skill.exercise, skill.tip, skill.basis)
    }
    /// Key in "skillLevels.v1". The older skills keep the key they were earned under, whatever the card is called.
    public var key: String {
        if case .skill(let s) = source { return discipline.rawValue + "." + s.rawValue }
        return discipline.rawValue + "." + title
    }
    public var id: String { key }
    public var measured: Bool { source != .none }
    /// Only these cards have levels and targets. Edge angle and G-force are measured, but more of them is no goal.
    public var leveled: Bool { measured && rewardable }
    /// The older skill behind the card, if there is one.
    public var skill: SkiSkill? { if case .skill(let s) = source { return s } else { return nil } }
    public var unit: String {
        switch source {
        case .skill(let s): return s.unit
        case .metric(let m): return m.unit
        case .none: return ""
        }
    }
    /// The per-turn chart that is closest to the skill.
    public var chart: Metric? {
        switch source {
        case .metric(let m): return m
        case .none: return nil
        case .skill(let s):
            switch s {
            case .parallel, .control: return .parallel
            case .balance: return .centered
            case .absorption: return .stability
            case .grip: return .early
            case .dynamic, .angle, .force: return .angle
            case .linking: return .rhythm
            }
        }
    }
    public var lowerIsBetter: Bool { if case .metric(let m) = source { return m.lowerIsBetter } else { return false } }

    public func measurement(_ t: TurnMetrics) -> Double? {
        let value: Double?
        switch source {
        case .skill(let s): value = s.measurement(t)
        case .metric(let m): value = m.reading(t)
        case .none: value = nil
        }
        return value.flatMap { $0.isFinite ? $0 : nil }
    }
    /// nil for a card without levels.
    public func target(_ level: Int) -> Double? {
        switch source {
        case .none: return nil
        case .skill(let s): return s.target(level)
        case .metric(let m):
            let factor = Double(min(30, max(1, level)) - 1) / 29
            return m == .sync ? 15 - 12*factor : 25 + 70*factor
        }
    }
    public func reaches(_ value: Double, level: Int) -> Bool {
        target(level).map { lowerIsBetter ? value <= $0 : value >= $0 } ?? false
    }
    /// nil without a reading or for a card without levels, 0 below level 1.
    public func level(_ value: Double?) -> Int? {
        guard leveled, let value, value.isFinite else { return nil }
        return (1...30).last { reaches(value, level: $0) } ?? 0
    }
}

extension SkiSkill {
    var basis: String {
        switch self {
        case .parallel: return "Measured: how alike the two boots turn and tip. The angle between your skis is not measured."
        case .balance: return "Measured: the fore and aft tilt of the boots. Not your body position."
        case .absorption: return "Estimated from how steady the boots stay fore and aft. The bend of your knees is not measured."
        case .control: return "Estimated from how both boots turn and tip together. Skidding itself is not measured."
        case .grip: return "Measured: how early the boot reaches its edge angle. Grip on the snow is not measured."
        case .dynamic: return "Estimated from how the edge angle builds up at the boots."
        case .linking: return "Measured: how evenly your turns follow each other."
        case .angle: return "Measured: the tilt of the boot, not of the ski on the snow. Shown without a level, because more angle is no goal."
        case .force: return "Measured: the peak acceleration at the boots. Not pressure. Shown without a level, because more force is no goal."
        }
    }
}

public extension Discipline {
    /// The documented cards of this style in their order.
    var path: [PathSkill] {
        func own(_ title: String, _ skill: SkiSkill, _ tip: String? = nil) -> PathSkill {
            PathSkill(self, title, .skill(skill), skill.exercise, tip ?? skill.tip, skill.basis)
        }
        switch self {
        case .parallel: return [
            PathSkill(self, "Making your snowplow smaller", .none, .steps,
                      "On an easy slope, let the tails come a little closer together with every turn.",
                      "Drill without a level. The boots show that there is a wedge, not how wide it is."),
            PathSkill(.parallel, self),
            PathSkill(self, "Making smoother turns", .metric(.shape), .outside,
                      "Tip onto the edge once and let it go once. Avoid corrections in the middle of the turn.",
                      "Measured: how much the edge angle goes back and forth within one turn."),
            PathSkill(self, "Refining your parallel turns", .metric(.similarity), .tracks,
                      "Tip both boots by the same amount from the start of the turn to its end.",
                      "Measured: how similar the edge angles of the two boots are.")]
        case .carving: return skills.map { PathSkill($0, self) }
        case .short: return [
            PathSkill(self, "Tightening your turns", .none, .pivot,
                      "On an easy slope, finish each turn before you start the next one.",
                      "Drill without a level. The size of a turn is not measured."),
            PathSkill(self, "Steering with your legs", .none, .pivot,
                      "Turn your legs under a quiet upper body.",
                      "Drill without a level. Boot sensors do not see your hips or shoulders."),
            own("Creating more grip", .grip),
            PathSkill(self, "Keeping your skis in sync", .metric(.sync), .leapers,
                      "Roll both boots onto the new edge at the same moment.",
                      "Measured: the difference between the edge angles of the two boots over the whole turn."),
            PathSkill(self, "Rebounding between turns", .none, .leapers,
                      "Let your legs soften and come back under you between two turns.",
                      "Drill without a level. The energy between two turns is not measured."),
            PathSkill(self, "Taking on steeper terrain", .none, .steps,
                      "Stay on slopes you ski in control. Keep the same calm rhythm there.",
                      "Drill without a level. A steeper slope is never a target of this app.")]
        case .moguls: return [
            own("Linking moguls together", .linking), own("Staying in control", .control), own("Absorbing moguls", .absorption),
            PathSkill(self, "Picking a narrow line", .none, .steps,
                      "Look two moguls ahead and pick a line you can stop on at any time.",
                      "Drill without a level. The width of your line is not measured.")]
        case .powder: return [
            own("Creating stability", .balance),
            PathSkill(self, "Floating in deep snow", .none, .steps,
                      "Stand evenly on both feet and keep a calm, round rhythm.",
                      "Drill without a level. How deep the skis sink is not measured."),
            PathSkill(self, "Taking the right line", .none, .steps,
                      "Choose open terrain and look for the next safe place to stop.",
                      "Drill without a level. The app does not know which line is safe.")]
        }
    }
    /// Own skills that have no counterpart in the documented path. Their levels stay available.
    /// The documented cards of the style and then the own skills that have no counterpart there.
    public var cards: [PathSkill] { path + extras }
    var extras: [PathSkill] {
        let shown = Set(path.compactMap(\.skill))
        return skills.filter { !shown.contains($0) }.map { PathSkill($0, self) }
    }
}

/// When the highest earned level of a card was reached. Stored in "skillLevelRecords.v1".
public struct LevelRecord: Codable, Equatable, Sendable {
    public let date: Date
    /// The score version of that day. The values behind a level can change with it, the level stays.
    public let scoreVersion: String
    public init(date: Date, scoreVersion: String) { self.date = date; self.scoreVersion = scoreVersion }
}

/// The levels of "skillLevels.v1". A level that was earned is never lowered.
public struct SkillLevels: Equatable, Sendable {
    public private(set) var saved: [String: Int]
    /// Missing for a level that was earned before records were kept.
    public private(set) var records: [String: LevelRecord]
    public init(_ saved: [String: Int] = [:], records: [String: LevelRecord] = [:]) { self.saved = saved; self.records = records }

    /// The earned level with its day, apart from any estimate. nil: nothing earned.
    public func history(_ skill: PathSkill, current: String = AltoScore.currentVersion, timeZone: TimeZone = .current) -> String? {
        guard let level = earned(skill) else { return nil }
        guard let record = records[skill.key] else { return "Earned in training: level \(level), date not recorded." }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = timeZone
        format.dateFormat = "d MMM yyyy"
        let day = format.string(from: record.date)
        return "Earned in training: level \(level) on \(day)" + (record.scoreVersion == current ? "." : ", under earlier scoring. It stays.")
    }

    /// Reached in training, 16 of 20 turns. nil: not yet.
    public func earned(_ skill: PathSkill) -> Int? { skill.leveled ? saved[skill.key].map { min(SkillTraining.top, $0) } : nil }
    /// What the best segments suggest. Never an earned level. nil: no reading, or too few segments have one.
    public func estimate(_ skill: PathSkill, _ report: SkillReport) -> Int? {
        report.support(skill) >= SkillReport.neededSupport ? skill.level(report.average(skill)) : nil
    }
    /// All 30 levels were earned. After that there is only free practice.
    public func completed(_ skill: PathSkill) -> Bool { earned(skill) == SkillTraining.top }
    /// The level the next training starts with. nil: this card has no levels.
    public func next(_ skill: PathSkill, _ report: SkillReport) -> Int? {
        guard skill.leveled else { return nil }
        return min(SkillTraining.top, max(earned(skill) ?? 0, estimate(skill, report) ?? 0) + 1)
    }
    /// The higher of the earned level and the level of the season average. nil: nothing known, or no level for this card.
    /// It mixes both, so do not call it earned. Prefer `earned` and `estimate`.
    public func level(_ skill: PathSkill, average: Double?) -> Int? {
        guard skill.leveled else { return nil }
        return [saved[skill.key], skill.level(average)].compactMap { $0 }.max()
    }
    public mutating func earn(_ level: Int, _ skill: PathSkill, at date: Date = Date(), scoreVersion: String = AltoScore.currentVersion) {
        guard skill.leveled else { return }
        let level = min(SkillTraining.top, max(1, level))
        // a level that is reached again keeps its first day
        guard level > saved[skill.key] ?? 0 else { return }
        saved[skill.key] = level
        records[skill.key] = LevelRecord(date: date, scoreVersion: scoreVersion)
    }
}

/// Training of one level: 16 hits in the last 20 counted turns. A turn of another style or without a reliable
/// reading does not count, neither as a hit nor as a miss. The window may span several runs: it is no streak,
/// see `TurnStreak`.
public struct SkillTraining: Codable, Equatable, Sendable {
    public static let turns = 20, needed = 16, top = 30
    public private(set) var level: Int
    public private(set) var hits = [Bool]()
    /// Level 30 is done. The hits are still counted, but nothing more can be earned.
    public private(set) var finished: Bool
    /// Why the last turn did not count. nil: it counted, or there was none yet.
    public private(set) var lastSkip: TrainingBlocker?
    public private(set) var skippedCount = 0
    public var hitCount: Int { hits.filter { $0 }.count }
    /// `finished`: `SkillLevels.completed`, it only matters at the last level.
    public init(level: Int = 1, finished: Bool = false) {
        self.level = min(Self.top, max(1, level))
        self.finished = finished && self.level == Self.top
    }

    /// The same window, without the notes about turns that did not count.
    var resumed: Self {
        var next = self
        next.lastSkip = nil
        next.skippedCount = 0
        return next
    }

    public struct Result: Equatable, Sendable {
        public let hit: Bool
        /// The level that was completed with this turn.
        public let earned: Int?
    }
    /// nil: the turn does not count.
    public mutating func record(_ turn: TurnMetrics, skill: PathSkill) -> Result? {
        if let blocker = TrainingBlocker(turn, skill: skill) { skip(blocker); return nil }
        guard let value = skill.measurement(turn) else { return nil }
        lastSkip = nil
        let hit = skill.reaches(value, level: level)
        return Result(hit: hit, earned: record(hit))
    }
    public mutating func skip(_ blocker: TrainingBlocker) {
        lastSkip = blocker
        skippedCount += 1
    }
    /// Returns the completed level, the last one only once.
    public mutating func record(_ hit: Bool) -> Int? {
        hits = Array((hits + [hit]).suffix(Self.turns))
        guard !finished, hits.count == Self.turns, hitCount >= Self.needed else { return nil }
        let done = level
        if level == Self.top { finished = true } else { level += 1 }
        hits = []
        return done
    }
}

public extension PathSkill {
    /// Every card of every style, also the older ones without a place in the path.
    static let all: [PathSkill] = Discipline.allCases.flatMap { $0.path + $0.extras }
    init?(key: String) {
        guard let card = Self.all.first(where: { $0.key == key }) else { return nil }
        self = card
    }
    /// The card behind an older skill, under the title of the path if there is one.
    static func card(_ skill: SkiSkill, _ discipline: Discipline) -> PathSkill {
        all.first { $0.discipline == discipline && $0.skill == skill } ?? PathSkill(skill, discipline)
    }
}
