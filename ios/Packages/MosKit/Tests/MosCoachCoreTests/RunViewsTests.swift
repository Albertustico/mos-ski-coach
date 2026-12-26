import XCTest
import MosFusion
import MosMapCore

final class RunViewsTests: XCTestCase {
    private func point(_ t: Double) -> TrackPoint {
        TrackPoint(t: t, lat: 47.45, lon: 12.2, speed: 8, alt: 1500, edgeLeft: 20, edgeRight: 20, g: 1)
    }
    private func day(_ hours: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + hours * 3600) }

    /// 23:50 to 00:10 with a run on each day: both days together are as long as the recording.
    func testARecordingOverMidnightIsSharedBetweenItsDays() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let midnight = Date(timeIntervalSince1970: 1_772_064_000)
        XCTAssertEqual(utc.startOfDay(for: midnight), midnight)
        func at(_ s: Double) -> Date { midnight.addingTimeInterval(s) }
        func run(_ a: Double, _ b: Double, shift: Double = 0) -> (start: Date, end: Date, shown: Date) { (at(a), at(b), at(a + shift)) }
        func parts(_ runs: [(start: Date, end: Date, shown: Date)]) -> [RecordingDays.Part] { RecordingDays.parts(start: at(-600), end: at(600), runs: runs, calendar: utc) }
        func lengths(_ runs: [(start: Date, end: Date, shown: Date)]) -> [Double] { parts(runs).map { $0.end.timeIntervalSince($0.start) } }
        XCTAssertEqual(lengths([run(200, 300), run(-300, -30)]), [600, 600])
        XCTAssertEqual(parts([run(-300, -30), run(200, 300)]).map(\.day), [at(-86400), at(0)])
        XCTAssertEqual(lengths([run(-300, -30)]), [1200], "no other day shows the rest")
        XCTAssertEqual(lengths([run(200, 300)]), [1200])
        XCTAssertEqual(lengths([run(-300, 60), run(200, 300)]), [660, 540], "a run over midnight stays whole")
        // skied one hour further east: midnight was an hour earlier, before the start, so all of it is one day
        XCTAssertEqual(lengths([run(-300, -30, shift: 3600), run(200, 300, shift: 3600)]), [1200])
        XCTAssertEqual(lengths([]), [])
    }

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
