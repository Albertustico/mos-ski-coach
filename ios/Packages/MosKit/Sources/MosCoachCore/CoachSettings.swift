import Foundation
import MosFusion

/// What the rider has chosen for training and speech, kept between two starts of the app.
/// Every value is read on its own: an unknown or impossible one falls back to its default and does not affect the others.
/// Background music is not part of it, because STOP switches it off on purpose.
public struct CoachSettings: Equatable, Sendable {
    public var mode = SkiMode.flow
    public var discipline = Discipline.carving
    public var skill: SkiSkill?
    public var skillLevel = 1
    public var exercise = Exercise.outside
    /// nil: the coach picks the area.
    public var axis: SkillAxis?
    public var metric = Metric.angle
    public var targetStyle = TargetStyle.monitor
    public var fixedGoal = 40.0
    public var monitorIQ = false
    public var liveAudio = false
    public var streakSpeech = true
    public var rewardSounds = true
    public var scoreOnly = false
    public var liftOnly = false
    public var reportIQ = true
    public var reportFocus = false
    public var reportTerrain = false
    public var reportAchievements = false
    public var reportAngles = false
    public var reportSpeed = false

    public init() {}

    private static let switches: [(String, WritableKeyPath<CoachSettings, Bool>)] = [
        ("monitorIQ", \.monitorIQ), ("liveAudio", \.liveAudio), ("streakSpeech", \.streakSpeech), ("rewardSounds", \.rewardSounds),
        ("scoreOnly", \.scoreOnly), ("liftOnly", \.liftOnly), ("reportIQ", \.reportIQ), ("reportFocus", \.reportFocus),
        ("reportTerrain", \.reportTerrain), ("reportAchievements", \.reportAchievements), ("reportAngles", \.reportAngles),
        ("reportSpeed", \.reportSpeed)
    ]

    /// From the dictionary in the user defaults, nil if nothing was saved yet.
    public init(stored: [String: Any]?) {
        guard let stored else { return }
        func choice<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String { option(key) ?? fallback }
        func option<T: RawRepresentable>(_ key: String) -> T? where T.RawValue == String { (stored[key] as? String).flatMap(T.init) }
        mode = choice("mode", mode)
        discipline = choice("discipline", discipline)
        exercise = choice("exercise", exercise)
        axis = option("axis")
        metric = choice("metric", metric)
        targetStyle = choice("targetStyle", targetStyle)
        // a skill belongs to the training mode only
        if mode == .pro { skill = option("skill") }
        if let level = stored["skillLevel"] as? Int, (1...30).contains(level) { skillLevel = level }
        if let goal = stored["fixedGoal"] as? Double, goal >= 1, goal <= (metric == .angle ? 90 : 100) { fixedGoal = goal }
        for (key, path) in Self.switches { if let on = stored[key] as? Bool { self[keyPath: path] = on } }
        // these two modes never speak by themselves during a run
        if mode == .track || mode == .restart { liveAudio = false }
    }

    /// Only property list types.
    public var stored: [String: Any] {
        var out: [String: Any] = ["mode": mode.rawValue, "discipline": discipline.rawValue, "skillLevel": skillLevel, "exercise": exercise.rawValue,
                                  "metric": metric.rawValue, "targetStyle": targetStyle.rawValue, "fixedGoal": fixedGoal]
        out["skill"] = skill?.rawValue
        out["axis"] = axis?.rawValue
        for (key, path) in Self.switches { out[key] = self[keyPath: path] }
        return out
    }
}
