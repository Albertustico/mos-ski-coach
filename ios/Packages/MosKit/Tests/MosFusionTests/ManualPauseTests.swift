import XCTest
@testable import MosFusion

/// PAUSE and RESUME by hand. All signals are synthetic.
final class ManualPauseTests: XCTestCase {
    private final class Day {
        let e: SessionEngine
        var events: [SessionEngine.Event] = [], i = 0, altitude = 2000.0, lat = 47.0
        init(phone: Bool) {
            var config = FusionConfig()
            if !phone { config.stillSeconds = 5; config.minTurn = 0.4 }
            e = SessionEngine(config: config, phone: phone)
            e.enforceQuality = !phone
        }
        var t: Double { Double(i) / 100 }
        func go(_ seconds: Double, roll: Double = 40, sink: Double = 3, speed: Double = 11) {
            for _ in 0..<Int(seconds * 100) {
                altitude -= sink / 100
                if e.usesPhone {
                    let rate = roll * sin(.pi * t / 1.2) * .pi / 180
                    events += e.phone(PhoneSample(t: t, gravity: Vec3(0, -1, 0), rotation: Vec3(0, -rate, 0), acceleration: Vec3(speed * rate / 9.81, -1, 0)))
                } else {
                    let b = BodySample(roll: roll * sin(.pi * t))
                    for side in Side.allCases {
                        e.health.add([SensorSample(t: t, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3())], side: side, arrival: t + 0.02)
                    }
                    events += e.process(t: t, b, b)
                }
                if i % 100 == 0 {
                    events += e.barometer(altitude: altitude, t: t)
                    lat -= speed * 9e-6
                    events += e.location(LocationFix(t: t, lat: lat, lon: 12, speed: speed, course: 180, accuracy: 4))
                }
                i += 1
            }
        }
        var runs: [RunSummary] { events.compactMap { if case .runFinished(let r) = $0 { return r.summary }; return nil } }
    }

    func testPauseEndsTheRunAndIsNoGap() throws {
        let d = Day(phone: false)
        d.go(60)
        d.events += d.e.pause()
        let before = d.events.count, turns = d.e.live.turnsTotal, distance = d.e.live.distance, at = d.t
        XCTAssertEqual(d.runs.count, 1)
        XCTAssertEqual(d.e.live.phase, .uncertain, "the coach must stay silent")
        d.go(400, roll: 30, sink: -4, speed: 5)         // up again and far away, none of it is recorded
        XCTAssertEqual(d.events.count, before)
        XCTAssertEqual(d.e.live.distance, distance)
        let back = d.t
        d.e.resume()
        d.go(60)
        d.events += d.e.finish()

        XCTAssertEqual(d.runs.count, 2)
        for r in d.runs {
            XCTAssertNotEqual(r.hasGap, true)
            XCTAssertNotNil(r.quality)
            XCTAssertLessThan(r.end - r.start, 70)
            XCTAssertLessThan(r.distance, 720, "the way during the pause does not count")
            XCTAssertEqual(r.descent, 170, accuracy: 25)
        }
        XCTAssertLessThanOrEqual(d.runs[0].end, at)
        XCTAssertGreaterThanOrEqual(d.runs[1].start, back)
        XCTAssertGreaterThan(d.e.live.turnsTotal, turns, "the totals of the day go on")
    }

    func testStopDuringThePauseAddsNothing() {
        let d = Day(phone: false)
        d.go(60)
        d.events += d.e.pause()
        XCTAssertEqual(d.e.pause().count, 0)
        d.go(30)
        d.events += d.e.finish()
        XCTAssertEqual(d.runs.count, 1)
    }

    func testResumeWithoutPauseChangesNothing() {
        let d = Day(phone: false)
        d.go(30)
        d.e.resume()
        d.go(30)
        d.events += d.e.finish()
        XCTAssertEqual(d.runs.count, 1)
        XCTAssertNotEqual(d.runs.first?.hasGap, true)
    }

    /// The run ends at the last movement and not when the button is pressed.
    func testPauseWhileStandingDoesNotLengthenTheRun() throws {
        let d = Day(phone: false)
        d.go(60)
        d.go(15, roll: 0, sink: 0, speed: 0)
        d.events += d.e.pause()
        XCTAssertLessThan(try XCTUnwrap(d.runs.first).end, 64)
    }

    func testPhoneRecordingLeavesThePauseOut() {
        let d = Day(phone: true)
        d.go(60, roll: 45)
        d.events += d.e.pause()
        d.go(300, roll: 45, sink: -3, speed: 5)
        d.e.resume()
        d.go(60, roll: 45)
        d.events += d.e.finish()
        XCTAssertEqual(d.runs.count, 2)
        XCTAssertEqual(d.e.phoneCheck.seconds, 120, accuracy: 1)
        for r in d.runs { XCTAssertLessThan(r.distance, 720) }
        XCTAssertLessThan(d.e.wholeSession()?.summary.distance ?? .infinity, 1400)
    }
}
