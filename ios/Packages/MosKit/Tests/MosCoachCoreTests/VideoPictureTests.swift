import XCTest
import MosFusion
import MosMapCore

final class VideoPictureTests: XCTestCase {
    func testAPictureKeepsItsShapeInsideAWiderAndATallerView() {
        let wide = PictureFit.rect(picture: CGSize(width: 1920, height: 1080), in: CGSize(width: 320, height: 300))
        XCTAssertEqual(wide, CGRect(x: 0, y: 60, width: 320, height: 180))
        let tall = PictureFit.rect(picture: CGSize(width: 1080, height: 1920), in: CGSize(width: 320, height: 320))
        XCTAssertEqual(tall, CGRect(x: 70, y: 0, width: 180, height: 320))
        XCTAssertEqual(PictureFit.rect(picture: .zero, in: CGSize(width: 10, height: 10)), .zero)
    }

    func testTheComparisonOnlyHasTheTimeBothVideosShow() throws {
        let window = try XCTUnwrap(CompareWindow(first: 10, other: 6, offset: -3))
        XCTAssertEqual(window.lower, 3)
        XCTAssertEqual(window.upper, 9)
        XCTAssertFalse(window.contains(1))          // a marker there would show another moment
        XCTAssertTrue(window.contains(3))
        XCTAssertEqual(try XCTUnwrap(CompareWindow(first: 10, other: 6, offset: 2)).upper, 4)
        XCTAssertNil(CompareWindow(first: 10, other: 2, offset: 3))
        XCTAssertEqual(try XCTUnwrap(CompareWindow(first: 10, other: nil, offset: -3)).lower, 0)
    }

    private func turn() -> TurnMetrics {
        var m = TurnMetrics()
        m.start = 10; m.duration = 1; m.reliable = true
        return m
    }
    private func track(_ times: [Double]) -> [TrackPoint] {
        times.map { TrackPoint(t: $0, lat: 47, lon: 13, speed: 8, alt: 1500, edgeLeft: ($0 - 10) * 40, edgeRight: 20, g: 1) }
    }

    func testBootRollThroughATurnRunsFromItsStartToItsEnd() throws {
        let roll = try XCTUnwrap(TurnRoll(turn: turn(), track: track((0...14).map { 9.8 + Double($0) * 0.1 })))
        XCTAssertEqual(roll.left.count, TurnRoll.steps)
        XCTAssertEqual(roll.left[0], 0, accuracy: 0.001)
        XCTAssertEqual(roll.left[10], 20, accuracy: 0.001)
        XCTAssertEqual(roll.left[20], 40, accuracy: 0.001)
        XCTAssertEqual(roll.right[7], 20, accuracy: 0.001)
    }

    func testNoCourseIsMadeUp() {
        let all = (0...14).map { 9.8 + Double($0) * 0.1 }
        XCTAssertNil(TurnRoll(turn: turn(), track: []))
        XCTAssertNil(TurnRoll(turn: turn(), track: track(all.filter { $0 < 10.25 || $0 > 10.65 })))    // hole
        XCTAssertNil(TurnRoll(turn: turn(), track: track(all.filter { $0 <= 10.75 })))                 // ends early
        var unknown = track(all)
        unknown[6].edgeLeft = 0; unknown[6].edgeRight = 0
        XCTAssertNil(TurnRoll(turn: turn(), track: unknown))
        var rejected = turn(); rejected.reliable = false
        XCTAssertNil(TurnRoll(turn: rejected, track: track(all)))
    }
}
