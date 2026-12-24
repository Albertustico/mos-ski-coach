import Foundation
import XCTest
@testable import MosFusion

/// To which sensor and attachment a mounting belongs, and what may change it (N07, N09). Calculated samples, no real sensor.
final class MountTests: XCTestCase {
    private let mount = MountCalibration(rBS: MountCalibration.matrix(x: Vec3(1, 0.4, 0), z: Vec3(0.2, -0.3, 0.9)), theta0: 0)
    private let day = Date(timeIntervalSince1970: 1_798_000_000)

    // MARK: record

    func testARecordOnlyFitsItsOwnSensorSideAndAttachment() {
        let r = MountRecord(side: .left, sensor: "A", firmware: "2.2", revision: 3, confirmed: day, mount: mount)
        func refusal(_ side: Side = .left, _ sensor: String = "A", _ fw: String = "2.2", _ revision: Int = 3, after s: Double = 60) -> MountRecord.Refusal? {
            r.refusal(side: side, sensor: sensor, firmware: fw, revision: revision, now: day.addingTimeInterval(s))
        }
        XCTAssertNil(refusal())
        XCTAssertNil(refusal(after: 0))
        XCTAssertEqual(refusal(.right), .otherSide)
        XCTAssertEqual(refusal(.left, "B"), .otherSensor)
        XCTAssertEqual(refusal(.left, "A", "2.3"), .otherFirmware)
        XCTAssertEqual(refusal(.left, "A", "2.2", 4), .remounted)
        XCTAssertEqual(refusal(after: -1), .fromTheFuture)
        XCTAssertEqual(refusal(after: 3 * 3600), .tooOld)
        var other = r
        other.contract += 1
        XCTAssertEqual(other.refusal(side: .left, sensor: "A", firmware: "2.2", revision: 3, now: day), .otherContract)
        for m in [MountCalibration(rBS: .identity, theta0: 0), MountCalibration(rBS: mount.rBS, theta0: .nan)] {
            let bad = MountRecord(side: .left, sensor: "A", firmware: "2.2", revision: 3, confirmed: day, mount: m)
            XCTAssertEqual(bad.refusal(side: .left, sensor: "A", firmware: "2.2", revision: 3, now: day), .damaged)
        }
    }

