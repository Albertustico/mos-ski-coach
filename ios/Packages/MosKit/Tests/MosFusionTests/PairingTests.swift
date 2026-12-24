import Foundation
import XCTest
@testable import MosBLE
@testable import MosFusion

/// Forgetting a sensor so that a replacement can be paired. Bluetooth itself is not part of these tests.
final class PairingTests: XCTestCase {
    private var suite = "", defaults: UserDefaults!
    private let old = UUID(), new = UUID()

    override func setUpWithError() throws {
        suite = "pairing.tests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }
    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testAPairingOfAnOlderVersionIsKept() {
        defaults.set(old.uuidString, forKey: "sensor.left")
        let p = SensorPairing(defaults)
        XCTAssertEqual(p.state(.left), .paired)
        XCTAssertEqual(p.decision(for: old, name: nil), .pair(.left))       // iOS does not always know the name
        XCTAssertEqual(p.decision(for: new, name: nil), .ignore)
        XCTAssertEqual(p.decision(for: new, name: "MOS_OTHER"), .ignore)
    }

    func testTheFirstSensorIsPairedByItsName() {
        let p = SensorPairing(defaults)
        XCTAssertEqual(p.decision(for: old, name: "MOS_LEFT"), .pair(.left))
        XCTAssertEqual(p.decision(for: old, name: "MOS_RIGHT"), .pair(.right))
        XCTAssertNil(p.side(of: old))               // what iOS restores is not paired by its name
    }

    func testAfterForgettingTheRiderChooses() {
        let p = SensorPairing(defaults)
        p.pair(old, as: .left)
        p.forget(.left)
        for p in [p, SensorPairing(defaults)] {     // also after a restart of the app
            XCTAssertEqual(p.state(.left), .awaitingReplacement)
            XCTAssertNil(p.side(of: old))
            XCTAssertEqual(p.decision(for: old, name: "MOS_LEFT"), .offer(.left))
            XCTAssertEqual(p.decision(for: new, name: "MOS_LEFT"), .offer(.left))
            XCTAssertEqual(p.decision(for: old, name: nil), .ignore)
        }
        p.pair(new, as: .left)
        XCTAssertEqual(p.state(.left), .paired)
        XCTAssertNil(p.side(of: old))
        XCTAssertEqual(p.side(of: new), .left)
        XCTAssertEqual(p.decision(for: old, name: "MOS_LEFT"), .ignore)
    }

    func testAnEarlierOldSensorDoesNotComeBackEither() {
        let p = SensorPairing(defaults), third = UUID()
        p.pair(old, as: .left); p.forget(.left)
        p.pair(new, as: .left); p.forget(.left)
        XCTAssertEqual(p.decision(for: old, name: "MOS_LEFT"), .offer(.left))
        p.pair(third, as: .left)
        XCTAssertEqual(p.decision(for: old, name: "MOS_LEFT"), .ignore)
        XCTAssertEqual(p.decision(for: new, name: "MOS_LEFT"), .ignore)
    }

    func testTheOtherSideStaysPaired() {
        let p = SensorPairing(defaults)
        p.pair(old, as: .left); p.pair(new, as: .right)
        p.forget(.left)
        XCTAssertEqual(p.side(of: new), .right)
        XCTAssertEqual(p.state(.right), .paired)
        XCTAssertEqual(p.decision(for: new, name: "MOS_LEFT"), .pair(.right))      // never offered for a second side
    }

    func testTheOldSensorCanBeChosenAgain() {
        let p = SensorPairing(defaults)
        p.pair(old, as: .right)
        p.forget(.right)
        p.forget(.right)            // a second time changes nothing
        XCTAssertEqual(p.forgotten(.right), old)
        p.pair(old, as: .right)
        XCTAssertEqual(p.state(.right), .paired)
        XCTAssertNil(p.forgotten(.right))
    }

    // MARK: late callbacks (N21)

    /// A connected sensor.
    private func ready(_ id: UUID) -> LinkGate {
        var g = LinkGate()
        XCTAssertTrue(g.claim(id)); XCTAssertTrue(g.link(id)); XCTAssertEqual(g.open(id), true)
        return g
    }

    func testLateCallbacksOfTheOldSensorDoNotTouchTheNewOne() throws {
        var g = ready(old)
        g.release(connected: true)
        XCTAssertFalse(g.accepts(old))              // before the disconnect has arrived
        XCTAssertTrue(g.claim(new)); XCTAssertTrue(g.link(new)); XCTAssertEqual(g.open(new), true)
        let ticket = try XCTUnwrap(g.ticket)
        XCTAssertFalse(g.link(old))
        XCTAssertNil(g.open(old))
        XCTAssertFalse(g.accepts(old))
        XCTAssertEqual(g.end(old), .left)
        XCTAssertEqual(g.end(old), .foreign)
        XCTAssertEqual(g.phase, .ready)
        XCTAssertTrue(g.accepts(new))
        XCTAssertTrue(g.isValid(ticket))
    }

    func testAPlannedReconnectionIsVoidAfterForgetting() throws {
        var g = ready(old)
        XCTAssertEqual(g.end(old), .ours)
        let planned = try XCTUnwrap(g.ticket)
        XCTAssertTrue(g.isValid(planned))
        g.release(connected: false)
        XCTAssertNil(g.ticket)
        XCTAssertFalse(g.isValid(planned))
        XCTAssertTrue(g.claim(new))
        XCTAssertFalse(g.isValid(planned))
        // the same sensor again is a new pairing as well
        g.release(connected: false)
        XCTAssertTrue(g.claim(old))
        XCTAssertFalse(g.isValid(planned))
    }

    func testTheSameSensorWaitsForTheEndOfItsOldConnection() {
        var g = ready(old)
        g.release(connected: true)
        XCTAssertFalse(g.claim(old))
        XCTAssertEqual(g.end(old), .left)
        XCTAssertTrue(g.claim(old))
        XCTAssertEqual(g.phase, .waiting)
        // without Bluetooth that end is never reported
        g = ready(old)
        g.release(connected: true)
        g.bluetoothLost()
        XCTAssertTrue(g.claim(old))
    }

    func testValuesCountOnlyWhileConnected() {
        var g = LinkGate()
        XCTAssertTrue(g.claim(old))
        XCTAssertFalse(g.claim(new))                // the side is taken
        XCTAssertFalse(g.accepts(old))
        XCTAssertNil(g.open(old))
        XCTAssertTrue(g.link(old))
        XCTAssertEqual(g.open(old), true)
        XCTAssertEqual(g.open(old), false)          // looked up twice, still the same connection
        XCTAssertEqual(g.end(old), .ours)
        XCTAssertFalse(g.accepts(old))
        XCTAssertTrue(g.link(old))
        XCTAssertEqual(g.open(old), true)
        g.bluetoothLost()
        XCTAssertFalse(g.accepts(old))
        XCTAssertTrue(g.owns(old))
    }

    func testTheStatusHasToShowTheRightSensor() {
        var status = MosProtocol.decodeStatus(Data([1, 2, 2, 249, 0xD6, 0x0D, 1, 2, 27]))!       // right, 2.2
        var i = SensorInfo()
        i.epoch = 3
        i.take(status, as: .right, at: 10)
        XCTAssertFalse(i.imuError)
        XCTAssertEqual(i.power?.epoch, 3)
        XCTAssertEqual(i.battery, 27)
        i.take(status, as: .left, at: 15)
        XCTAssertTrue(i.imuError)                   // its readings are not used
        XCTAssertNil(i.power); XCTAssertNil(i.battery)
        status.firmware = "3.0"
        i.take(status, as: .right, at: 20)
        XCTAssertTrue(i.imuError)
    }

    func testTheReplacementNeedsItsOwnMounting() {
        let memory = MountMemory(defaults)
        let mount = MountCalibration(rBS: MountCalibration.matrix(x: Vec3(1, 0.4, 0), z: Vec3(0.2, -0.3, 0.9)), theta0: 0)
        for side in Side.allCases { memory.save(mount, side: side, sensor: old.uuidString, firmware: "2.2") }
        XCTAssertNotNil(memory.mount(side: .left, sensor: old.uuidString, firmware: "2.2"))
        XCTAssertNil(memory.mount(side: .left, sensor: new.uuidString, firmware: "2.2"))
        memory.remounted(.left)
        XCTAssertNil(memory.mount(side: .left, sensor: old.uuidString, firmware: "2.2"))      // also if the old one is chosen again
        XCTAssertNotNil(memory.mount(side: .right, sensor: old.uuidString, firmware: "2.2"))
    }

    func testTheReplacementStartsWithoutTheWarningsOfTheOldSensor() {
        func low(_ t: Double, _ side: Side) -> BatterySnapshot {
            BatterySnapshot(side: side, epoch: 1, receivedAt: t, millivolts: 3480, percent: 18, flaggedLow: true)
        }
        var w = BatteryWatch()
        for t in [0.0, 5, 10] { w.add(low(t, .left)); w.add(low(t, .right)) }
        w.due(at: 10).forEach { w.acknowledge($0) }
        w.forget(.left)
        XCTAssertTrue(w.isClear(.left))
        XCTAssertFalse(w.isClear(.right))
        // the new one is empty too: that is a new warning
        for t in [20.0, 25, 30] { w.add(low(t, .left)) }
        XCTAssertEqual(w.due(at: 30).map(\.side), [.left])
    }

    func testSkippedReadingsAreNotZeroBeforeAnythingWasChecked() {
        var i = SensorInfo()
        XCTAssertEqual(i.timeGapText, "Skipped readings: not checked yet")
        i.packets = 1
        XCTAssertEqual(i.timeGapText, "Skipped readings: not checked yet")
        i.packets = 2
        XCTAssertEqual(i.timeGapText, "Skipped readings: none noticed")
        i.timeGaps = 1
        XCTAssertEqual(i.timeGapText, "Skipped readings: 1 time")
        i.timeGaps = 3
        XCTAssertEqual(i.timeGapText, "Skipped readings: 3 times")
    }
}
