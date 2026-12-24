import Foundation
import XCTest
@testable import MosFusion

/// Windows are measured in time and need unbroken data, a number of samples is not enough (N24). Calculated data.
final class TimeWindowTests: XCTestCase {
    // MARK: vibration spectrum of a turn

    /// A slow sideways force without any vibration.
    private func row(_ t: Double, period: Double) -> PairedSample {
        var b = BodySample()
        b.linY = 6 * sin(2 * .pi * t / period)
        return PairedSample(t: t, left: b, right: b, slopePitch: 20)
    }
    private func turn(_ rows: [PairedSample]) -> TurnMetrics {
        var m = TurnMetrics()
        m.start = rows[0].t; m.duration = rows.last!.t - rows[0].t; m.speed = 11; m.maxEdge = 45; m.parallelism = 95; m.lateralJerk = 3
        return m
    }
    private func band(_ rows: [PairedSample]) -> Double { AISwingClassifier.features(turn(rows), rows: rows, rms: 100, zcr: 100).band }

    /// The spectrum takes the samples as evenly spaced and joins both sides of a hole. A rated turn may miss a tenth of its samples:
    /// however these lie, a turn without vibration must not look like one.
    func testTheHolesOfARatedTurnAreNoVibration() {
        var worst = 0.0
        for count in [42, 83, 208] {
            let lost = count / 10
            for start in stride(from: 2, to: count - lost - 2, by: 3) {
                for phase in stride(from: 0.0, to: 2, by: 0.5) {
                    let rows = (0..<count).map { row(phase + Double($0) / 104, period: Double(count) / 52) }
                    let holes = rows.enumerated().filter { !(start..<start + lost).contains($0.offset) }.map(\.element)
                    // in one piece, and as single packets spread over the turn
                    let spread = rows.enumerated().filter { $0.offset % 40 >= 4 }.map(\.element)
                    worst = max(worst, band(holes), band(spread))
                }
            }
        }
        XCTAssertLessThan(worst, 0.02)      // uneven snow is assumed from 0.18 on
    }

    // MARK: engine

    /// Turns of 1.2 s with the iPhone, `holes` are not measured.
    private func phone(_ hole: Range<Double>?) -> [TurnMetrics] { phone(holes: hole.map { [$0] } ?? []) }
    private func phone(holes: [Range<Double>]) -> [TurnMetrics] {
        let e = SessionEngine(phone: true)
        var turns: [TurnMetrics] = []
        for i in 0..<4000 {
            let t = Double(i) / 100
            if i % 100 == 0 {
                _ = e.barometer(altitude: 2000 - 3 * t, t: t)
                _ = e.location(LocationFix(t: t, lat: 47 - t * 1e-4, lon: 12, speed: 11, course: 180, accuracy: 4))
            }
            if holes.contains(where: { $0.contains(t) }) { continue }
            let rate = 0.7 * sin(.pi * t / 1.2)
            // the filters need a moment at the start
            for case .turn(let m) in e.phone(PhoneSample(t: t, gravity: Vec3(0, -1, 0), rotation: Vec3(0, -rate, 0), acceleration: Vec3(0, -1, 0))) where m.start > 5 { turns.append(m) }
        }
        return turns
    }

    func testAPhoneTurnDoesNotReachAcrossAHole() {
        let whole = phone(nil)
        XCTAssertTrue(whole.allSatisfy { abs($0.duration - 1.2) < 0.1 })
        for length in [0.5, 1.2, 2.4, 3.0] {
            let turns = phone(20.3..<(20.3 + length))
            XCTAssertFalse(turns.contains { $0.start < 20.3 && $0.end > 20.3 + length }, "\(length)")
            XCTAssertTrue(turns.allSatisfy { abs($0.duration - 1.2) < 0.15 }, "\(length): \(turns.filter { abs($0.duration - 1.2) >= 0.15 }.map { [$0.start, $0.duration] })")
            XCTAssertGreaterThan(turns.count, whole.count - 6)
        }
        // iOS may deliver a few samples late or not at all
        XCTAssertEqual(phone(20.3..<20.34).count, whole.count)
    }

