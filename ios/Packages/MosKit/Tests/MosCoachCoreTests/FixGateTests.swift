import MosFusion
import XCTest
@testable import MosMapCore

/// Late, repeated and future GPS positions. All times are made up.
final class FixGateTests: XCTestCase {
    func testABatchAfterAPause() {
        var gate = FixGate(from: 100)
        let batch = [99.0, 100, 100, 100.5, 100.1, 101, 102]
        XCTAssertEqual(batch.compactMap { gate.accept($0, now: 101) }, [100, 100.5, 101])
        XCTAssertNil(gate.accept(97, now: 101))
        XCTAssertNil(gate.accept(.nan, now: 101))
    }

    /// One wrong time must not lock out the positions after it.
    func testTheFutureDoesNotBlockWhatFollows() {
        var gate = FixGate(from: 0)
        XCTAssertNil(gate.accept(500, now: 10))
        XCTAssertEqual(gate.accept(10.2, now: 10), 10)      // the clocks differ a little
        XCTAssertNil(gate.accept(10.3, now: 10))
        XCTAssertEqual(gate.accept(11.2, now: 11), 11)
        XCTAssertEqual(gate.accept(11.9, now: 12), 11.9)
    }

    /// Resumed 300 m further down: a late position from the pause would make that way a part of the run.
    func testAPositionFromThePauseAddsNoDistance() throws {
        func distance(_ times: [Double]) throws -> Double {
            let e = SessionEngine(phone: true)
            _ = e.phone(PhoneSample(t: 0, gravity: Vec3(0, -1, 0), rotation: Vec3(), acceleration: Vec3(0, -1, 0)))
            for t in 0..<3 { _ = e.location(fix(Double(t), metres: 0)) }
            _ = e.pause()
            e.resume()
            for t in times { _ = e.location(fix(t, metres: t < 100 ? 0 : 40)) }
            return try XCTUnwrap(e.wholeSession()).summary.distance
        }
        var gate = FixGate(from: 100)
        let times = [99.0, 100, 101]
        XCTAssertGreaterThan(try distance(times), 30)
        XCTAssertLessThan(try distance(times.compactMap { gate.accept($0, now: 101) }), 1)
    }
    private func fix(_ t: Double, metres: Double) -> LocationFix {
        LocationFix(t: t, lat: 47 - metres / 111_195, lon: 12, speed: 5, speedAccuracy: 0.2, course: 180, courseAccuracy: 2, accuracy: 3)
    }
}
