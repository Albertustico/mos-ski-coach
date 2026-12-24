import Foundation
@testable import MosFusion
import XCTest
@testable import MosCoachCore

/// The time filter of the friends list, with made-up cards.
final class CrewPeriodTests: XCTestCase {
    private let me = UUID(), now = Date(timeIntervalSince1970: 1_800_000_000)
    private let group = AltoScore.currentVersion + "|short"
    private func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
    private func result(_ score: Int, _ hours: Double) -> CrewResult { CrewResult(score: score, date: ago(hours)) }
    private func card(_ name: String, _ results: [CrewResult]?, msi: Int? = nil, shared: Double = 0, id: UUID = UUID()) -> CrewEntry {
        CrewEntry(id: id, name: name, msi: msi ?? results?.map(\.score).max() ?? 0, edge: 0, moguls: 0, updated: ago(shared), msiGroup: group, msiResults: results)
    }

    func testTheKeptResultsKnowTheBestSinceAnyTime() {
        let all = [result(90, 1), result(80, 2), result(120, 30), result(120, 40), result(100, 20), result(100, 700), result(130, 900)]
        let kept = CrewResult.newestBests(all.shuffled())
        XCTAssertEqual(kept, [result(90, 1), result(100, 20), result(120, 30), result(130, 900)])
        for hours in [0.5, 1, 2, 24, 30, 35, 720, 901, 2000] {
            XCTAssertEqual(kept.filter { $0.date >= ago(hours) }.map(\.score).max(), all.filter { $0.date >= ago(hours) }.map(\.score).max(), "\(hours) h")
        }
        XCTAssertTrue(CrewResult.newestBests([]).isEmpty)
    }

    func testTheTimeOfSkiingCountsAndNotThatOfTheCard() {
        let e = card("A", [result(100, 2), result(140, 800)], shared: 0)
        XCTAssertEqual(e.score(rough: false, in: .all, now: now), 140)
        XCTAssertEqual(e.score(rough: false, in: .month, now: now), 100)
        XCTAssertEqual(e.score(rough: false, in: .day, now: now), 100)
        XCTAssertEqual(e.scoreDate(rough: false, in: .all, now: now), ago(800))
        XCTAssertEqual(e.scoreDate(rough: false, in: .day, now: now), ago(2))
        // shared a minute ago, skied long before
        XCTAssertEqual(card("B", [result(150, 800)], shared: 0).score(rough: false, in: .month, now: now), 0)
        XCTAssertEqual(card("C", [result(150, 24)]).score(rough: false, in: .day, now: now), 150)
        XCTAssertEqual(card("C", [result(150, 24.01)]).score(rough: false, in: .day, now: now), 0)
        XCTAssertEqual(card("C", [result(150, 720)]).score(rough: false, in: .month, now: now), 150)
    }

    func testAnUnknownDateIsNotGuessed() {
        let old = card("Old", nil, msi: 130)
        XCTAssertEqual(old.score(rough: false, in: .all, now: now), 130)
        XCTAssertEqual(old.score(rough: false, in: .month, now: now), 0)
        XCTAssertNil(old.scoreDate(rough: false, in: .all, now: now))
        XCTAssertTrue(old.missingScore(rough: false, in: .day).contains("does not say when"))
        XCTAssertEqual(card("Idle", [result(100, 900)]).missingScore(rough: false, in: .day), "No score in this time on this card.")
    }

    func testRanksOnlyTheScoresOfTheTime() {
        let mine = card("Me", [result(100, 3), result(150, 800)], id: me)
        let friend = card("Friend", [result(120, 5)]), older = card("Older", [result(155, 100)])
        var long = card("Long", [result(160, 1)])
        long.msiGroup = AltoScore.currentVersion + "|long"
        let crew = [mine, friend, older, long]
        func ranking(_ p: CrewPeriod) -> CrewRanking {
            CrewRanking(crew, me: me, score: { $0.score(rough: false, in: p, now: now) }, group: \.msiGroup)
        }
        XCTAssertEqual(ranking(.all).ranked.map(\.name), ["Older", "Me", "Friend"])
        XCTAssertEqual(ranking(.day).ranked.map(\.name), ["Friend", "Me"])
        XCTAssertEqual(ranking(.day).others.map(\.name), ["Long", "Older"])
        XCTAssertEqual(ranking(.month).ranked.map(\.name), ["Older", "Friend", "Me"])
    }

    func testDatesSurviveTheFileAndOlderVersionsStillRead() throws {
        let e = card("A", [result(100, 2), result(140, 800)])
        let data = try CrewEntry.encode([e])
        XCTAssertEqual(try CrewEntry.decode(data), [e])
        XCTAssertEqual(try CrewImport(data, into: [], me: me, now: now).new, [e])
        XCTAssertEqual(try CrewImport(data, into: [e], me: me, now: now).known, [e])
        // a card of an earlier version has no dates
        let bare = Data(#"[{"id":"\#(UUID().uuidString)","name":"B","msi":90,"edge":30,"moguls":0,"updated":"2026-12-01T10:00:00Z"}]"#.utf8)
        XCTAssertNil(try CrewImport(bare, into: [], me: me, now: now).new.first?.msiResults)
    }

    func testImpossibleDatesAreRefused() throws {
        let above = card("Above", [result(120, 2)], msi: 100)
        let after = card("After", [result(100, 1)], shared: 2)
        let zero = card("Zero", [result(0, 1)], msi: 100)
        let many = card("Many", (1...161).map { result(100, Double($0)) })
        let file = try CrewImport(CrewEntry.encode([above, after, zero, many]), into: [], me: me, now: now)
        XCTAssertTrue(file.new.isEmpty)
        XCTAssertEqual(file.refused.map(\.refusal), Array(repeating: .implausible, count: 4))
    }

    func testOwnResultsFollowTheGroupOfTheNewestScore() {
        // a run of an earlier version of the app has a score but no score version
        var earlier = RunSummary()
        earlier.turnCount = 10; earlier.maxEdge = 30; earlier.moIQ = 150
        let turns = (0..<8).map { i -> TurnMetrics in
            var m = TurnMetrics()
            m.start = Double(i); m.duration = 1; m.isRight = i % 2 == 0
            m.maxEdge = 40; m.speed = 10; m.reliable = true
            m.quality = TurnQuality(balance: 80, edging: 80, rotary: 80, rhythm: 80)
            m.prediction = SwingPrediction(kind: .short, confidence: 90, highBand: 0.1, chopped: false)
            return m
        }
        let new = RunSummary(turns: turns)
        let score = new.altoIQ
        XCTAssertNotNil(score)
        XCTAssertEqual(CrewResult.comparable([(earlier, ago(5)), (new, ago(2)), (RunSummary(), ago(1))]), score.map { [result($0, 2)] })
        XCTAssertEqual(CrewResult.comparable([(earlier, ago(5))]), [result(150, 5)])
        XCTAssertTrue(CrewResult.comparable([]).isEmpty)
    }
}
