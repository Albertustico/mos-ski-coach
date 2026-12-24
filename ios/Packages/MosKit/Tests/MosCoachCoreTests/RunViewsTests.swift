import XCTest
import MosFusion
import MosMapCore

final class RunViewsTests: XCTestCase {
    private func point(_ t: Double) -> TrackPoint {
        TrackPoint(t: t, lat: 47.45, lon: 12.2, speed: 8, alt: 1500, edgeLeft: 20, edgeRight: 20, g: 1)
    }
    private func day(_ hours: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + hours * 3600) }

    func testAGapIsNotAMeasurement() {
        let track = [0, 0.1, 0.2, 8, 8.1].map(point)
        XCTAssertEqual(ReplayCursor.count(track, through: 0.3), 3)
        XCTAssertEqual(ReplayCursor.count(track, through: 7.9), 3)
        XCTAssertEqual(ReplayCursor.count(track, through: 8), 4)
        XCTAssertEqual(ReplayCursor.time(track, index: 2, clock: 5), 5)
        XCTAssertFalse(ReplayCursor.measured(track, index: 2, at: 5))
        XCTAssertTrue(ReplayCursor.measured(track, index: 2, at: 0.3))
    }

    func testAClockFromAnotherRowIsIgnored() {
        let track = [0, 0.1, 0.2, 8].map(point)
        XCTAssertEqual(ReplayCursor.time(track, index: 0, clock: 8), 0)
        XCTAssertEqual(ReplayCursor.time(track, index: 3, clock: 0.1), 8)
        XCTAssertEqual(ReplayCursor.time(track, index: 1, clock: nil), 0.1)
    }

    func testRowsOfThePhoneHaveNoGapsBetweenThem() {
        let replay = TrackReplay([0, 1, 2, 10].map(point))
        XCTAssertNotNil(replay.row(at: 0.5))
        XCTAssertNotNil(replay.row(at: 1.6))
        XCTAssertNil(replay.row(at: 5))
        XCTAssertNil(replay.row(at: 2.6))
    }

    func testPausesAndOverlapsAreNotCounted() {
        XCTAssertEqual(TimeSpans.covered([(day(3), day(4)), (day(0), day(1)), (day(0.5), day(1.5)), (day(0.6), day(0.7))]), 2.5 * 3600, accuracy: 0.001)
        XCTAssertEqual(TimeSpans.covered([(day(1), day(0))]), 0)
        XCTAssertEqual(TimeSpans.covered([]), 0)
    }

    func testHeightBetweenRunsNeedsOneRecording() {
        func end(_ session: Int?, _ hours: Double, _ altitude: Double?) -> HeightBetweenRuns.End<Int> {
            .init(session: session, time: day(hours), altitude: altitude)
        }
        XCTAssertEqual(HeightBetweenRuns.gain(from: end(1, 0, 1200), to: end(1, 0.2, 1500)), 300)
        XCTAssertNil(HeightBetweenRuns.gain(from: end(1, 0, 1200), to: end(2, 3, 1500)))
        XCTAssertNil(HeightBetweenRuns.gain(from: end(nil, 0, 1200), to: end(nil, 0.2, 1500)))
        XCTAssertNil(HeightBetweenRuns.gain(from: end(1, 1, 1200), to: end(1, 0.2, 1500)))
        XCTAssertNil(HeightBetweenRuns.gain(from: end(1, 0, nil), to: end(1, 0.2, 1500)))
        XCTAssertNil(HeightBetweenRuns.gain(from: end(1, 0, 1480), to: end(1, 0.2, 1500)))
    }

    func testDayBestTakesTheNewestOfEqualScores() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        // newest first, as the season index is ordered
        let parts: [(id: String, date: Date, score: Int)] = [("late", day(2), 130), ("early", day(1), 130), ("lower", day(0), 121), ("before", day(-48), 150)]
        let best = ActivityPick.best(parts, on: day(1), calendar: calendar, date: \.date, score: \.score)
        XCTAssertEqual(best?.id, "late")
        XCTAssertNil(ActivityPick.best(parts, on: day(96), calendar: calendar, date: \.date, score: \.score))
    }
}

final class TurnAveragesTests: XCTestCase {
    func testTempoIsWeightedByTime() {
        // 0.5 s and 2.0 s: 48 turns per minute together, the mean of the single tempos would be 75
        XCTAssertEqual(TurnAverages.tempo([0.5, 2.0])!, 48, accuracy: 0.001)
        XCTAssertNil(TurnAverages.tempo([0, .nan]))
        XCTAssertNil(TurnAverages.tempo([]))
    }

    func testEdgePathReadsTheOutsideBootOfEachDirection() {
        var turn = TurnMetrics()
        turn.start = 0; turn.duration = 2; turn.isRight = true
        let rows = (0..<20).map { TrackPoint(t: Double($0) / 10, lat: 0, lon: 0, speed: 8, alt: 1500, edgeLeft: $0 < 10 ? 10 : 30, edgeRight: 50, g: 1) }
        XCTAssertEqual(TurnAverages.edgePath([turn], rows: rows, right: true, bins: 2), [10, 30])
        XCTAssertEqual(TurnAverages.edgePath([turn], rows: rows, right: false, bins: 2), [nil, nil])
    }
}
