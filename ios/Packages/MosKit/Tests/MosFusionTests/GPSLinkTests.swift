import XCTest
@testable import MosFusion

/// The way of a run and of the day from calculated positions: jumps, gaps, repeated and late positions (ASTRA63 P1.1).
final class GPSLinkTests: XCTestCase {
    private func fix(_ t: Double, _ m: Double, speed: Double = 10, accuracy: Double? = 2) -> LocationFix {
        LocationFix(t: t, lat: 47 + m / 111_195, lon: 11, speed: speed, course: 0, accuracy: accuracy)
    }
    private func sample(_ t: Double) -> PhoneSample {
        PhoneSample(t: t, gravity: Vec3(0, -1, 0), rotation: Vec3(), acceleration: Vec3(0, -1, 0))
    }
    private func way(_ fixes: [LocationFix]) throws -> Double {
        let e = SessionEngine(phone: true)
        _ = e.phone(sample(0))
        for f in fixes { _ = e.location(f) }
        return try XCTUnwrap(e.wholeSession()).summary.distance
    }

    func testJumpsAndGapsAddNothing() throws {
        for v in [10.0, -1] {
            XCTAssertEqual(try way([fix(10, 0, speed: v), fix(11, 10, speed: v), fix(12, 20, speed: v)]), 20, accuracy: 0.01)
            XCTAssertEqual(try way([fix(10, 0, speed: v), fix(11, 300, speed: v), fix(12, 310, speed: v)]), 10, accuracy: 0.01, "jump \(v)")
            // one wrong position in between costs its two steps, not the whole way there and back
            XCTAssertEqual(try way([fix(10, 0, speed: v), fix(11, 10, speed: v), fix(12, 900, speed: v), fix(13, 30, speed: v), fix(14, 40, speed: v)]),
                           20, accuracy: 0.01, "outlier \(v)")
            XCTAssertEqual(try way([fix(10, 0, speed: v), fix(15, 50, speed: v), fix(16, 60, speed: v)]), 10, accuracy: 0.01, "gap \(v)")
            XCTAssertEqual(try way([fix(10, 0, speed: v), fix(14.9, 49, speed: v)]), 49, accuracy: 0.01)
        }
    }

    func testRepeatedAndLatePositionsAddNothing() throws {
        XCTAssertEqual(try way([fix(10, 0), fix(11, 10), fix(11, 40), fix(12, 20)]), 20, accuracy: 0.01)
        XCTAssertEqual(try way([fix(10, 0), fix(11, 10), fix(10.5, 5), fix(12, 20)]), 20, accuracy: 0.01)
        // set back by more than any delay: the clock is another one, and everything after it must still count
        XCTAssertEqual(try way([fix(110, 0), fix(111, 10), fix(20, 20), fix(21, 30), fix(22, 40)]), 30, accuracy: 0.01)
    }

    /// Without a speed the way counts only beyond the error of both positions. Whoever goes slowly needs longer than `maxGap` for that,
    /// and no position is missing meanwhile.
    func testSlowWayWithoutSpeedIsNotLost() throws {
        let slow = (0...60).map { fix(10 + Double($0), Double($0), speed: -1, accuracy: 5) }
        XCTAssertEqual(try way(slow), 60, accuracy: 11)
        for v in [1.0, 2, 3.5, 10] {
            XCTAssertEqual(try way((0...120).map { fix(10 + Double($0), v * Double($0), speed: -1, accuracy: 10) }), 120 * v, accuracy: 21, "\(v) m/s")
        }
        // standing, the position wanders by less than its error
        XCTAssertEqual(try way((0...60).map { fix(10 + Double($0), Double($0 % 3) * 3, speed: -1, accuracy: 5) }), 0)
        // after a gap the way starts again at the new position
        XCTAssertEqual(try way([fix(10, 0, speed: -1, accuracy: 5), fix(11, 4, speed: -1, accuracy: 5), fix(30, 8, speed: -1, accuracy: 5),
                                fix(31, 12, speed: -1, accuracy: 5)]), 0)
    }

    /// As on the map and in a recovered run: with a position only every 6 s the way in between is not known, however plausible it looks.
    func testRarePositionsGiveNoWay() throws {
        XCTAssertEqual(try way((0...20).map { fix(10 + 6 * Double($0), 60 * Double($0)) }), 0)
        XCTAssertEqual(try way((0...20).map { fix(10 + 4 * Double($0), 40 * Double($0)) }), 800, accuracy: 0.1)
    }

    func testRuleAtItsLimits() {
        XCTAssertTrue(GPSLink.connected(seconds: 1, metres: 59, accuracy: 2, 2))
        XCTAssertFalse(GPSLink.connected(seconds: 1, metres: 59.1, accuracy: 2, 2))
        XCTAssertTrue(GPSLink.connected(seconds: 1, metres: 75, accuracy: 500, 500))
        XCTAssertFalse(GPSLink.connected(seconds: 1, metres: 75.1, accuracy: 500, 500))
        XCTAssertTrue(GPSLink.connected(seconds: 1, metres: 65, accuracy: nil, -1))
        for dt in [0, -1, 5, Double.nan] { XCTAssertFalse(GPSLink.connected(seconds: dt, metres: 0, accuracy: 2, 2)) }
        XCTAssertFalse(GPSLink.connected(seconds: 1, metres: .nan, accuracy: 2, 2))
    }

    /// The recording and the map must measure a step alike: 59.03 m in the length of a degree used for curves are 58.96 m here, and the rule
    /// ends at 59 m (ASTRA 84303a1).
    func testRecordingUsesTheSharedLengthAtTheLimit() throws {
        func pair(_ metres: Double) -> [LocationFix] {
            [0, 1].map { LocationFix(t: 10 + $0, lat: 47 + $0 * metres / 111_320, lon: 11, speed: 10, course: 0, accuracy: 2) }
        }
        XCTAssertEqual(try way(pair(59.03)), 59.03 * 111_195 / 111_320, accuracy: 0.001)
        XCTAssertEqual(try way(pair(59.1)), 0)
        // east and west at the mean latitude, the same in both directions
        let there = GPSLink.metres(46, 11, 47, 12), back = GPSLink.metres(47, 12, 46, 11)
        XCTAssertEqual(there, back, accuracy: 1e-6)
        XCTAssertEqual(GPSLink.metres(47, 11, 47, 11.001), 111.195 * cos(47 * Double.pi / 180), accuracy: 1e-6)
    }

    /// 60 s of recording, 300 s of pause, 60 s of recording (ASTRA63 P2).
    func testPausedTimeIsKnownAndTheEndStaysReal() throws {
        let e = SessionEngine(phone: true)
        func move(_ range: ClosedRange<Int>) {
            for i in range { _ = e.phone(sample(Double(i) / 10)) }
        }
        move(0...600)
        XCTAssertNil(try XCTUnwrap(e.wholeSession()).summary.paused)
        _ = e.pause(); e.resume()
        move(3600...4200)
        let s = try XCTUnwrap(e.wholeSession()).summary
        XCTAssertEqual(s.end - s.start, 420, accuracy: 0.001)
        XCTAssertEqual(s.activeSeconds, 120, accuracy: 0.001)
        XCTAssertEqual(e.phoneCheck.seconds, s.activeSeconds, accuracy: 0.001)
        let copy = try JSONDecoder().decode(RunSummary.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(copy.activeSeconds, 120, accuracy: 0.001)
        var old = RunSummary(turns: []); old.start = 5; old.end = 65
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(old), as: UTF8.self).contains("paused"))
        XCTAssertEqual(old.activeSeconds, 60)
    }
}
