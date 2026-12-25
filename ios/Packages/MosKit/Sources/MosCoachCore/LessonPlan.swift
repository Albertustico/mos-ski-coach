import Foundation
import MosFusion

/// What a lesson page shows for one skill of the path, decided in one place so that it can be tested without the view.
public struct LessonPlan: Equatable, Sendable {
    public let skill: PathSkill
    /// The drill of this skill first, then the others of the same discipline, each once.
    public let drills: [Exercise]
    /// The earned level, else the estimate from the segments. nil without either.
    public let level: Int?
    /// Whether `level` was earned in training.
    public let earned: Bool
    /// The level behind the arrow. nil for a skill without levels and after the last one.
    public let nextLevel: Int?
    /// The level that "Train now" starts.
    public let trainLevel: Int
    /// Text under the badges. nil for a skill without levels.
    public let note: String?
    public var button: String { skill.leveled ? "TRAIN NOW" : "PRACTICE NOW" }

    public init(_ skill: PathSkill, levels: SkillLevels, report: SkillReport,
                current: String = AltoScore.currentVersion, timeZone: TimeZone = .current) {
        self.skill = skill
        var list = [skill.exercise]
        for e in skill.discipline.cards.map(\.exercise) where !list.contains(e) { list.append(e) }
        drills = list
        level = skill.leveled ? levels.earned(skill) ?? levels.estimate(skill, report) : nil
        earned = levels.earned(skill) != nil
        let done = levels.completed(skill)
        trainLevel = levels.next(skill, report) ?? 1
        nextLevel = skill.leveled && !done ? trainLevel : nil
        if !skill.leveled {
            note = nil
        } else if done {
            note = "All \(SkillTraining.top) levels earned. Free practice from here."
        } else {
            note = Self.levelNote(skill, levels: levels, report: report, current: current, timeZone: timeZone)
        }
    }

    /// Says which level was earned in training and which one is only estimated from segments.
    static func levelNote(_ skill: PathSkill, levels: SkillLevels, report: SkillReport, current: String, timeZone: TimeZone) -> String {
        let estimate = levels.estimate(skill, report)
        if let history = levels.history(skill, current: current, timeZone: timeZone) {
            return history + (estimate.map { "\nEstimate from your recent segments: level \($0)." } ?? "")
        }
        if let estimate { return "Estimated from your segments: level \(estimate). Not earned yet." }
        if report.included == 0 { return "No level yet. It needs a segment of three turns in a row in this style, measured with both boot sensors." }
        let support = report.support(skill)
        if support >= SkillReport.neededSupport { return "No level yet. Your value is below level 1." }
        return "No estimate yet: \(support) of your best \(report.included) segments have this value, \(SkillReport.neededSupport) are needed."
    }
}
