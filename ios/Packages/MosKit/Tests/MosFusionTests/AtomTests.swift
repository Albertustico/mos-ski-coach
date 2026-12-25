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

    /// The vibration sits in the lowest bit of the 16 orientation values. Every word comes back, and the bits turn the orientation by
    /// less than 0.03 degrees and touch nothing else. A repeated measurement stays a repeated one, whatever the vibration says (N174).
    func testVibrationIsNoNewMeasurement() throws {
        func packet(_ k: Int, _ word: UInt16, turning: Int16) -> Data {
            var b = [UInt8](repeating: 0, count: 88)
            b[0] = UInt8(k & 255); b[1] = UInt8(k >> 8); b[6] = 130; b[7] = 4
            let ms = UInt32(k * 4 * 1000 / 104)
            for i in 0..<4 { b[2 + i] = UInt8(ms >> (8 * UInt32(i)) & 255) }
            for i in 0..<4 {
                let values: [Int16] = [14188, -5000, 6000, 2300, 100, -200, 2040, turning, 3, -4]      // unit length in Q14
                for (j, v) in values.enumerated() {
                    var u = UInt16(bitPattern: v)
                    if j < 4 { u = u & ~1 | word >> UInt16(4 * i + j) & 1 }
                    b[8 + 20 * i + 2 * j] = UInt8(u & 255); b[9 + 20 * i + 2 * j] = UInt8(u >> 8)
                }
            }
            return Data(b)
        }
        let plain = try XCTUnwrap(MosProtocol.decodeImu(packet(0, 0, turning: 5)))
        for word in UInt16.min...UInt16.max {
            guard let p = MosProtocol.decodeImu(packet(0, word, turning: 5)) else { return XCTFail("\(word)") }
            var same = true
            for (a, b) in zip(p.samples, plain.samples) {
                let dot = abs(a.q.w * b.q.w + a.q.x * b.q.x + a.q.y * b.q.y + a.q.z * b.q.z)
                let turned = 2 * acos(min(1, dot / (length(a.q) * length(b.q)))) * 180 / .pi
                same = same && a.vibration == word && a.acc == b.acc && a.gyro == b.gyro && a.t == b.t && a.q.isUnit && turned < 0.03
            }
            if !same { return XCTFail("\(word)") }
        }
        // 1000 units are 70 deg/s: nobody keeps them to the last bit. 5 units are the offset of a sensor at rest.
        for (turning, stuck) in [(Int16(1000), true), (5, false)] {
            var d = FreezeDetector(config: FusionConfig()), found = false
            for k in 0..<50 {
                let p = try XCTUnwrap(MosProtocol.decodeImu(packet(k, UInt16(truncatingIfNeeded: k &* 40503), turning: turning)))
                found = d.check(p.samples, side: .left).frozenFrom != nil || found
            }
            XCTAssertEqual(found, stuck)
        }
    }
    private func length(_ q: Quat) -> Double { sqrt(q.w * q.w + q.x * q.x + q.y * q.y + q.z * q.z) }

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
