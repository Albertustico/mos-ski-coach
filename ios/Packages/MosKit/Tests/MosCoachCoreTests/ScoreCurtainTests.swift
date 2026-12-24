import XCTest
@testable import MosCoachCore
@testable import MosFusion

/// Focus mode: no score, best value or trophy before the recording has ended.
final class ScoreCurtainTests: XCTestCase {
    private func review() -> LiftReview {
        var r = LiftReview(iq: 137, previous: 129, left: 41, right: 44, scores: [61, 72, 83, 94])
        r.context = ScoreContext(version: "b", discipline: .carving, conditions: nil)
        r.personalBest = true; r.recordBefore = 131
        return r
    }
    private func assertNoScore(_ text: String, line: UInt = #line) {
        for word in [ScoreName.title, "137", "129", "131", "61", "72", "83", "94", "out of a hundred", "points", "best for"] {
            XCTAssertFalse(text.contains(word), "\(word) in: \(text)", line: line)
        }
    }

    func testWhenItHides() {
        func curtain(_ on: Bool, _ recording: Bool, _ closing: Bool) -> ScoreCurtain { .init(on: on, recording: recording, closing: closing) }
        XCTAssertFalse(CoachSettings().focusOnly, "off unless the rider wants it")
        for recording in [true, false] {
            for closing in [true, false] {
                XCTAssertFalse(curtain(false, recording, closing).hides)
                XCTAssertFalse(curtain(false, recording, closing).silences)
            }
        }
        XCTAssertTrue(curtain(true, true, false).hides)
        XCTAssertTrue(curtain(true, true, false).silences)
        XCTAssertFalse(curtain(true, false, true).hides, "to be seen after STOP")
        XCTAssertTrue(curtain(true, false, true).silences, "but the last run is not announced")
        XCTAssertFalse(curtain(true, false, false).silences)
    }

    func testItOnlyGoesOffAtRest() {
        for phase in [VoicePhase.ride, .uncertain] {
            XCTAssertFalse(ScoreCurtain.maySwitch(on: false, recording: true, paused: false, phase: phase))
            XCTAssertTrue(ScoreCurtain.maySwitch(on: false, recording: true, paused: true, phase: phase))
            XCTAssertTrue(ScoreCurtain.maySwitch(on: false, recording: false, paused: false, phase: phase))
            XCTAssertTrue(ScoreCurtain.maySwitch(on: true, recording: true, paused: false, phase: phase))
        }
        for phase in [VoicePhase.stopped, .lift] {
            XCTAssertTrue(ScoreCurtain.maySwitch(on: false, recording: true, paused: false, phase: phase))
        }
    }

    func testTheReviewKeepsItsAdvice() {
        let r = review()
        XCTAssertEqual(r.partsWithoutScore.count, 3)
        r.partsWithoutScore.forEach { assertNoScore($0) }
        XCTAssertTrue(r.partsWithoutScore[1].contains(r.focus!.advice))
        var again = r
        again.variant = 1
        XCTAssertNotEqual(again.partsWithoutScore[1], r.partsWithoutScore[1], "the other wording is kept")
        XCTAssertTrue(again.parts[2].hasSuffix(r.focus!.advice(1)) && again.partsWithoutScore[1].hasSuffix(r.focus!.advice(1)))
        XCTAssertEqual(LiftReview(iq: 80, previous: nil, left: nil, right: nil, scores: []).partsWithoutScore, [])
    }

    func testNothingSpokenAfterARun() {
        var open = LiftBuilder(), hidden = LiftBuilder()
        let all = open.build(review(), runID: "a", stopped: true, enabled: true)
        let cues = hidden.build(review(), runID: "a", stopped: true, enabled: true, hidingScore: true)
        XCTAssertEqual(all.count, 3)
        XCTAssertEqual(cues.count, 2)
        cues.compactMap(\.spoken).forEach { assertNoScore($0) }
        var moving = LiftBuilder()
        XCTAssertEqual(moving.build(review(), runID: "a", stopped: false, enabled: true, hidingScore: true), [], "it unlocks nothing")
        XCTAssertEqual(moving.build(review(), runID: "a", stopped: true, enabled: false, hidingScore: true), [])

        let full = StopSummary(scoreOnly: false, score: true, focus: false, terrain: false, achievements: true, angles: false, speed: false)
        XCTAssertEqual(full.cues(review(), debrief: cues, phase: .stopped, hidingScore: true), cues)
        XCTAssertEqual(full.recordLines(review(), hidingScore: true), [])
        XCTAssertFalse(full.recordLines(review()).isEmpty)
        let quiet = StopSummary(scoreOnly: false, score: false, focus: false, terrain: false, achievements: false, angles: false, speed: false)
        XCTAssertEqual(quiet.cues(review(), debrief: cues, phase: .stopped, hidingScore: true), cues, "the score line is not dropped twice")
        let only = StopSummary(scoreOnly: true, score: true, focus: false, terrain: false, achievements: true, angles: false, speed: false)
        XCTAssertEqual(only.cues(review(), debrief: [], phase: .stopped, hidingScore: true), [])
    }

    func testAnswers() {
        for question in ["why is it lower", "what next", "how was my run"] {
            let text = LiftReview.answer(question, review: review(), temperatures: [], hidingScore: true)
            XCTAssertNotNil(text)
            if let text, text != ScoreCurtain.answer { assertNoScore(text) }
        }
        XCTAssertEqual(LiftReview.answer("why is it lower", review: review(), temperatures: [], hidingScore: true), ScoreCurtain.answer)
        XCTAssertTrue(LiftReview.answer("how was my run", review: review(), temperatures: [])!.contains("137"))
    }

    func testMarksAreKeptButNeverAnnounced() {
        func evidence(_ iq: Int, _ day: Int) -> ScoreEvidence {
            ScoreEvidence(run: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(day)")!, discipline: .carving, iq: iq, version: "b")
        }
        var m = MilestoneLedger()
        XCTAssertEqual(m.record(evidence(125, 1), silent: true).map(\.goal), [80, 100, 120])
        XCTAssertNil(m.announce(in: .stopped))
        XCTAssertEqual(m.unlocked.count, 3)
        m.record(evidence(126, 2))
        XCTAssertNil(m.announce(in: .lift), "not made up for later")
        m.record(evidence(141, 3))
        XCTAssertEqual(m.announce(in: .lift)?.goal, 140)
    }
}
