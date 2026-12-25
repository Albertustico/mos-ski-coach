import XCTest
@testable import MosBLE
@testable import MosFusion

/// What a measurement, a side check and a warning belong to (N111, N117, N120, N149, N156, N160). Calculated samples, no real sensor.
final class ProvenanceTests: XCTestCase {
    private func standing(_ t: Double) -> SensorSample { SensorSample(t: t, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3()) }
    private func riding(_ t: Double) -> SensorSample {
        let phase = Double.pi * t, roll = 30 * sin(phase) * rad
        let r = Mat3(Vec3(1, 0, 0), Vec3(0, cos(roll), -sin(roll)), Vec3(0, sin(roll), cos(roll)))
        return SensorSample(t: t, q: Quat(matrix: r), acc: r.transposed * Vec3(0, 0, 9.81),
                            gyro: Vec3(30 * rad * .pi * cos(phase), 0, 0) + r.transposed * Vec3(0, 0, -40 * sin(phase) * rad))
    }

    // MARK: calibration of each sample

    /// Stands, then rides. Returns the first measured time and the first that may be rated.
    private func begin(batch: Int, shift: Int, first: Side, stored: Bool, late: Int = 0) -> (seen: Double?, sure: Double?) {
        var config = FusionConfig()
        config.stillSeconds = 5
        let e = SessionEngine(config: config)
        if stored { for side in Side.allCases { e.restoreCalibration(MountCalibration(rBS: .identity, theta0: 0), side: side) } }
        let still = stored ? 4.0 : 8.0, seconds = stored ? 6.0 : 40.0
        let all = (0..<Int(seconds * 104)).map { i -> SensorSample in
            let t = Double(i) / 104
            var s = t < still ? standing(t) : riding(t - still)
            s.t = t
            return s
        }
        _ = e.location(LocationFix(t: 0, lat: 47, lon: 12, speed: 0, course: -1, accuracy: 4))
        var from = 0, waiting: [[SensorSample]] = [], seen: Double?, sure: Double?
        func note() {
            for p in e.buffer {
                if seen == nil { seen = p.t }
                if sure == nil, p.left.quality == .measured, p.right.quality == .measured { sure = p.t }
            }
        }
        while from < all.count {
            let to = min(all.count, from == 0 && shift > 0 && batch > 1 ? shift : from + batch), part = Array(all[from..<to])
            // one position for every packet, also when the samples come one by one
            if from % 4 == shift % 4 || from == 0 { _ = e.location(LocationFix(t: part[0].t, lat: 47 - part[0].t * 1e-4, lon: 12, speed: part[0].t < still ? 0 : 8, course: 180, accuracy: 4)) }
            _ = e.sensor(part, side: first)
            waiting.append(part)
            if waiting.count > late * 4 / batch { _ = e.sensor(waiting.removeFirst(), side: first == .left ? .right : .left) }
            note()
            from = to
        }
        return (seen, sure)
    }

    func testPacketsDoNotCarryTheCalibrationBackInTime() throws {
        for stored in [false, true] {
            for shift in 0..<4 {
                for first in Side.allCases {
                    for late in [0, 3] {
                        let exact = begin(batch: 1, shift: shift, first: first, stored: stored, late: late)
                        let packets = begin(batch: 4, shift: shift, first: first, stored: stored, late: late)
                        XCTAssertEqual(try XCTUnwrap(packets.sure), try XCTUnwrap(exact.sure), accuracy: 1e-9, "stored \(stored), shift \(shift), \(first), late \(late)")
                        XCTAssertEqual(try XCTUnwrap(packets.seen), try XCTUnwrap(exact.seen), accuracy: 1e-9, "stored \(stored), shift \(shift), \(first), late \(late)")
                    }
                }
            }
        }
    }

    // MARK: preferences

    /// The choice of the rider changes the hint, not the numbers that the classifier and with it the score use.
    func testIceSensitivityIsNoMeasurement() {
        var strong = MotionAnalyzer(), weak = MotionAnalyzer()
        for i in 0...130 {
            strong.sample(Double(i) / 100, 0, 0x8019, 0x8019, sensitivity: 1.4)
            weak.sample(Double(i) / 100, 0, 0x8019, 0x8019, sensitivity: 0.6)
        }
        XCTAssertEqual(strong.snow, .hard)
        XCTAssertEqual(weak.snow, .grip)
        XCTAssertNotNil(strong.energyMG)
        XCTAssertEqual(strong.energyMG, weak.energyMG)
        XCTAssertEqual(strong.crossings, weak.crossings)
    }

    // MARK: iPhone

