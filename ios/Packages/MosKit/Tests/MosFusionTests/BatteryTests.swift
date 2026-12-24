import Foundation
import XCTest
@testable import MosBLE
@testable import MosFusion

/// Battery state of the sensors (N03). Status packets are made here, nothing was measured on a sensor.
final class BatteryTests: XCTestCase {
    private func snapshot(_ percent: Int?, at t: Double, side: Side = .left, epoch: Int = 1, mv: Int? = nil, flag: Bool? = nil) -> BatterySnapshot {
        BatterySnapshot(side: side, epoch: epoch, receivedAt: t, millivolts: mv ?? 3300 + 9 * (percent ?? 50), percent: percent,
                        flaggedLow: flag ?? ((percent ?? 100) <= 20))
    }
    private func info(_ s: BatterySnapshot?, epoch: Int = 1, connected: Bool = true) -> SensorInfo {
        var i = SensorInfo()
        i.connected = connected; i.epoch = epoch; i.power = s
        return i
    }

    func testAStatusPacketBecomesASnapshot() throws {
        let status = try XCTUnwrap(MosProtocol.decodeStatus(Data([1, 2, 2, 249, 0xD6, 0x0D, 1, 2, 27])))      // 3542 mV
        let s = BatterySnapshot(status, epoch: 4, receivedAt: 12)
        XCTAssertEqual([s.millivolts, s.percent, s.epoch], [3542, 27, 4])
        XCTAssertEqual(s.side, .right)
        XCTAssertEqual(s.quality, .estimated)
        XCTAssertEqual(s.level, .low)               // the sensor's own flag counts although 27 % alone would not
    }

    func testAFailedMeasurementIsNotAnEmptyBattery() {
        for mv in [0, 2999, 4301, 65535] {
            let s = snapshot(0, at: 0, mv: mv, flag: true)
            XCTAssertNil(s.percent); XCTAssertNil(s.millivolts); XCTAssertNil(s.level)
            XCTAssertFalse(s.flaggedLow)
            XCTAssertEqual(info(s).batteryReading(at: 1), .unknown)
        }
        XCTAssertEqual(snapshot(nil, at: 0).quality, .voltageOnly)
        XCTAssertNil(snapshot(nil, at: 0).level)
        XCTAssertEqual(snapshot(nil, at: 0, flag: true).level, .low)
        XCTAssertNil(snapshot(101, at: 0).percent)
    }

    func testLevels() {
        for (p, level) in [(100, BatterySnapshot.Level.normal), (21, .normal), (20, .low), (11, .low), (10, .critical), (0, .critical)] {
            XCTAssertEqual(snapshot(p, at: 0).level, level, "\(p)")
        }
    }

    func testAnOldValueIsOnlyTheLastKnownOne() {
        let s = snapshot(80, at: 100)
        XCTAssertEqual(info(s).batteryReading(at: 116), .current(s))
        XCTAssertEqual(info(s).batteryReading(at: 116.1), .lastKnown(s))
        XCTAssertEqual(info(s).batteryReading(at: 99), .lastKnown(s))
        XCTAssertEqual(info(s, connected: false).batteryReading(at: 101), .lastKnown(s))
        XCTAssertEqual(info(s, epoch: 2).batteryReading(at: 101), .lastKnown(s))
        XCTAssertEqual(info(nil).batteryReading(at: 101), .unknown)
    }

    func testTheWorseSideDecidesBeforeTheRun() {
        func check(_ l: SensorInfo?, _ r: SensorInfo?) -> BatteryPreflight {
            var d: [Side: SensorInfo] = [:]
            d[.left] = l; d[.right] = r
            return BatteryPreflight(d, at: 1)
        }
        let good = info(snapshot(90, at: 0)), low = info(snapshot(15, at: 0)), empty = info(snapshot(5, at: 0))
        XCTAssertEqual(check(good, good).overall, .ready)
        XCTAssertEqual(check(good, low).overall, .low)
        XCTAssertEqual(check(low, nil).overall, .unknown)
        XCTAssertEqual(check(empty, nil).overall, .critical)
        XCTAssertEqual(check(empty, good)[.left], .critical)
        XCTAssertEqual(check(good, info(snapshot(90, at: 0), connected: false))[.right], .unknown)
    }

    // MARK: warnings

    /// One status every 5 s. Every warning is acknowledged at once.
    private func warnings(_ percent: [Int], side: Side = .left) -> [(index: Int, threshold: Int)] {
        var watch = BatteryWatch(), out: [(Int, Int)] = []
        for (i, p) in percent.enumerated() {
            let t = Double(i) * 5
            watch.add(snapshot(p, at: t, side: side))
            for w in watch.due(at: t) { out.append((i, w.threshold)); watch.acknowledge(w) }
        }
        return out
    }