    /// The rhythm needs 8 turns that really follow each other, not 8 with others missing in between.
    func testPhoneRhythmDoesNotJoinTurnsAcrossAHole() {
        XCTAssertNotNil(RunSummary.phone(turns: phone(nil), config: FusionConfig()).phone?.rhythm)
        let broken = phone(holes: stride(from: 5.5, to: 40, by: 6).map { $0..<($0 + 0.1) })
        XCTAssertGreaterThan(broken.count, 8)
        XCTAssertNil(RunSummary.phone(turns: broken, config: FusionConfig()).phone?.rhythm)
    }

    /// The load filter follows the time that has passed, not the number of samples.
    func testTheLoadFilterKnowsTheElapsedTime() {
        func load(after gap: Double) -> Double {
            let e = SessionEngine()
            var b = BodySample()
            b.g = 3
            for i in 0..<200 { _ = e.process(t: Double(i) / 104, b, b) }
            b.g = 1
            _ = e.process(t: 199.0 / 104 + gap, b, b)
            return e.live.g
        }
        func expected(_ gap: Double) -> Double { 3 - 2 * pow(1 - exp(-2 * .pi * 3 * gap), 2) }     // two passes of 3 Hz
        XCTAssertEqual(load(after: 1.0 / 104), expected(1.0 / 104), accuracy: 1e-9)
        XCTAssertEqual(load(after: 0.1), expected(0.1), accuracy: 1e-9)
        XCTAssertEqual(load(after: 20), 1, accuracy: 1e-9)
    }

    /// The link check, the snow type and the calibration already count time. A stretch with every second reading must not pass.
    func testHalfTheReadingsAreNotEnoughForTheLink() {
        for (step, good) in [(1, true), (2, false), (10, false)] {
            var h = LinkHealth()
            for i in stride(from: 0, to: 1040, by: step) {
                let t = Double(i) / 104
                for side in Side.allCases { h.add([SensorSample(t: t, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3())], side: side, arrival: t + 0.02) }
            }
            XCTAssertEqual(h.permits(10), good, "\(step)")
        }
    }

    func testStandingStillIsMeasuredInUnbrokenTime() {
        /// Seconds until the first step of the calibration is done, `hole` s are missing after every second.
        func time(rate: Double, hole: Double) -> Double? {
            var c = Calibrator()
            var t = 0.0, since = 0.0
            while t < 30 {
                var s = SensorSample(t: t, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3())
                s.lowRate = rate < 50
                _ = c.process(s, speed: 0)
                if c.phase == .ride { return t }
                t += 1 / rate; since += 1 / rate
                if since >= 1 { since = 0; t += hole }
            }
            return nil
        }
        XCTAssertEqual(time(rate: 104, hole: 0) ?? 0, 1.5, accuracy: 0.05)
        XCTAssertEqual(time(rate: 10, hole: 0) ?? 0, 1.5, accuracy: 0.15)       // not after 156 samples
        XCTAssertNil(time(rate: 104, hole: 0.2))                                 // never 1.5 s without a hole
    }

    func testTheSnowTypeNeedsHalfASecondWithoutAHole() {
        func snow(_ times: [Double]) -> Snow {
            var m = MotionAnalyzer()
            for t in times { m.sample(t, 0, UInt16(90 << 8 | 25), UInt16(90 << 8 | 25)) }
            return m.snow
        }
        XCTAssertEqual(snow((0..<60).map { Double($0) / 104 }), .grip)
        XCTAssertEqual(snow((0..<40).map { Double($0) / 104 }), .unknown)
        XCTAssertEqual(snow((0..<60).map { Double($0) / 10 }), .unknown)
    }
}