    /// Position and height go on without motion data. They do not prove that turns can be seen.
    func testThePhoneWithoutMotionDataIsStale() {
        let e = SessionEngine(phone: true)
        func way(_ t: Double) {
            _ = e.barometer(altitude: 2000 - 3 * t, t: t)
            _ = e.location(LocationFix(t: t, lat: 47 - t * 1e-4, lon: 12, speed: 11, course: 180, accuracy: 4))
        }
        func moves(_ t: Double) { _ = e.phone(PhoneSample(t: t, gravity: Vec3(0, -1, 0), rotation: Vec3(0, -0.7 * sin(.pi * t / 1.2), 0), acceleration: Vec3(0, -1, 0))) }
        way(0)
        XCTAssertFalse(e.live.stale)
        way(2)
        XCTAssertTrue(e.live.stale, "never any motion data")
        for i in 200..<3000 { if i % 100 == 0 { way(Double(i) / 100) }; moves(Double(i) / 100) }
        XCTAssertFalse(e.live.stale)
        XCTAssertEqual(e.live.state, .run)
        let far = e.live.distance
        for t in 30..<36 { way(Double(t)) }
        XCTAssertTrue(e.live.stale)
        XCTAssertGreaterThan(e.live.distance, far)
        moves(36)
        XCTAssertFalse(e.live.stale)
    }

    // MARK: side check

    private func engine() -> SessionEngine { let e = SessionEngine(); e.enforceQuality = true; return e }
    private func move(_ e: SessionEngine, from t: Double, left: Double, right: Double? = 0.05) {
        for (side, rate) in [(Side.left, left as Double?), (.right, right)] {
            guard let rate else { continue }
            _ = e.sensor((0..<4).map { var s = standing(t + Double($0) / 104); s.gyro = Vec3(rate + Double($0) * 1e-3, 0, 0); return s }, side: side)
        }
    }

    func testSideCheck() throws {
        let e = engine()
        var ticket = try XCTUnwrap(e.beginSideCheck())
        XCTAssertNil(e.beginSideCheck(), "one at a time")
        move(e, from: 1, left: 0.05, right: 2)
        XCTAssertEqual(e.endSideCheck(ticket), .swapped)
        XCTAssertTrue(e.wrongSide)
        // a silent sensor did not stand still
        ticket = try XCTUnwrap(e.beginSideCheck())
        move(e, from: 2, left: 2, right: nil)
        XCTAssertEqual(e.endSideCheck(ticket), .unknown)
        XCTAssertTrue(e.wrongSide, "the doubt stays")
        ticket = try XCTUnwrap(e.beginSideCheck())
        move(e, from: 3, left: 2)
        XCTAssertEqual(e.endSideCheck(ticket), .correct)
        XCTAssertFalse(e.wrongSide)
        XCTAssertNil(e.endSideCheck(ticket), "only once")
        XCTAssertNil(SessionEngine(phone: true).beginSideCheck())
    }

    /// The end of a check that was cancelled must change nothing, also when the next one is already running.
    func testACancelledSideCheckSaysNothing() throws {
        let cancel: [(String, (SessionEngine) -> Void)] = [
            ("pause", { _ = $0.pause(); $0.resume() }), ("calibration", { $0.recalibrate() }), ("sensor lost", { $0.cancelSideCheck() }),
            ("setting off", { e in
                for i in 0..<40 where e.live.state == .pause {
                    let t = 2 + Double(i)
                    _ = e.barometer(altitude: 2000 - 3 * t, t: t)
                    _ = e.location(LocationFix(t: t, lat: 47 - t * 1e-4, lon: 12, speed: 11, course: 180, accuracy: 4))
                }
                XCTAssertEqual(e.live.state, .run)
            })]
        for (name, stop) in cancel {
            let e = engine()
            let old = try XCTUnwrap(e.beginSideCheck())
            move(e, from: 1, left: 0.05, right: 2)
            stop(e)
            XCTAssertFalse(e.checksSides, name)
            guard e.live.state == .pause else { XCTAssertNil(e.beginSideCheck(), name); XCTAssertNil(e.endSideCheck(old), name); XCTAssertFalse(e.wrongSide); continue }
            let new = try XCTUnwrap(e.beginSideCheck(), name)
            XCTAssertNil(e.endSideCheck(old), name)
            XCTAssertFalse(e.wrongSide, name)
            move(e, from: 50, left: 2)
            XCTAssertEqual(e.endSideCheck(new), .correct, name)
        }
        let e = engine()
        _ = e.pause()
        XCTAssertNil(e.beginSideCheck(), "nothing arrives in a pause")
    }

    // MARK: warnings

    func testAWarningEndsWithItsOwnCause() {
        var p = SensorProblems()
        p.status(.right, of: .left)
        XCTAssertNotNil(p.text)
        p.status(.right, of: .right)
        XCTAssertNotNil(p.text, "the right sensor says nothing about the left one")
        p.bluetooth = "Bluetooth is off."
        XCTAssertEqual(p.text, "Bluetooth is off.")
        p.bluetooth = nil
        XCTAssertNotNil(p.text, "Bluetooth is back, the side is still wrong")
        p.status(.left, of: .left)
        XCTAssertNil(p.text)
        p.status(.left, of: .right)
        p.forget(.left)
        XCTAssertNotNil(p.text)
        p.forget(.right)
        XCTAssertNil(p.text)
    }
}
