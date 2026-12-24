import Foundation
import XCTest
@testable import MosBLE
@testable import MosFusion

/// N52: connected, ready for commands and measuring are different things. No radio in it, only what the app concludes from what it observed.
final class SensorLinkTests: XCTestCase {
    private let status = MosProtocol.Status(side: .left, firmware: "2.2", temperature: 5, battery: 80, millivolts: 3900, state: 0,
                                            imuError: false, batteryLow: false, flashError: false)
    private func packet(slow: Bool = false) -> MosProtocol.ImuPacket {
        var s = SensorSample(t: 0, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3(0, 0, 0))
        s.lowRate = slow
        return .init(seq: 0, still: false, biasKnown: true, freefall: false, samples: Array(repeating: s, count: 4))
    }
    private func ready() -> SensorInfo {
        var i = SensorInfo()
        i.connected = true
        i.take(status, as: .left, at: 0)
        i.link.subscribed = true
        return i
    }

    func testStepsOfOneSensor() {
        var i = SensorInfo()
        XCTAssertEqual(i.stage, .searching)
        i.connected = true
        XCTAssertEqual(i.stage, .connected)
        i.link.subscribed = true
        XCTAssertEqual(i.stage, .connected, "nothing has shown yet that it is the right sensor")
        i = ready()
        XCTAssertEqual(i.stage, .ready)
        i.link.subscribed = false
        XCTAssertEqual(i.stage, .connected, "a status alone promises no motion data")
        i = ready()
        i.link.stream(true)
        XCTAssertEqual(i.stage, .ready, "asked for, nothing known yet")
        i.take(status, as: .left, at: 5)
        for _ in 0..<130 { i.link.received(packet()) }
        i.take(status, as: .left, at: 10)
        XCTAssertEqual(i.stage, .measuring)
        for _ in 0..<100 { i.link.received(packet()) }
        i.take(status, as: .left, at: 15)
        XCTAssertEqual(i.stage, .incomplete)
        XCTAssertEqual(i.linkText, "76 % of the motion data arrived.")
        i.take(status, as: .left, at: 20)
        XCTAssertEqual(i.stage, .silent)
        i.link.stream(false)
        XCTAssertEqual(i.stage, .ready)
        XCTAssertNil(i.linkText)
    }

    /// On the lift the sensor sends ten readings a second, and that is complete.
    func testTheSlowRateIsComplete() {
        var i = ready()
        i.link.stream(true)
        i.take(status, as: .left, at: 5)
        for _ in 0..<13 { i.link.received(packet(slow: true)) }
        i.take(status, as: .left, at: 10)
        XCTAssertEqual(i.stage, .measuring)
    }

    /// Every status arrives and every packet is cut off, as it would be with a small radio link: connected, but no measurement.
    func testUnreadableMessagesAreCountedAndProveNothing() {
        var i = ready()
        i.link.stream(true)
        i.take(status, as: .left, at: 5)
        XCTAssertNil(MosProtocol.decodeImu(Data(count: 20)))
        for _ in 0..<130 { i.link.unreadable(20) }
        i.take(status, as: .left, at: 10)
        XCTAssertEqual(i.stage, .silent)
        XCTAssertTrue(i.stage.warns)
        XCTAssertEqual(i.linkText, "0 % of the motion data arrived. 130 unreadable messages, the last one with 20 bytes.")
    }

    func testAWrongSideIsAnError() {
        var i = ready()
        i.take(status, as: .right, at: 5)
        XCTAssertEqual(i.stage, .faulty)
    }
}
