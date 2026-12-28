import XCTest
@testable import MosFusion

/// Second independent check (P60), alto/integration a3a094c: where a run ends and what counts as a gap.
/// Every test states the behaviour the app promises. The ones named in QA_REPORT.md fail until the cause is fixed.
/// 2.9 passes all of them. All signals are synthetic.
final class QARunEndTests: XCTestCase {
    /// A part of the day with constant conditions. `gps` is the reported speed, nil: no position at all.
    private struct Part {
        var seconds: Double, boots = true, roll = 40.0, sink = 3.0, gps: Double? = 11
        static let skiing = Part(seconds: 60)
        static func standing(_ s: Double, boots: Bool = true) -> Part { Part(seconds: s, boots: boots, roll: 0, sink: 0, gps: 0) }
    }

    /// The engine as the app sets it up for the boots, see SkiSession.start.
    private func runs(_ parts: [Part]) -> [RunSummary] {
        var config = FusionConfig()
        config.stillSeconds = 5
        config.minTurn = 0.4
        let e = SessionEngine(config: config)
        e.enforceQuality = true
        var events: [SessionEngine.Event] = [], altitude = 2000.0, lat = 47.0, i = 0
        for p in parts {
            for _ in 0..<Int(p.seconds * 100) {
                let t = Double(i) / 100
                altitude -= p.sink / 100
                if p.boots {
                    let b = BodySample(roll: p.roll * sin(.pi * t))
                    for side in Side.allCases {
                        e.health.add([SensorSample(t: t, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3())], side: side, arrival: t + 0.02)
                    }
                    events += e.process(t: t, b, b)
                }
                if i % 100 == 0 {
                    events += e.barometer(altitude: altitude, t: t)
                    if let v = p.gps {
                        lat -= v * 9e-6
                        events += e.location(LocationFix(t: t, lat: lat, lon: 12, speed: v, course: 180, accuracy: 4))
                    }
                }
                i += 1
            }
        }
        events += e.finish()
        return events.compactMap { if case .runFinished(let r) = $0 { return r.summary }; return nil }
    }

    func testANormalRunIsRated() throws {
        let s = try XCTUnwrap(runs([.skiing, .standing(60)]).first)
        XCTAssertNotEqual(s.hasGap, true)
        XCTAssertNotNil(s.quality)
    }

    /// QA-16. The sensors fall asleep or are switched off after the skier has stopped. Nothing of the descent is missing.
    func testBootsSilentWhileStandingIsNoGap() throws {
        for wait in [0.0, 5, 15] {
            let s = try XCTUnwrap(runs([.skiing, .standing(wait), .standing(60, boots: false)]).first)
            XCTAssertNotEqual(s.hasGap, true, "silent \(Int(wait)) s after the stop")
            XCTAssertNotNil(s.quality, "score lost, silent \(Int(wait)) s after the stop")
        }
    }

    /// QA-16. The same for a short dropout during a stop in the middle of the slope.
    func testDropoutWhileStandingOnTheSlopeIsNoGap() throws {
        let s = try XCTUnwrap(runs([.skiing, .standing(5), .standing(1.2, boots: false), .standing(5), .skiing, .standing(60)]).first)
        XCTAssertNotEqual(s.hasGap, true)
        XCTAssertNotNil(s.quality)
    }

    /// QA-17. Down to the hut, 12 s standing, then inside without GPS. Steps must not become turns of the descent.
    func testWalkingInAHutIsNoSkiing() throws {
        let inside = Part(seconds: 300, roll: 15, sink: 0, gps: nil)
        let s = try XCTUnwrap(runs([.skiing, .standing(12), inside]).first)
        XCTAssertLessThan(s.end, 200, "the run lasts \(Int(s.end - s.start)) s")
        XCTAssertLessThan(s.turnCount, 80)
        XCTAssertEqual(runs([.skiing, .standing(12), inside, .skiing, .standing(60)]).count, 2, "before and after the break")
    }

    /// QA-19. Everything but the barometer is silent. The run ends where the last movement was measured.
    func testRunDoesNotLastUntilStopWithoutAnyMovement() throws {
        let s = try XCTUnwrap(runs([.skiing, Part(seconds: 1800, boots: false, sink: 0, gps: nil)]).first)
        XCTAssertLessThan(s.end, 200, "the run lasts \(Int(s.end - s.start)) s")
    }
}
