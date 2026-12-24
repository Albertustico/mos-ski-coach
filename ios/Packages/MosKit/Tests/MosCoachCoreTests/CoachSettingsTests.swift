import MosFusion
import XCTest
@testable import MosCoachCore

final class CoachSettingsTests: XCTestCase {
    private func roundTrip(_ s: CoachSettings) throws -> CoachSettings {
        // the same way the user defaults keep it
        let data = try PropertyListSerialization.data(fromPropertyList: s.stored, format: .binary, options: 0)
        return CoachSettings(stored: try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    func testNothingSavedGivesTheDefaults() throws {
        XCTAssertEqual(CoachSettings(stored: nil), CoachSettings())
        XCTAssertEqual(CoachSettings(stored: [:]), CoachSettings())
        XCTAssertEqual(try roundTrip(CoachSettings()), CoachSettings())
    }

    func testEveryValueSurvives() throws {
        var s = CoachSettings()
        s.mode = .pro; s.discipline = .short; s.card = .card(.grip, .short); s.skillLevel = 17; s.liveChoice = [.active: false, .flow: true]; s.exercise = .tracks; s.axis = .rotary; s.focusMetric = .early
        s.metric = .parallel; s.targetStyle = .fixed; s.fixedGoal = 95
        s.monitorIQ = true; s.liveAudio = true; s.streakSpeech = false; s.rewardSounds = false; s.scoreOnly = true; s.liftOnly = true
        s.reportIQ = false; s.reportFocus = true; s.reportTerrain = true; s.reportAchievements = true; s.reportAngles = true; s.reportSpeed = true; s.focusOnly = true
        XCTAssertEqual(try roundTrip(s), s)
        for mode in SkiMode.allCases {
            var m = CoachSettings(); m.mode = mode
            XCTAssertEqual(try roundTrip(m).mode, mode)
        }
    }

    func testInvalidValuesFallBackOneByOne() {
        let s = CoachSettings(stored: ["mode": "Removed mode", "metric": 7, "skillLevel": 99, "fixedGoal": -3.0, "axis": "none", "reportSpeed": "yes",
                                       "discipline": Discipline.moguls.rawValue, "liftOnly": true, "future": [1, 2]])
        var expected = CoachSettings()
        expected.discipline = .moguls; expected.liftOnly = true
        XCTAssertEqual(s, expected)
        XCTAssertEqual(CoachSettings(stored: ["metric": Metric.parallel.rawValue, "fixedGoal": 101.0]).fixedGoal, 40)
        XCTAssertEqual(CoachSettings(stored: ["fixedGoal": Double.nan]).fixedGoal, 40)
    }

    func testRemovedTargetsFallBackToReadings() {
        for metric in Metric.allCases {
            for style in TargetStyle.allCases {
                let s = CoachSettings(stored: ["mode": SkiMode.monitor.rawValue, "metric": metric.rawValue, "targetStyle": style.rawValue, "fixedGoal": 55.0])
                let allowed = Metric.targets.contains(metric)
                XCTAssertEqual(s.metric, metric, "the reading itself stays")
                XCTAssertEqual(s.targetStyle, allowed ? style : .monitor)
                XCTAssertEqual(s.fixedGoal, allowed ? 55 : 40)
            }
        }
        for skill in [SkiSkill.angle, .force] {
            XCTAssertNil(CoachSettings(stored: ["discipline": Discipline.carving.rawValue, "skill": skill.rawValue]).card)
            XCTAssertNil(CoachSettings(stored: ["card": PathSkill.card(skill, .carving).key]).card)
        }
    }

    func testSkillOfAnOlderVersionAndSilentModes() {
        let old = CoachSettings(stored: ["mode": SkiMode.flow.rawValue, "discipline": Discipline.short.rawValue, "skill": SkiSkill.grip.rawValue])
        XCTAssertEqual(old.card?.title, "Creating more grip")
        XCTAssertNil(CoachSettings(stored: ["card": "Carving.Removed"]).card)
        XCTAssertNil(CoachSettings(stored: ["focusMetric": Metric.angle.rawValue]).focusMetric, "more edge angle is no goal of the coach")
        XCTAssertFalse(CoachSettings(stored: ["mode": SkiMode.track.rawValue, "liveAudio": true]).liveAudio)
    }
}
