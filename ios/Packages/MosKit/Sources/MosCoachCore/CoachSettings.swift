import Foundation
import MosFusion

/// What the rider has chosen for training and speech, kept between two starts of the app.
/// Every value is read on its own: an unknown or impossible one falls back to its default and does not affect the others.
/// Background music is not part of it, because STOP switches it off on purpose.
public struct CoachSettings: Equatable, Sendable {
    public var mode = SkiMode.flow
    public var discipline = Discipline.carving
    /// The chosen card of the training path. It stays when the mode changes, only the live streak ends.
    public var card: PathSkill?
    public var skillLevel = 1
    public var exercise = Exercise.outside
    /// nil: the coach picks the area.
    public var axis: SkillAxis?
    /// The only metric Active Coach works on. nil: one of the four areas, see `axis`.
    public var focusMetric: Metric?
    public var metric = Metric.angle
    public var targetStyle = TargetStyle.monitor
    public var fixedGoal = 40.0
    public var monitorIQ = false
    public var liveAudio = false
    /// What the rider has switched on or off by hand, per mode.
    public var liveChoice = [SkiMode: Bool]()
    public var streakSpeech = true
    public var rewardSounds = true
    public var scoreOnly = false
    public var liftOnly = false
    public var reportIQ = true
    public var reportFocus = false
    public var reportTerrain = false
    public var reportAchievements = true
    public var reportAngles = false
    public var reportSpeed = false
    /// Focus mode, see `ScoreCurtain`.
    public var focusOnly = false

    public init() {}

    /// The older skill behind the card.
    public var skill: SkiSkill? { card?.skill }

    /// Sound during the run in this mode: what the rider chose there, otherwise the default of the mode.
    /// It is a separate decision from muting: nothing here ever lifts that.
    public func live(in mode: SkiMode) -> Bool {
        switch mode {
        case .track, .restart: return false     // these two never speak by themselves during a run
        case .flow: return liveChoice[mode] ?? false
        default: return liveChoice[mode] ?? true
        }
    }
    /// Another mode. Focus, card, level and exercise stay.
    public mutating func enter(_ next: SkiMode) {
        mode = next
        liveAudio = live(in: next)
    }

    private static let switches: [(String, WritableKeyPath<CoachSettings, Bool>)] = [
        ("monitorIQ", \.monitorIQ), ("liveAudio", \.liveAudio), ("streakSpeech", \.streakSpeech), ("rewardSounds", \.rewardSounds),
        ("scoreOnly", \.scoreOnly), ("liftOnly", \.liftOnly), ("reportIQ", \.reportIQ), ("reportFocus", \.reportFocus),
        ("reportTerrain", \.reportTerrain), ("reportAchievements", \.reportAchievements), ("reportAngles", \.reportAngles),
        ("reportSpeed", \.reportSpeed), ("focusOnly", \.focusOnly)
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
        focusMetric = option("focusMetric").flatMap { Metric.focusable.contains($0) ? $0 : nil }
        metric = choice("metric", metric)
        // a target for something that is only shown, for example edge angle, falls back to plain readings
        let targeted = Metric.targets.contains(metric)
        targetStyle = targeted ? choice("targetStyle", targetStyle) : .monitor
        if let key = stored["card"] as? String { card = PathSkill(key: key) }
        else if let old: SkiSkill = option("skill") { card = .card(old, discipline) }       // saved before the path existed
        if card?.leveled == false { card = nil }
        if let level = stored["skillLevel"] as? Int, (1...30).contains(level) { skillLevel = level }
        if let goal = stored["fixedGoal"] as? Double, targeted, goal >= 1, goal <= 100 { fixedGoal = goal }
        for (key, path) in Self.switches { if let on = stored[key] as? Bool { self[keyPath: path] = on } }
        for (key, on) in stored["liveChoice"] as? [String: Bool] ?? [:] { if let mode = SkiMode(rawValue: key) { liveChoice[mode] = on } }
        // these two modes never speak by themselves during a run
        if mode == .track || mode == .restart { liveAudio = false }
    }

    /// Only property list types.
    public var stored: [String: Any] {
        var out: [String: Any] = ["mode": mode.rawValue, "discipline": discipline.rawValue, "skillLevel": skillLevel, "exercise": exercise.rawValue,
                                  "metric": metric.rawValue, "targetStyle": targetStyle.rawValue, "fixedGoal": fixedGoal]
        out["card"] = card?.key
        if !liveChoice.isEmpty { out["liveChoice"] = Dictionary(uniqueKeysWithValues: liveChoice.map { ($0.key.rawValue, $0.value) }) }
        out["axis"] = axis?.rawValue
        out["focusMetric"] = focusMetric?.rawValue
        for (key, path) in Self.switches { out[key] = self[keyPath: path] }
        return out
    }
}
