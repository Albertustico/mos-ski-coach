import XCTest
@testable import MosCoachCore
@testable import MosFusion

/// The choices under "When you stop" (matrix 2.5).
final class StopSummaryTests: XCTestCase {
    private func review() -> LiftReview {
        var r = LiftReview(iq: 100, previous: 90, left: 41.4, right: 44.6, scores: [60, 70, 80, 90])
        r.focusReading = "Parallel 80.0%"; r.terrain = "Carving"; r.peakKPH = 54
        r.personalBest = true; r.recordBefore = 95
        r.context = ScoreContext(version: "b", discipline: .carving, conditions: nil)
        return r
    }
    private let debrief = [Cue.speech("score"), Cue.speech("strength")]
    private func options(_ on: Bool, scoreOnly: Bool = false) -> StopSummary {
        StopSummary(scoreOnly: scoreOnly, score: on, focus: on, terrain: on, achievements: on, angles: on, speed: on)
    }

    func testEveryChoiceAddsOrRemovesItsLine() {
        XCTAssertEqual(options(false).cues(review(), debrief: debrief, phase: .stopped), [Cue.speech("strength")])
        XCTAssertEqual(options(true).cues(review(), debrief: debrief, phase: .stopped).compactMap(\.spoken),
                       ["score", "strength", "Parallel 80.0%", "Mostly Carving", "Left 41, right 45 degrees.", "Top speed 54 kilometers per hour."])
        XCTAssertFalse(options(true).recordLines(review()).isEmpty)
        XCTAssertTrue(options(false).recordLines(review()).isEmpty, "Achievements off means no record line")
    }

    func testScoreOnlyAndUnknownValues() {
        let only = options(true, scoreOnly: true).cues(review(), debrief: debrief, phase: .stopped)
        XCTAssertEqual(only.first?.spoken, "\(ScoreName.title) 100")
        XCTAssertTrue(only.contains(.speech("You beat your best for carving by 5.")))
        XCTAssertTrue(options(true, scoreOnly: true).recordLines(review()).isEmpty, "not twice")
        let bare = LiftReview(iq: 80, previous: nil, left: nil, right: 40, scores: [])
        XCTAssertEqual(options(true).cues(bare, debrief: [], phase: .stopped), [])
        XCTAssertTrue(CoachSettings().reportAchievements)
    }
}
