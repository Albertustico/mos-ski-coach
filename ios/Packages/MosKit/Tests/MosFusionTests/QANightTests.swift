import Foundation
import XCTest
@testable import MosBLE
@testable import MosFusion

/// Independent checks of the stricter data rules (N03, N07 to N10): what is damaged must not count, and what is good must keep its
/// value. Packets go the same way as in the app: clock, recovery, link check, engine. Calculated data, no real sensor.
final class QANightTests: XCTestCase {
    private struct Random {
        var s: UInt64
        mutating func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 11) / Double(1 << 53) }
    }

    private func moving(_ t: Double, _ length: Double) -> SensorSample {
        let phase = Double.pi * t / length, roll = 30 * sin(phase) * rad
        let r = Mat3(Vec3(1, 0, 0), Vec3(0, cos(roll), -sin(roll)), Vec3(0, sin(roll), cos(roll)))
        return SensorSample(t: t, q: Quat(matrix: r), acc: r.transposed * Vec3(0, 0, 9.81),
                            gyro: Vec3(30 * rad * .pi / length * cos(phase), 0, 0) + r.transposed * Vec3(0, 0, -40 * sin(phase) * rad))
    }

    private final class Ride {
        let engine: SessionEngine
        var clock: [Side: PacketClock] = [.left: .init(), .right: .init()], recovery: [Side: PacketRecovery] = [.left: .init(), .right: .init()]
        var late: [Side: Double] = [.left: 0, .right: 0]
        var turns: [TurnMetrics] = [], runs: [FinishedRun] = [], calibrated = 0
        init() {
            var config = FusionConfig()
            config.minTurn = 0.4; config.stillSeconds = 5
            engine = SessionEngine(config: config)
            engine.enforceQuality = true
            for side in Side.allCases { engine.restoreCalibration(MountCalibration(rBS: .identity, theta0: 0), side: side) }
        }
        func take(_ events: [SessionEngine.Event]) {
            for x in events {
                switch x {
                case .turn(let m): turns.append(m)
                case .runFinished(let r): runs.append(r)
                case .calibrated: calibrated += 1
                default: break
                }
            }
        }
    }

    /// Packets between two times. In `ride` the skier turns, otherwise he stands. `lost` drops a packet, `skipped` delays the sensor by
    /// readings of 10 ms that it left out.
    private func feed(_ r: Ride, _ time: Range<Double>, ride: Bool, turn: Double = 1.2, gps: Bool = true,
                      lost: (Double, Side) -> Bool = { _, _ in false }, skipped: (Double, Side) -> Bool = { _, _ in false }) {
        for k in Int((time.lowerBound * 26).rounded(.up))..<Int((time.upperBound * 26).rounded(.up)) {
            let t0 = Double(k) / 26
            for side in Side.allCases {
                if skipped(t0, side) { r.late[side]! += 0.01 }
                let samples = (0..<4).map { i -> SensorSample in
                    let t = t0 + r.late[side]! + Double(i) / 104
                    var s = ride ? moving(t - time.lowerBound, turn) : SensorSample(t: t, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3())
                    s.t = t
                    return s
                }
                if lost(t0, side) { continue }
                let p = MosProtocol.ImuPacket(seq: UInt16(truncatingIfNeeded: k), still: false, biasKnown: true, freefall: false, samples: samples)
                let arrival = samples[3].t + 0.02
                let s = r.recovery[side]!.accept(r.clock[side]!.align(p, arrival: arrival))
                r.engine.health.add(s, side: side, arrival: arrival)
                r.take(r.engine.sensor(s, side: side))
            }
            if k % 26 == 0 {
                let d = ride ? t0 - time.lowerBound : 0
                r.take(r.engine.barometer(altitude: 2000 - 3 * d, t: t0))
                if gps {
                    r.take(r.engine.location(LocationFix(t: t0, lat: 47 - d * 6 * 9e-6, lon: 12, speed: ride ? 6 : 0, course: 180, accuracy: 4)))
                }
            }
        }
    }

    private func descent(turn: Double = 1.2, lost: @escaping (Double, Side) -> Bool = { _, _ in false },
                         skipped: @escaping (Double, Side) -> Bool = { _, _ in false }) throws -> (rated: Double, run: FinishedRun) {
        let r = Ride()
        feed(r, 0..<8, ride: false)
        XCTAssertEqual(r.calibrated, 2)
        feed(r, 8..<98, ride: true, turn: turn, lost: lost, skipped: skipped)
        r.take(r.engine.finish())
        let run = try XCTUnwrap(r.runs.first)
        return (Double(run.turns.filter { $0.reliable == true }.count) / Double(run.turns.count), run)
    }

    // MARK: good runs keep their value

    /// A few readings left out by the sensor reject single turns. The other turns of the run stay as good as they were.
    func testSingleSkippedReadingsDoNotTakeTheValueOfTheWholeRun() throws {
        let r = try descent(skipped: { t, side in
            side == .left && [20.0, 41, 60, 83].contains { abs(t - $0) < 0.019 }
        })
        XCTAssertLessThan(r.rated, 0.95)
        XCTAssertGreaterThan(r.rated, 0.8)
        XCTAssertNotEqual(r.run.summary.hasGap, true)
        let score = try XCTUnwrap(AltoScore.best(r.run.turns))
        XCTAssertEqual(r.run.summary.altoIQ, score.value)
        // and nothing damaged takes part in it
        XCTAssertTrue(r.run.turns[score.turnRange].allSatisfy { $0.reliable == true })
    }

    func testSinglePacketsLostHereAndThereKeepTheRun() throws {
        for turn in [0.6, 1.2] {
            var random = Random(s: 4711)
            let r = try descent(turn: turn, lost: { _, _ in random.next() < 0.01 })
            XCTAssertNotNil(r.run.summary.altoIQ, "\(turn)")
        }
    }

    // MARK: bad ones do not

    func testABadLinkStillLeavesTheRunWithoutAValue() throws {
        var random = Random(s: 99)
        let weak = try descent(lost: { _, _ in random.next() < 0.08 })
        XCTAssertNil(weak.run.summary.altoIQ)
        XCTAssertEqual(weak.run.summary.hasGap, true)
        // one real outage: nobody knows what happened in it
        let cut = try descent(lost: { t, side in side == .right && (50..<51).contains(t) })
        XCTAssertNil(cut.run.summary.altoIQ)
        XCTAssertEqual(cut.run.summary.hasGap, true)
    }

    /// Half the packets of one boot are missing for 0.8 s. Over 10 s that is little, and both clocks fit, but the turn in it is
    /// half made up. The other boot sending everything does not help.
    func testOneBootWithHalfItsPacketsCannotCarryATurn() throws {
        for side in Side.allCases {
            var n = 0
            let r = try descent(lost: { t, s in
                guard s == side, (50..<50.8).contains(t) else { return false }
                n += 1
                return n % 2 == 0
            })
            let hit = try XCTUnwrap(r.run.turns.max { a, b in
                min(a.end, 50.8) - max(a.start, 50) < min(b.end, 50.8) - max(b.start, 50)
            })
            XCTAssertNotEqual(hit.reliable, true, "\(side)")
            XCTAssertNil(hit.quality, "\(side)")
            let far = r.run.turns.filter { $0.start > 15 && ($0.end < 49.8 || $0.start > 51) }
            XCTAssertFalse(far.isEmpty)
            XCTAssertTrue(far.allSatisfy { $0.reliable == true }, "\(side)")
        }
    }

    func testARunWithFaultsInMostTurnsHasNoValue() throws {
        let r = try descent(skipped: { t, _ in t > 30 && Int((t * 26).rounded()) % 26 == 0 })
        XCTAssertLessThan(r.rated, 0.5)
        XCTAssertNil(r.run.summary.altoIQ)
        XCTAssertEqual(r.run.summary.hasGap, true)
    }

    // MARK: pause

    /// After a longer pause the mounting has to be seen once at rest, then the next run counts as before.
    func testAfterAPauseTheMountingIsConfirmedAgain() {
        for (rest, stand, rated) in [(60.0, 4.0, true), (60, 0.5, false), (5, 0.5, true)] {
            let r = Ride()
            feed(r, 0..<8, ride: false)
            feed(r, 8..<48, ride: true)
            r.take(r.engine.pause())
            XCTAssertNotNil(r.runs.first?.summary.altoIQ)
            feed(r, 48..<(48 + rest), ride: false)
            r.engine.resume()
            let go = 48 + rest + stand
            feed(r, (48 + rest)..<go, ride: false)
            r.turns = []
            feed(r, go..<(go + 50), ride: true)
            r.take(r.engine.finish())
            XCTAssertGreaterThan(r.turns.count, 20)
            XCTAssertEqual(r.runs.last?.summary.altoIQ != nil, rated, "\(rest) \(stand)")
            if !rated { XCTAssertTrue(r.turns.allSatisfy { $0.reliable == false }) }
        }
    }

    /// Faults of one run say nothing about the next one.
    func testTheNextRunStartsClean() throws {
        let r = Ride()
        feed(r, 0..<8, ride: false)
        feed(r, 8..<48, ride: true, skipped: { t, _ in Int((t * 26).rounded()) % 26 == 0 })
        r.take(r.engine.pause()); r.engine.resume()
        feed(r, 48..<54, ride: false)
        feed(r, 54..<104, ride: true)
        r.take(r.engine.finish())
        XCTAssertEqual(r.runs.count, 2)
        XCTAssertNil(r.runs.first?.summary.altoIQ)
        XCTAssertNotNil(r.runs.last?.summary.altoIQ)
    }

    // MARK: missing GPS

    func testWithoutGPSNoStyleIsNamed() {
        let r = Ride()
        feed(r, 0..<8, ride: false)
        feed(r, 8..<60, ride: true, gps: false)
        r.take(r.engine.finish())
        XCTAssertTrue(r.turns.allSatisfy { $0.prediction == nil })
        XCTAssertNil(r.engine.live.knownSpeed)
        for run in r.runs { XCTAssertNil(run.summary.altoIQ) }
    }

    // MARK: battery

    func testAnUnknownBatteryIsNeitherEmptyNorFull() {
        var watch = BatteryWatch(), info = SensorInfo()
        info.connected = true; info.epoch = 2
        for i in 0..<10 {
            let s = BatterySnapshot(side: .left, epoch: 2, receivedAt: Double(i) * 5, millivolts: 0, percent: 0, flaggedLow: true)
            watch.add(s); info.power = s
        }
        XCTAssertTrue(watch.due(at: 45).isEmpty)
        XCTAssertTrue(watch.isClear(.left))
        XCTAssertEqual(info.batteryReading(at: 45), .unknown)
        XCTAssertEqual(BatteryPreflight([.left: info], at: 45).overall, .unknown)
        // a low value from before a reconnect is not current, and three packets of two connections are no confirmation
        let old = BatterySnapshot(side: .left, epoch: 1, receivedAt: 44, millivolts: 3400, percent: 11, flaggedLow: true)
        info.power = old
        XCTAssertEqual(info.batteryReading(at: 45), .lastKnown(old))
        var other = BatteryWatch()
        for (epoch, t) in [(1, 0.0), (1, 5), (2, 10), (2, 15)] {
            other.add(BatterySnapshot(side: .left, epoch: epoch, receivedAt: t, millivolts: 3400, percent: 11, flaggedLow: true))
        }
        XCTAssertTrue(other.due(at: 16).isEmpty)
    }
}
