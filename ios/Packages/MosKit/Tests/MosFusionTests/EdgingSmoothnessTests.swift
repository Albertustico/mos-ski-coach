import XCTest
@testable import MosFusion

/// Calculated tilt curves, not measured on snow.
final class EdgingSmoothnessTests: XCTestCase {
    /// `shape`: 0...1 over the turn. `slope`: gradient of the piste, the ski turns from 60 degrees on one side of the fall line to the other.
    private func value(_ edge: Double, slope: Double = 0, noise: Double = 0, count: Int = 200, _ shape: (Double) -> Double) -> EdgingSmoothness? {
        EdgingSmoothness.evaluate((0..<count).map { i in
            let f = Double(i) / Double(count - 1)
            let cross = asin(sin(slope * rad) * sin(60 * cos(.pi * f) * rad)) * deg
            return edge * shape(f) + cross + noise * sin(Double(i) * 2.1)
        })
    }
    private let even: (Double) -> Double = { sin(.pi * $0) }
    private let early: (Double) -> Double = { min($0 / 0.2, 1, (1 - $0) / 0.15) }
    private let late: (Double) -> Double = { min($0 / 0.75, (1 - $0) / 0.25) }
    /// Tips back by a quarter and in again.
    private let corrected: (Double) -> Double = { f in
        f < 0.3 ? f / 0.3 : f < 0.45 ? 1 - (f - 0.3) / 0.6 : f < 0.6 ? 0.75 + (f - 0.45) / 0.6 : (1 - f) / 0.4
    }

    func testOneRiseAndOneFallIsSmooth() throws {
        for shape in [even, early, late] {
            XCTAssertEqual(try XCTUnwrap(value(40, shape)).value, 100, accuracy: 0.5)
            XCTAssertEqual(try XCTUnwrap(value(40, noise: 1, shape)).value, 100, accuracy: 4)
        }
    }

    func testCorrectionsLowerIt() throws {
        let one = try XCTUnwrap(value(40, corrected)).value
        XCTAssertEqual(one, 80, accuracy: 1)            // 80 degrees of way needed, 100 made
        XCTAssertEqual(try XCTUnwrap(value(40, noise: 1, corrected)).value, one, accuracy: 4)
        XCTAssertEqual(try XCTUnwrap(value(40, count: 20, corrected)).value, one, accuracy: 5)      // 10 samples per second
        XCTAssertLessThan(try XCTUnwrap(value(40) { abs(sin(3 * .pi * $0)) }).value, 40)
    }

    /// The documented limit: a slope can hide a correction, and it costs a smooth turn little.
    func testTheSlopeHidesMoreThanItAdds() throws {
        for slope in [10.0, 20, 30] {
            for shape in [even, early, late] { XCTAssertGreaterThan(try XCTUnwrap(value(40, slope: slope, shape)).value, 88) }
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(value(40, slope: slope, corrected)).value, 79)
        }
    }

    func testLittleEdgeHasNoEstimateOrLowConfidence() {
        XCTAssertNil(value(12, even))
        XCTAssertNil(EdgingSmoothness.evaluate([]))
        XCTAssertNil(EdgingSmoothness.evaluate([0, 20, .nan, 0]))
        XCTAssertEqual(value(20, even)?.confidence, .low)
        XCTAssertEqual(value(40, even)?.confidence, .medium)
    }

    func testRunNeedsSixReliableTurns() {
        func turn(_ v: Double?, _ c: EdgingSmoothness.Confidence = .medium, reliable: Bool? = true) -> TurnMetrics {
            var m = TurnMetrics()
            m.reliable = reliable
            m.edgingSmoothness = v.map { EdgingSmoothness(value: $0, confidence: c) }
            return m
        }
        let five = [70, 80, 90, 90, 90].map { turn($0) }
        XCTAssertNil(EdgingSmoothness.of(five + [turn(nil), turn(10, reliable: false)]))
        XCTAssertEqual(EdgingSmoothness.of(five + [turn(100)]), .init(value: 90, confidence: .medium))
        XCTAssertEqual(EdgingSmoothness.of(five + (0..<5).map { _ in turn(90, .low) })?.confidence, .low)
    }

    /// Through the engine: both directions, and rejected turns have none.
    func testTurnsOfARun() throws {
        for good in [true, false] {
            let e = SessionEngine()
            e.enforceQuality = true
            e.wrongSide = !good
            var turns: [TurnMetrics] = []
            for i in 0..<4000 {
                let t = Double(i) / 100, b = BodySample(roll: 40 * sin(.pi * t))
                for side in Side.allCases { e.health.add([SensorSample(t: t, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3())], side: side, arrival: t + 0.02) }
                for case .turn(let m) in e.process(t: t, b, b) { turns.append(m) }
            }
            let late = turns.dropFirst(5)
            XCTAssertGreaterThan(late.count, 20)
            XCTAssertTrue(late.allSatisfy { $0.reliable == good && ($0.edgingSmoothness.map { $0.value > 97 } ?? !good) })
        }
        let old = try JSONDecoder().decode(TurnMetrics.self, from: JSONEncoder().encode(TurnMetrics()))
        XCTAssertNil(old.edgingSmoothness)
    }
}
