import XCTest
@testable import MosFusion

/// Edge build, boot turn angle, distance per turn and the suspected snowplow: shown only, nil when unknown.
final class TurnShapeTests: XCTestCase {
    private func held(_ top: Double, _ shape: (Double) -> Double) -> Double? {
        let phase = (0...200).map { Double($0) / 200 }
        return TurnShape.heldEdge(phase.map { top * shape($0) }, at: phase)
    }

    func testEdgeBuildFollowsTheCourseAndNotTheAngle() throws {
        let even = try XCTUnwrap(held(40) { sin(.pi * $0) })
        XCTAssertEqual(even, 85, accuracy: 4)
        XCTAssertEqual(try XCTUnwrap(held(70) { sin(.pi * $0) }), even, accuracy: 1e-9, "more edge must not raise it")
        XCTAssertGreaterThan(try XCTUnwrap(held(40) { min(1, 8 * $0, 8 * (1 - $0)) }), 95)
        XCTAssertLessThan(try XCTUnwrap(held(40) { $0 }), 50)                       // only at the very end
        XCTAssertLessThan(try XCTUnwrap(held(40) { pow(sin(.pi * $0), 6) }), 60)    // a short flick
    }

    func testUnknownStaysUnknown() {
        XCTAssertNil(held(12) { sin(.pi * $0) })
        XCTAssertNil(TurnShape.heldEdge([], at: []))
        XCTAssertNil(TurnShape.heldEdge([0, .nan, 30, 30, 30, 30, 0], at: [0, 0.1, 0.2, 0.3, 0.4, 0.5, 1]))
        XCTAssertNil(TurnShape.bootTurn([]))
        var m = TurnMetrics()
        m.duration = 2; m.wedge = true
        XCTAssertNil(m.suspectsSnowplow); XCTAssertNil(m.distance)
        m.reliable = true
        XCTAssertNil(m.suspectsSnowplow, "saved before the edges decided")
        m.speed = -1; XCTAssertNil(m.distance)
        m.speed = 10; XCTAssertEqual(m.distance, 20)
        m.bootTurn = 60; XCTAssertEqual(m.suspectsSnowplow, true)
        m.withdrawEstimates()
        XCTAssertNil(m.bootTurn); XCTAssertNil(m.heldEdge); XCTAssertNil(m.edgingSmoothness)
    }

    private func ride(good: Bool = true, wedge: Bool = false, shake: Double = 0) -> [TurnMetrics] {
        let e = SessionEngine()
        e.enforceQuality = true
        e.wrongSide = !good
        var turns: [TurnMetrics] = []
        for i in 0..<4000 {
            let t = Double(i) / 100, wave = sin(.pi * t)
            // the boots turn 45 degrees to each side of the fall line, so 90 from change to change. Positive is to the left.
            let yaw = -45 * .pi * wave + (i.isMultiple(of: 2) ? shake : -shake)
            let l = BodySample(roll: wedge ? 8 * wave + 11 : 40 * wave, yawRate: yaw)
            let r = BodySample(roll: wedge ? 8 * wave - 11 : 40 * wave, yawRate: yaw)
            for side in Side.allCases { e.health.add([SensorSample(t: t, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3())], side: side, arrival: t + 0.02) }
            for case .turn(let m) in e.process(t: t, l, r) { turns.append(m) }
        }
        return Array(turns.dropFirst(5))
    }

    /// Through the engine, both directions. Shaking adds nothing to the angle, a rejected turn has no value.
    func testTurnsOfARun() throws {
        for shake in [0.0, 80] {
            let turns = ride(shake: shake)
            XCTAssertGreaterThan(turns.count, 20)
            XCTAssertEqual(Set(turns.map(\.isRight)).count, 2)
            for m in turns {
                XCTAssertEqual(try XCTUnwrap(m.bootTurn), 90, accuracy: 4)
                XCTAssertEqual(try XCTUnwrap(m.heldEdge), 85, accuracy: 5)
                XCTAssertEqual(m.suspectsSnowplow, false)
            }
        }
        let rejected = ride(good: false)
        XCTAssertGreaterThan(rejected.count, 20)
        XCTAssertTrue(rejected.allSatisfy { $0.reliable != true && $0.bootTurn == nil && $0.heldEdge == nil && $0.suspectsSnowplow == nil })
    }

    func testASnowplowRunIsNamed() {
        let turns = ride(wedge: true).filter { $0.reliable == true }
        XCTAssertGreaterThan(turns.count, 20)
        XCTAssertTrue(turns.allSatisfy { $0.suspectsSnowplow == true && $0.heldEdge != 0 })
    }

    func testOldTurnsStillOpen() throws {
        var m = TurnMetrics()
        m.reliable = true; m.heldEdge = 80; m.bootTurn = 90
        var o = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(m)) as? [String: Any])
        XCTAssertEqual(try JSONDecoder().decode(TurnMetrics.self, from: JSONEncoder().encode(m)), m)
        o["heldEdge"] = nil; o["bootTurn"] = nil
        let old = try JSONDecoder().decode(TurnMetrics.self, from: JSONSerialization.data(withJSONObject: o))
        XCTAssertNil(old.heldEdge); XCTAssertNil(old.bootTurn)
    }
}
