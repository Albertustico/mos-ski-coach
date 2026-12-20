import Foundation
import XCTest
@testable import MosBLE
@testable import MosFusion

final class AtomTests: XCTestCase {
    func testEmbeddedIndex() throws {
        var b = [UInt8](repeating: 0, count: 88)
        b[7] = 4
        let word: UInt16 = 0x9835
        for j in 0..<16 { b[8 + 20 * (j / 4) + 2 * (j % 4)] = UInt8(word >> j & 1) }
        XCTAssertNil(MosProtocol.decodeImu(Data(b))?.samples.first?.vibration)
        b[6] = 136
        let p = try XCTUnwrap(MosProtocol.decodeImu(Data(b)))
        XCTAssertEqual(p.samples.last?.vibration, word)
        XCTAssertEqual(p.samples[3].t, 0.3, accuracy: 1e-6)
    }

    func testLiftPairing() {
        var p = SamplePairer()
        var a = SensorSample(t: 1, q: Quat(), acc: Vec3(), gyro: Vec3())
        a.lowRate = true
        _ = p.add([a], side: .left)
        a.t += 0.045
        XCTAssertEqual(p.add([a], side: .right).count, 1)
    }

    func testDualMotion() {
        var a = MotionAnalyzer()
        for i in 0...60 { a.sample(Double(i)/100, Double(i)-30, 0x9835, 0x9835) }
        XCTAssertEqual(a.transitionMS, 200)
        XCTAssertEqual(a.snow, .hard)
        var m = TurnMetrics()
        m.maxEdge = 40
        a.turn(m)
        m.isRight = false
        m.maxEdge = 32
        a.turn(m)
        XCTAssertEqual(a.symmetry, 80)
        a.sample(2, 0, nil, nil)
        XCTAssertNil(a.transitionMS)
        XCTAssertEqual(a.snow, .unknown)
    }
}
