import Foundation
@testable import MosCoachCore
@testable import MosFusion
import XCTest

final class TrainingHelpTests: XCTestCase {
    private let card = Discipline.carving.path.first { $0.skill == .linking }!
    private let day = Date(timeIntervalSince1970: 1_798_113_600)      // 24 Dec 2026, 12:00 UTC
    private let utc = TimeZone(identifier: "UTC")!

    private func turn(_ style: TurnStyle?, reliable: Bool = true, rhythm: Double? = 80) -> TurnMetrics {
        var m = TurnMetrics()
        m.duration = 1.2
        m.reliable = reliable
        m.consistency = rhythm
        if let rhythm { m.quality = TurnQuality(balance: 80, edging: 80, rotary: 80, rhythm: rhythm) }
        if let style {
            var p = SwingPrediction(kind: style == .short ? .short : .gs, confidence: 90, highBand: 0.1, chopped: false)
            p.styleConfidence = 90
            m.prediction = p
        }
        return m
    }

    func testEveryTurnThatDoesNotCountSaysWhy() {
        XCTAssertEqual(TrainingBlocker(turn(.long, reliable: false), skill: card), .unreliable)
        XCTAssertEqual(TrainingBlocker(turn(.long, rhythm: nil), skill: card), .unreliable)
        XCTAssertEqual(TrainingBlocker(turn(nil), skill: card), .styleUnknown)
        XCTAssertEqual(TrainingBlocker(turn(.short), skill: card), .otherStyle(.short))
        XCTAssertNil(TrainingBlocker(turn(.long), skill: card))
    }

    func testTheExplanationNamesTheTargetAndTheLastReason() {
        var t = SkillTraining(level: 1)
        XCTAssertNil(t.record(turn(.short), skill: card))
        XCTAssertEqual(t.skippedCount, 1)
        XCTAssertTrue(t.explanation(card).contains("16 hits in your last 20"))
        XCTAssertTrue(t.explanation(card).contains("at least 25%"))
        XCTAssertTrue(t.explanation(card).contains("it was a Short Turns turn"))
        XCTAssertNotNil(t.record(turn(.long), skill: card))
        XCTAssertNil(t.lastSkip)
        XCTAssertEqual(t.hits.count, 1)
    }

    func testADrillSaysWhyATurnDoesNotCount() {
        XCTAssertNil(Exercise.steps.notCounted(turn(.long)))
        XCTAssertNotNil(Exercise.steps.notCounted(turn(.long, rhythm: nil)))
        XCTAssertNotNil(Exercise.outside.notCounted(turn(.long)))
    }

    func testAnEarnedLevelKeepsItsDayAndSurvivesANewScoreVersion() {
        var levels = SkillLevels()
        levels.earn(3, card, at: day, scoreVersion: "old")
        levels.earn(3, card, at: day.addingTimeInterval(86400), scoreVersion: "new")
        levels.earn(2, card, at: day.addingTimeInterval(86400), scoreVersion: "new")
        XCTAssertEqual(levels.records[card.key], LevelRecord(date: day, scoreVersion: "old"))
        XCTAssertEqual(levels.history(card, current: "new", timeZone: utc),
                       "Earned in training: level 3 on 24 Dec 2026, under earlier scoring. It stays.")
        XCTAssertEqual(levels.history(card, current: "old", timeZone: utc), "Earned in training: level 3 on 24 Dec 2026.")
        XCTAssertEqual(SkillLevels([card.key: 5]).history(card), "Earned in training: level 5, date not recorded.")
        XCTAssertNil(SkillLevels().history(card))
    }

    func testADayShowsWhatWasTrainedAndEarnedThen() {
        var days = TrainingDays()
        XCTAssertTrue(days.entries(on: day, utc).isEmpty)
        days.record(.card(card), earned: nil, at: day, utc)
        days.record(.card(card), earned: 2, at: day, utc)
        days.record(.card(card), earned: 3, at: day.addingTimeInterval(86400), utc)
        XCTAssertEqual(days.entries(on: day, utc), [TrainingDays.Entry(practice: .card(card), turns: 2, earned: 2)])
        XCTAssertEqual(days.entries(on: day.addingTimeInterval(86400), utc).first?.earned, 3)
    }

    func testTheSameThemeIsSaidAnotherWayTheNextTime() {
        var first = LiftReview(iq: 100, previous: nil, left: nil, right: nil, scores: [80, 80, 50, 80])
        first.analyze([], prior: nil)
        var second = first
        second.analyze([], prior: first)
        var third = first
        third.analyze([], prior: second)
        let tips = SkillAxis.rotary.advices
        XCTAssertTrue(first.advice!.hasSuffix(tips[0]))
        XCTAssertTrue(second.advice!.hasSuffix(tips[1]))
        XCTAssertTrue(third.advice!.hasSuffix(tips[2]))
        var other = LiftReview(iq: 100, previous: nil, left: nil, right: nil, scores: [50, 80, 80, 80])
        other.analyze([], prior: third)
        XCTAssertTrue(other.advice!.hasSuffix(SkillAxis.balance.advice))
        XCTAssertEqual(SkillAxis.otherAdvices(in: second.advice!), [tips[2], tips[0]])
        XCTAssertTrue(SkillAxis.otherAdvices(in: "Run saved.").isEmpty)
    }
}