    func testOneWarningAtEachThreshold() {
        let out = warnings([22, 21, 20, 19, 18, 17, 12, 11, 10, 9, 8, 7, 6, 5])
        XCTAssertEqual(out.map(\.threshold), [20, 10])
        XCTAssertEqual(out.map(\.index), [4, 10])
    }

    func testAShortDropUnderLoadIsNoWarning() {
        XCTAssertTrue(warnings([30, 18, 17, 25, 19, 30, 9, 9, 30]).isEmpty)
        // the voltage recovers a little: no second warning
        XCTAssertEqual(warnings([20, 20, 20, 24, 24, 24, 24, 20, 20, 20, 20]).count, 1)
        // charged and empty again
        XCTAssertEqual(warnings([20, 20, 20, 60, 60, 60, 60, 20, 20, 20, 20]).count, 2)
    }

    func testCriticalAtOnceSkipsTheFirstWarning() {
        XCTAssertEqual(warnings([9, 9, 9, 9, 15, 15, 15, 15]).map(\.threshold), [10])
    }

    func testAWarningWaitsAndNeedsACurrentValue() {
        var watch = BatteryWatch()
        for i in 0..<4 { watch.add(snapshot(15, at: Double(i) * 5)) }
        XCTAssertEqual(watch.due(at: 16).map(\.side), [.left])
        XCTAssertEqual(watch.due(at: 20).map(\.percent), [15])
        XCTAssertTrue(watch.due(at: 60).isEmpty)                // sensor gone
        watch.add(snapshot(15, at: 70, epoch: 2))
        XCTAssertEqual(watch.due(at: 70).count, 1)              // back, and nobody was told yet
        watch.acknowledge(watch.due(at: 70)[0])
        XCTAssertTrue(watch.due(at: 71).isEmpty)
    }

    func testValuesOfDifferentConnectionsConfirmNothing() {
        var watch = BatteryWatch()
        for i in 0..<6 { watch.add(snapshot(15, at: Double(i) * 5, epoch: i / 2)) }
        XCTAssertTrue(watch.due(at: 26).isEmpty)
        // the same packet again is no second proof, a failed measurement in between ends the row
        var same = BatteryWatch()
        for _ in 0..<5 { same.add(snapshot(15, at: 5)) }
        XCTAssertTrue(same.due(at: 6).isEmpty)
        for (i, mv) in [nil, nil, 0, nil, nil].enumerated() { same.add(snapshot(15, at: 10 + Double(i) * 5, mv: mv)) }
        XCTAssertEqual(same.due(at: 31).count, 1)               // 5, 10, 15 were enough
    }

    func testBothSidesWarnByThemselves() {
        var watch = BatteryWatch()
        for i in 0..<3 { for side in Side.allCases { watch.add(snapshot(side == .left ? 9 : 19, at: Double(i) * 5, side: side)) } }
        XCTAssertEqual(watch.due(at: 11).map(\.threshold), [10, 20])
        watch.acknowledge(watch.due(at: 11)[0])
        XCTAssertEqual(watch.due(at: 11).map(\.side), [.right])
    }

    // MARK: sleep

    func testNoSleepWhileRecording() {
        for c in [MosProtocol.Command.sleep, .biasCalibration] {
            XCTAssertFalse(MosProtocol.allows(c, recording: true))
            XCTAssertTrue(MosProtocol.allows(c, recording: false))
        }
        for c in [MosProtocol.Command.start, .stop, .timeSync(1), .blink, .liftMode(true), .outputRate(104)] {
            XCTAssertTrue(MosProtocol.allows(c, recording: true))
        }
    }

    func testTheNoticeStaysUntilTheSensorWasCharged() {
        var watch = BatteryWatch(), t = 0.0
        func add(_ percent: Int, _ n: Int = 3) {
            for _ in 0..<n {
                t += 5
                watch.add(BatterySnapshot(side: .right, epoch: 1, receivedAt: t, millivolts: 3700, percent: percent, flaggedLow: percent <= 20))
            }
        }
        add(60)
        XCTAssertTrue(watch.isClear(.right))
        add(18)
        XCTAssertEqual(watch.due(at: t).map(\.sentence), ["The right sensor has about 18 percent battery left."])
        XCTAssertEqual(BatteryWatch.sentence(.left, percent: 9, connected: false), "The left sensor had about 9 percent battery left.")
        XCTAssertFalse(BatteryWatch.sentence(.left, percent: nil).contains { $0.isNumber })
        for w in watch.due(at: t) { watch.acknowledge(w) }
        add(25)
        XCTAssertFalse(watch.isClear(.right), "only relieved, not charged")
        add(9)
        XCTAssertEqual(watch.due(at: t).map(\.threshold), [10])
        add(80)
        XCTAssertTrue(watch.isClear(.right))
        XCTAssertTrue(watch.isClear(.left))
    }
}