    func testMemory() throws {
        let name = "mount.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let memory = MountMemory(defaults)
        // what older versions stored has no sensor and is not used
        defaults.set(Data(#"{"date":0}"#.utf8), forKey: "plus2.mount.left")
        XCTAssertNil(memory.mount(side: .left, sensor: "A", firmware: "2.2", now: day))
        memory.save(mount, side: .left, sensor: "A", firmware: "2.2", now: day)
        XCTAssertEqual(memory.mount(side: .left, sensor: "A", firmware: "2.2", now: day), mount)
        XCTAssertNil(memory.mount(side: .left, sensor: "B", firmware: "2.2", now: day))
        XCTAssertNil(memory.mount(side: .right, sensor: "A", firmware: "2.2", now: day))
        memory.remounted(.left)
        XCTAssertNil(memory.record(.left))
        XCTAssertNil(defaults.data(forKey: "plus2.mount.left"))
        XCTAssertEqual(memory.revision(.left), 1)
        XCTAssertEqual(memory.revision(.right), 0)
        memory.save(MountCalibration(rBS: .identity, theta0: 0), side: .left, sensor: "A", firmware: "2.2", now: day)
        XCTAssertNil(memory.record(.left))
    }

    // MARK: confirmation while standing

    /// Boot tilted by `roll` and `pitch` against the calibrated position, turning about the vertical with `turning` deg/s.
    private func sample(_ t: Double, roll: Double = 0, pitch: Double = 0, turning: Double = 0, offset: Vec3 = Vec3(), seen: Bool = true) -> SensorSample {
        let r = roll * rad, p = pitch * rad, a = (seen ? turning * t : 0) * rad
        let rx = Mat3(Vec3(1, 0, 0), Vec3(0, cos(r), -sin(r)), Vec3(0, sin(r), cos(r)))
        let ry = Mat3(Vec3(cos(p), 0, sin(p)), Vec3(0, 1, 0), Vec3(-sin(p), 0, cos(p)))
        let rz = Mat3(Vec3(cos(a), -sin(a), 0), Vec3(sin(a), cos(a), 0), Vec3(0, 0, 1))
        let q = rz * (ry * rx) * mount.rBS
        return SensorSample(t: t, q: Quat(matrix: q), acc: q.transposed * Vec3(0, 0, 9.81), gyro: q.transposed * Vec3(0, 0, turning * rad) + offset)
    }
    @discardableResult
    private func feed(_ c: inout Calibrator, from: Double, seconds: Double, speed: Double? = 0, _ s: (Double) -> SensorSample) -> [Calibrator.Event] {
        (0..<Int(seconds * 104)).compactMap { c.process(s(from + Double($0) / 104), speed: speed) }
    }

    func testAStoredMountingCountsOnlyAfterStandingStill() {
        var c = Calibrator()
        c.restore(mount)
        XCTAssertFalse(c.isConfirmed)
        XCTAssertLessThan(c.progress, 1)
        XCTAssertEqual(c.body(sample(0))?.quality, .doubtful)
        XCTAssertEqual(feed(&c, from: 0, seconds: 1.5) { self.sample($0) }, [])
        XCTAssertEqual(feed(&c, from: 1.5, seconds: 1.5) { self.sample($0) }, [.calibrated])
        XCTAssertEqual(c.body(sample(3))?.quality, .measured)
        XCTAssertEqual(c.progress, 1)
        XCTAssertEqual(c.mount, mount)
    }

    func testAnotherTiltIsNotConfirmed() {
        for (roll, pitch) in [(12.0, 0.0), (-12, 0), (0, 12), (0, -12), (7, 7)] {
            var c = Calibrator()
            c.restore(mount)
            XCTAssertEqual(feed(&c, from: 0, seconds: 12) { self.sample($0, roll: roll, pitch: pitch) }, [], "\(roll) \(pitch)")
            XCTAssertFalse(c.isConfirmed)
            XCTAssertEqual(c.phase, .done)          // it may also be the slope: later on level ground it can still agree
            XCTAssertEqual(feed(&c, from: 12, seconds: 3) { self.sample($0) }, [.calibrated])
        }
    }

    func testMovingDoesNotConfirm() {
        var c = Calibrator()
        c.restore(mount)
        XCTAssertEqual(feed(&c, from: 0, seconds: 10, speed: 9) { self.sample($0) }, [])
        XCTAssertFalse(c.isConfirmed)
    }

    func testAfterALongAbsenceTheMountingIsCheckedAgain() {
        var c = Calibrator()
        c.restore(mount, confirmed: true)
        feed(&c, from: 0, seconds: 1) { self.sample($0) }
        feed(&c, from: 6, seconds: 1) { self.sample($0) }
        XCTAssertTrue(c.isConfirmed)                // too short to take the sensor off and put it on again
        feed(&c, from: 30, seconds: 1) { self.sample($0) }
        XCTAssertFalse(c.isConfirmed)
        XCTAssertEqual(c.body(sample(31))?.quality, .doubtful)
        XCTAssertEqual(feed(&c, from: 31, seconds: 3) { self.sample($0) }, [.calibrated])
    }

    /// The whole engine with a remembered mounting: `stand` s without movement, then a descent with turns of 1 s.
    private func session(stand: Double, tilted: Double = 0, away: Range<Double>? = nil) -> (turns: [TurnMetrics], confirmed: [Double], run: FinishedRun?) {
        var config = FusionConfig()
        config.minTurn = 0.4
        let e = SessionEngine(config: config)
        e.enforceQuality = true
        for side in Side.allCases { e.restoreCalibration(MountCalibration(rBS: .identity, theta0: 0), side: side) }
        var turns: [TurnMetrics] = [], confirmed: [Double] = [], run: FinishedRun?
        func take(_ events: [SessionEngine.Event], _ t: Double) {
            for x in events {
                switch x {
                case .turn(let m): turns.append(m)
                case .calibrated: confirmed.append(t)
                case .runFinished(let r): run = r
                default: break
                }
            }
        }
        let tilt = Mat3(Vec3(1, 0, 0), Vec3(0, cos(tilted * rad), -sin(tilted * rad)), Vec3(0, sin(tilted * rad), cos(tilted * rad)))
        for i in 0..<Int((stand + 40) * 104) {
            let t = Double(i) / 104
            if away?.contains(t) != true {
                for side in Side.allCases {
                    var s = t < stand ? standing(t) : riding(t - stand)
                    s.t = t
                    if t < stand { s.q = Quat(matrix: tilt); s.acc = tilt.transposed * Vec3(0, 0, 9.81) }
                    e.health.add([s], side: side, arrival: t + 0.02)
                    take(e.sensor([s], side: side), t)
                }
            }
            if i % 104 == 0 {
                let ridden = max(0, t - stand)
                take(e.barometer(altitude: 2000 - 3 * ridden, t: t), t)
                take(e.location(LocationFix(t: t, lat: 47 - ridden * 6 * 9e-6, lon: 12, speed: t < stand ? 0 : 6, course: 180, accuracy: 4)), t)
            }
        }
        take(e.finish(), stand + 40)
        return (turns, confirmed, run)
    }

    func testARememberedMountingRatesTurnsOnlyAfterItWasConfirmed() throws {
        let good = session(stand: 4)
        XCTAssertEqual(good.confirmed.count, 2)
        XCTAssertNotNil(good.run?.summary.altoIQ)
        for bad in [session(stand: 0.5), session(stand: 4, tilted: 15)] {
            XCTAssertTrue(bad.confirmed.isEmpty)
            XCTAssertGreaterThan(bad.turns.count, 20)
            XCTAssertTrue(bad.turns.allSatisfy { $0.reliable == false && $0.quality == nil })
            XCTAssertNil(try XCTUnwrap(bad.run).summary.altoIQ)
        }
        // gone for 12 s in the descent: the turns after it are not rated, because the sensor may sit differently
        let gone = session(stand: 4, away: 20..<32)
        XCTAssertTrue(gone.turns.contains { $0.end < 20 && $0.reliable == true })
        XCTAssertFalse(gone.turns.contains { $0.start > 32 && $0.reliable == true })
    }

    // MARK: evidence

    /// Legs that roll about the long axis `x` of the sensor, with the matching turn rate.
    private func riding(_ t: Double, axis: Vec3 = Vec3(1, 0, 0)) -> SensorSample {
        let phase = Double.pi * t
        let roll = 30 * sin(phase) * rad
        let m = MountCalibration.matrix(x: axis, z: Vec3(0, 0, 1))
        let r = Mat3(Vec3(1, 0, 0), Vec3(0, cos(roll), -sin(roll)), Vec3(0, sin(roll), cos(roll))) * m
        let world = Vec3(0, 0, -40 * sin(phase) * rad)
        return SensorSample(t: t, q: Quat(matrix: r), acc: r.transposed * Vec3(0, 0, 9.81),
                            gyro: m.transposed * Vec3(30 * rad * .pi * cos(phase), 0, 0) + r.transposed * world)
    }
    private func standing(_ t: Double) -> SensorSample { SensorSample(t: t, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3()) }
    private func started() -> Calibrator {
        var c = Calibrator()
        feed(&c, from: 0, seconds: 2) { self.standing($0) }
        XCTAssertEqual(c.phase, .ride)
        return c
    }

    func testCalibrationNeedsOneUnbrokenStretch() {
        var whole = started()
        XCTAssertTrue(feed(&whole, from: 2, seconds: 8, speed: 8) { self.riding($0) }.contains(.calibrated))
        XCTAssertTrue(whole.isConfirmed)
        // 4 s, then 3 s without data, then 4 s: neither part is enough by itself
        var cut = started()
        feed(&cut, from: 2, seconds: 4, speed: 8) { self.riding($0) }
        let before = cut.progress
        feed(&cut, from: 9, seconds: 0.1, speed: 8) { self.riding($0) }
        XCTAssertLessThan(cut.progress, before)
        XCTAssertFalse(feed(&cut, from: 9.1, seconds: 4, speed: 8) { self.riding($0) }.contains(.calibrated))
        XCTAssertEqual(cut.phase, .ride)
        // away for so long that it may sit differently: from the beginning, also the vertical
        var gone = started()
        feed(&gone, from: 2, seconds: 4, speed: 8) { self.riding($0) }
        feed(&gone, from: 30, seconds: 6, speed: 8) { self.riding($0) }
        XCTAssertEqual(gone.phase, .stand)
        XCTAssertNil(gone.mount)
    }

    func testAnUncertainClockTeachesNothing() {
        var c = started()
        feed(&c, from: 2, seconds: 8, speed: 8) { t in
            var s = self.riding(t)
            s.clockUncertain = t > 5 && t < 5.1
            return s
        }
        XCTAssertEqual(c.phase, .ride)
        var d = Calibrator()
        feed(&d, from: 0, seconds: 6) { t in var s = self.standing(t); s.clockUncertain = true; return s }
        XCTAssertEqual(d.phase, .stand)
    }

    func testARejectedTurnDoesNotMoveTheMounting() {
        func after(trusted: Bool, broken: Bool = false) -> Calibrator {
            var c = Calibrator()
            c.restore(MountCalibration(rBS: MountCalibration.matrix(x: Vec3(1, 0, 0), z: Vec3(0, 0, 1)), theta0: 0), confirmed: true)
            for k in 0..<4 {
                feed(&c, from: Double(k), seconds: 1, speed: 8) { t in
                    var s = self.riding(t, axis: Vec3(cos(15 * rad), sin(15 * rad), 0))
                    s.afterTimeGap = broken && abs(t - Double(k) - 0.5) < 0.004
                    return s
                }
                _ = c.turnFinished(trusted: trusted)
            }
            return c
        }
        XCTAssertEqual(after(trusted: true).phase, .stand)          // three turns that agree: slipped
        for c in [after(trusted: false), after(trusted: true, broken: true)] {
            XCTAssertEqual(c.phase, .done)
            XCTAssertFalse(c.slipSuspected)
            XCTAssertEqual(c.mount?.rBS.r0, Vec3(1, 0, 0))
        }
    }

    // MARK: gyroscope offset

    func testSlowTurningIsNoOffset() {
        for speed in [2.0, 8, 12] {
            var c = Calibrator()
            // a true turn is also in the orientation
            feed(&c, from: 0, seconds: 8) { self.sample($0, turning: speed) }
            XCTAssertEqual(c.gyroBias, Vec3(), "\(speed)")
            XCTAssertEqual(c.phase, .stand)
            // an offset is not
            feed(&c, from: 8, seconds: 4) { self.sample($0, turning: speed, seen: false) }
            XCTAssertEqual(c.gyroBias.norm * deg, speed, accuracy: 0.01)
            XCTAssertEqual(c.phase, .ride)
        }
    }

    func testAStoredMountingLearnsNoTurnAsOffsetEither() {
        var c = Calibrator()
        c.restore(mount)
        feed(&c, from: 0, seconds: 10) { self.sample($0, turning: 2.5) }
        XCTAssertEqual(c.gyroBias, Vec3())
        XCTAssertFalse(c.isConfirmed)
    }

    func testAnOffsetBeyondTheSensorIsRefused() {
        var c = Calibrator()
        feed(&c, from: 0, seconds: 6) { t in var s = self.sample(t, turning: 40, seen: false); s.still = true; return s }
        XCTAssertEqual(c.gyroBias, Vec3())
        XCTAssertEqual(c.phase, .stand)
    }

    func testTwoHalvesOfAStandstillAreNotOne() {
        var c = Calibrator()
        for k in 0..<4 { feed(&c, from: Double(k) * 1.2, seconds: 1) { t in var s = self.standing(t); s.still = true; return s } }
        XCTAssertEqual(c.phase, .stand)
    }
}
