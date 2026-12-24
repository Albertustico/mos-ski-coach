import Foundation
import XCTest
@testable import MosCoachCore
@testable import MosFusion

/// Progress by day, month and season, with made-up runs.
final class SeasonProgressTests: XCTestCase {
    private var utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 10) -> Date { utc.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }

    private func turns(_ level: Double, _ kind: SwingKind = .short) -> [TurnMetrics] {
        (0..<8).map { i in
            var m = TurnMetrics()
            m.start = Double(i); m.duration = 1; m.isRight = i % 2 == 0
            m.maxEdge = 40; m.speed = 10; m.reliable = true
            m.quality = TurnQuality(balance: level, edging: level, rotary: level, rhythm: level)
            m.prediction = SwingPrediction(kind: kind, confidence: 90, highBand: 0.1, chopped: false)
            return m
        }
    }
    private func run(_ id: Int, _ date: Date, _ level: Double, _ kind: SwingKind = .short) -> (id: Int, start: Date, summary: RunSummary) {
        (id, date, RunSummary(turns: turns(level, kind)))
    }

    func testEveryPointNamesTheRunItComesFrom() throws {
        let runs = [run(1, date(2026, 6, 30), 90), run(2, date(2026, 12, 1, 9), 70), run(3, date(2026, 12, 1, 14), 60),
                    run(4, date(2026, 12, 20), 80), run(5, date(2027, 1, 3), 50), run(6, date(2027, 1, 4), 50)]
        XCTAssertNotNil(runs[0].summary.altoIQ)
        XCTAssertEqual(BestRun.line(runs, by: .day, calendar: utc).map(\.run), [1, 2, 4, 5, 6])
        XCTAssertEqual(BestRun.line(runs, by: .month, calendar: utc).map(\.run), [1, 4, 6], "of two equal scores the later run")
        let seasons = BestRun.line(runs.reversed(), by: .season, calendar: utc)
        XCTAssertEqual(seasons.map(\.run), [1, 4])
        XCTAssertEqual(seasons.map(\.start), [date(2025, 7, 1, 0), date(2026, 7, 1, 0)])
        XCTAssertEqual(seasons.map(\.score), [runs[0].summary.altoIQ, runs[3].summary.altoIQ])
    }

    func testOnlyTheKindOfTurnAndVersionOfTheLatestScore() {
        let long = run(1, date(2026, 12, 1), 100, .gs), short = run(2, date(2026, 12, 2), 60)
        var old = RunSummary()
        old.turnCount = 10; old.maxEdge = 30; old.moIQ = 160
        var unscored = RunSummary()
        unscored.turnCount = 3
        let runs = [long, short, (3, date(2026, 12, 3), old), (4, date(2026, 12, 4), unscored)]
        XCTAssertEqual(BestRun.line(Array(runs.prefix(2)), by: .day, calendar: utc).map(\.run), [2])
        // the latest scored run is one of an earlier version, so only that version is on the line
        XCTAssertEqual(BestRun.line(runs, by: .day, calendar: utc).map(\.run), [3])
        XCTAssertTrue(BestRun.line([(4, date(2026, 12, 4), unscored)], by: .day, calendar: utc).isEmpty, "no score is not zero")
    }

    func testARunThatDoesNotCountIsNotOnTheLine() {
        var run = self.run(1, date(2026, 12, 1), 80)
        run.summary.confirmed = false
        XCTAssertTrue(BestRun.line([run], by: .day, calendar: utc).isEmpty)
    }

    func testAverageScoresKeepToOneKindOfTurnAndMonthsWeighEveryTurn() {
        let days = TurnDay.comparable([
            (date(2026, 11, 30), RunSummary(turns: turns(100, .gs)), turns(100, .gs)),
            (date(2026, 12, 1), RunSummary(turns: turns(60)), turns(60)),
            (date(2026, 12, 2), RunSummary(turns: turns(80)), turns(80) + turns(80)),
        ], calendar: utc)
        XCTAssertEqual(days.map(\.rows.count), [8, 8, 16])
        XCTAssertEqual(days.map(\.scored.count), [0, 8, 16])
        let months = TurnDay.merged(days, by: .month, calendar: utc)
        XCTAssertEqual(months.map(\.id), [date(2026, 11, 1, 0), date(2026, 12, 1, 0)])
        XCTAssertEqual(months.map(\.scored.count), [0, 24])
        XCTAssertEqual(TurnDay.merged(days, by: .season, calendar: utc).map(\.rows.count), [32])
    }
}
