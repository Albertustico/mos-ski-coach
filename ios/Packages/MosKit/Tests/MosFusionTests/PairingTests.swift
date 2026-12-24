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
        XCTAssertEqual(p.paired(.left), old)
        XCTAssertEqual(p.side(of: old, name: nil), .left)       // iOS does not always know the name
        XCTAssertNil(p.side(of: new, name: nil))
        XCTAssertNil(p.side(of: new, name: "MOS_OTHER"))
    }

    func testAForgottenSensorDoesNotComeBackBeforeItsReplacement() {
        let p = SensorPairing(defaults)
        p.pair(old, as: .left)
        p.forget(.left)
        XCTAssertEqual(p.state(.left), .awaitingReplacement)
        XCTAssertNil(p.side(of: old, name: "MOS_LEFT"))
        XCTAssertNil(p.side(of: old, name: nil))
        XCTAssertNil(SensorPairing(defaults).side(of: old, name: "MOS_LEFT"))       // also after a restart of the app
        XCTAssertEqual(p.side(of: new, name: "MOS_LEFT"), .left)
        p.pair(new, as: .left)
        XCTAssertEqual(p.state(.left), .paired)
        XCTAssertNil(p.side(of: old, name: "MOS_LEFT"))
    }

    func testTheOtherSideStaysPaired() {
        let p = SensorPairing(defaults)
        p.pair(old, as: .left); p.pair(new, as: .right)
        p.forget(.left)
        XCTAssertEqual(p.paired(.right), new)
        XCTAssertEqual(p.side(of: new, name: "MOS_RIGHT"), .right)
        XCTAssertEqual(p.state(.right), .paired)
    }

    func testTheOldSensorCanBeUsedAgain() {
        let p = SensorPairing(defaults)
        p.pair(old, as: .right)
        p.forget(.right)
        p.forget(.right)            // a second time changes nothing
        XCTAssertEqual(p.forgotten(.right), old)
        p.readmit(.right)
        XCTAssertEqual(p.state(.right), .unpaired)
        XCTAssertEqual(p.side(of: old, name: "MOS_RIGHT"), .right)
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
