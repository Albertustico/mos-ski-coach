import Foundation
import XCTest
@testable import MosBLE
@testable import MosFusion

final class StickTests: XCTestCase {
    func testStatus() throws {
        let v2 = Data([1,2,1,249,0x10,0x0e,1,2,20])
        let s = try XCTUnwrap(MosProtocol.decodeStatus(v2))
        XCTAssertEqual(s.side,.right)
        XCTAssertEqual(s.temperature,-7)
        XCTAssertEqual(s.millivolts,3600)
        XCTAssertEqual(s.battery,20)
        XCTAssertTrue(s.batteryLow)
        XCTAssertNil(MosProtocol.decodeStatus(v2.dropLast())?.battery)
        XCTAssertNil(MosProtocol.decodeStatus(Data([2,2,1,0,0,0,1,0])))
    }
    func testSidesAndSkew() {
        XCTAssertEqual(SideCheck.resolve(left:1,right:0.1),.correct)
        XCTAssertEqual(SideCheck.resolve(left:0.1,right:1),.swapped)
        XCTAssertEqual(SideCheck.resolve(left:1,right:0.9),.unknown)
        for delay in [0.005,0.04] {
            var health = LinkHealth()
            for i in 0..<104 {
                let t = Double(i)/104
                let s = SensorSample(t:t,q:Quat(),acc:Vec3(0,0,9.81),gyro:Vec3())
                health.add([s],side:.left,arrival:t+0.02)
                health.add([s],side:.right,arrival:t+0.02+delay)
            }
            XCTAssertEqual(health.permits(1),delay < 0.03)
            XCTAssertFalse(health.permits(2))
        }
    }
    func testTwentyRestartedLinks() throws {
        var recovery = PacketRecovery()
        for _ in 0..<20 {
            recovery = PacketRecovery()
            var b = Data(repeating:0,count:88)
            b[7] = 4
            let packet = try XCTUnwrap(MosProtocol.decodeImu(b))
            XCTAssertEqual(recovery.accept(packet).count,4)
            XCTAssertTrue(recovery.accept(packet).isEmpty)
        }
    }
}
