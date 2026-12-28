import XCTest
import MosFusion
import MosMapCore

final class PhoneMapGapTests: XCTestCase {
    private func point(_ t: Double, fix: Double? = nil, missing: Bool = false) -> TrackPoint {
        TrackPoint(t: t, lat: missing ? 0 : 47 + t/111195, lon: missing ? 0 : 12, speed: 1, alt: 920,
                   edgeLeft: 0, edgeRight: 0, g: 0, fixTime: fix ?? t, accuracy: 3)
    }

    func testDayMapUsesFixClockForRunBoundary() {
        let day = DayTrack.join([.init(start: 102, points: [point(0, fix: -2), point(1)]),
                                 .init(start: 100, points: [point(0), point(1)])])
        XCTAssertEqual(TrackReplay(day).steps().count, 2)
        XCTAssertEqual(day[2].t - (day[2].fixTime ?? 0), 2)
    }

    func testReplayAndLiveMapHonorExplicitMissingPosition() {
        let points = [point(0), point(1), point(2, missing: true), point(3), point(4)]
        let replay = TrackReplay(points, rated: false)
        XCTAssertEqual(replay.gaps, [1...3])
        XCTAssertNil(replay.position(at: 2))
        XCTAssertNotNil(replay.position(at: 1))
        XCTAssertNotNil(replay.position(at: 3))
        XCTAssertEqual(replay.nextFix(after: 2, in: 1...3), 3)
        XCTAssertNil(replay.nextFix(after: 2, in: 1...2.9))
        XCTAssertNil(replay.nextFix(after: 2, in: 3...4))
        XCTAssertEqual(TrackSection(replay, 0...4).coverage, 0.5)
        var line = GrowingTrack()
        _ = line.update(Array(points.prefix(3)))
        _ = line.update(points)
        XCTAssertEqual(line.open.count, 2)
        XCTAssertEqual(SkiedLines.of(points).map(\.count), [2, 2])
    }

    func testDelayedFixDoesNotConsumeLaterHoles() {
        let rows = [point(0), point(2, missing: true), point(4, missing: true),
                    point(5, fix: 1), point(6, fix: 3), point(7, fix: 5), point(8, fix: 6)]
        let replay = TrackReplay(rows)
        XCTAssertEqual(replay.gaps, [1...3, 3...5])
        XCTAssertEqual(replay.steps().count, 2)
        XCTAssertNotNil(replay.position(at: 0.5))
        XCTAssertNil(replay.position(at: 2))
        XCTAssertNil(replay.position(at: 4))
        XCTAssertNotNil(replay.position(at: 5.5))
    }

    func testNoGhostAtEndOrInsideEmptyTrack() {
        let empty = TrackReplay([point(1, missing: true), point(3, missing: true)])
        XCTAssertEqual(empty.gaps, [1...3])
        XCTAssertNil(empty.nextFix(after: 1, in: 1...3))
        let lost = TrackReplay([point(0), point(1), point(2, missing: true)])
        XCTAssertNil(lost.position(at: 2))
        let stale = TrackProjection([point(0), point(6, fix: 0)])
        XCTAssertEqual(stale.nearest(x: 0, y: 0, azimuth: 0, elevation: 0, within: 20, current: 1), 0)
    }

    func testNaturalGapJumpAndFirstFix() {
        var jump = point(7)
        jump.lat += 0.01
        let replay = TrackReplay([point(0, missing: true), point(1), point(6), jump])
        XCTAssertEqual(replay.gaps, [0...1, 1...6, 6...7])
        XCTAssertEqual(replay.nextFix(after: 0, in: 0...7), 1)
        XCTAssertEqual(replay.nextFix(after: 2, in: 0...7), 6)
        XCTAssertNil(replay.position(at: 6.5))
    }
}
