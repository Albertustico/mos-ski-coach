import XCTest
@testable import MosBLE
@testable import MosFusion

/// Damaged calibrations, a sensor clock that jumps and gaps next to an unreliable time (audit A10 to A12).
final class TransportTests: XCTestCase {
    // MARK: calibration

    private let sound = MountCalibration(rBS: MountCalibration.matrix(x: Vec3(1, 0.4, 0), z: Vec3(0.2, -0.3, 0.9)), theta0: 1.5)

    private var damaged: [MountCalibration] {
        func m(_ a: [Double], _ theta0: Double = 0) -> MountCalibration { MountCalibration(rBS: Mat3(array: a)!, theta0: theta0) }
        return [m([1, 0, 0, 0, 0, 0, 0, 0, 1]),             // singular
                m([1, 0, 0, 0, -1, 0, 0, 0, 1]),            // mirrored
                m([1, 0, 0, 0, 0, 1, 0, 0, 1]),             // second row equals the third
                m([1, 0, 0, 0, 2, 0, 0, 0, 1]),
                m([0, 1, 0, 0, 1, 0, 0, 0, 1]),
                MountCalibration(rBS: sound.rBS, theta0: 400)]
    }

    func testOnlyARotationIsACalibration() throws {
        let back = try XCTUnwrap(MosProtocol.decodeCalibration(MosProtocol.encode(sound)))
        for (a, b) in zip(back.rBS.array, sound.rBS.array) { XCTAssertEqual(a, b, accuracy: 1e-6) }
        for (i, c) in damaged.enumerated() { XCTAssertNil(MosProtocol.decodeCalibration(MosProtocol.encode(c)), "\(i)") }
        XCTAssertNil(MosProtocol.decodeCalibration(MosProtocol.encode(MountCalibration(rBS: sound.rBS, theta0: .nan))))
    }

    func testADamagedStoredCalibrationAsksForANewOne() {
        let s = SensorSample(t: 1, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3())
        for (i, m) in (damaged + [MountCalibration(rBS: sound.rBS, theta0: .nan)]).enumerated() {
            var c = Calibrator()
            c.restore(m)
            XCTAssertNil(c.mount, "\(i)")
            XCTAssertNotEqual(c.phase, .done, "\(i)")
            XCTAssertNil(c.body(s), "\(i)")
        }
        var c = Calibrator()
        c.restore(sound)
        XCTAssertNotNil(c.body(s))
    }

    /// Two good rows are not enough: of all whole-numbered middle rows only the one that completes the rotation may pass, on every way
    /// a mounting can come in (N177). The base is turned, so that the factory default is not among them.
    func testTheMiddleRowIsCheckedOnEveryWayIn() throws {
        let day = Date(timeIntervalSince1970: 1_798_000_000), base = sound.rBS
        let s = SensorSample(t: 1, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3())
        var passed: [[Int]] = []
        for a in -3...3 { for b in -3...3 { for c in -3...3 {
            let row = base.r0 * Double(a) + base.r1 * Double(b) + base.r2 * Double(c)
            let m = MountCalibration(rBS: Mat3(base.r0, row, base.r2), theta0: 0)
            var k = Calibrator()
            k.restore(m)
            let record = MountRecord(side: .left, sensor: "A", firmware: "2.2", revision: 0, confirmed: day, mount: m)
            let stored = try JSONDecoder().decode(MountRecord.self, from: JSONEncoder().encode(record))
            let ways = [MosProtocol.decodeCalibration(MosProtocol.encode(m)) != nil, k.body(s) != nil,
                        stored.refusal(side: .left, sensor: "A", firmware: "2.2", revision: 0, now: day) == nil]
            XCTAssertEqual(Set(ways).count, 1, "\(a) \(b) \(c)")
            if ways[0] { passed.append([a, b, c]) }
        } } }
        XCTAssertEqual(passed, [[0, 1, 0]])
        // real mountings survive the rounding to Float
        for i in 0..<1000 {
            let u = Double(i), x = Vec3(sin(u), cos(1.7 * u), sin(2.3 * u + 1)), z = Vec3(cos(0.9 * u), sin(1.3 * u + 2), 1.2)
            guard x.cross(z).norm > 0.05 else { continue }
            XCTAssertNotNil(MosProtocol.decodeCalibration(MosProtocol.encode(MountCalibration(rBS: MountCalibration.matrix(x: x, z: z), theta0: 0))), "\(i)")
        }
    }

    // MARK: clock

    private func packet(_ k: Int, at t: Double, seq: Int? = nil) -> MosProtocol.ImuPacket {
        .init(seq: UInt16(truncatingIfNeeded: seq ?? k), still: false, biasKnown: true, freefall: false, samples: (0..<4).map {
            SensorSample(t: t + Double($0) / 104, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3())
        })
    }

    /// 40 good packets with 20 ms delay, then the sensor clock is off by `jump` until packet `until`. No sync arrives.
    private func link(jump: Double, until: Int = 160, count: Int = 220) -> [(needsSync: Bool, uncertain: Bool)] {
        var clock = PacketClock()
        return (0..<count).map { k in
            let t = 10 + Double(k) * 4 / 104, off = k >= 40 && k < until ? jump : 0
            let p = clock.align(packet(k, at: t + off, seq: k + 65_500), arrival: t + 3.0 / 104 + 0.02)
            return (clock.needsSync, p.samples.allSatisfy(\.clockUncertain))
        }
    }

    func testAClockThatNeedsASyncIsNeverTrusted() {
        for jump in [-3, -2, -1, -0.3, -0.05, 0.05, 0.3, 1.1, 2, 3] {
            let rows = link(jump: jump)
            XCTAssertFalse(rows[39].uncertain)
            XCTAssertTrue(rows[40..<160].allSatisfy { !$0.needsSync || $0.uncertain }, "\(jump) s")
            // back on the phone time it has to prove itself again before it counts
            if abs(jump) > 0.1 { XCTAssertTrue(rows[160..<180].allSatisfy(\.uncertain), "\(jump) s") }
            XCTAssertFalse(rows[219].uncertain, "\(jump) s")
        }
    }

    func testAnOldDelayDoesNotVouchForANewClock() {
        // 0.5 s late is no reason for `needsSync`, but the delay of the old clock says nothing about this one
        XCTAssertTrue(link(jump: -0.5)[41..<160].allSatisfy(\.uncertain))
    }

    // MARK: gaps

    func testNoBridgeNextToAnUnreliableClock() {
        for (first, second) in [(false, false), (true, false), (false, true), (true, true)] {
            var recovery = PacketRecovery()
            var a = packet(1, at: 1), b = packet(3, at: 1 + 8.0 / 104)
            for i in 0..<4 { a.samples[i].clockUncertain = first; b.samples[i].clockUncertain = second }
            _ = recovery.accept(a)
            let out = recovery.accept(b)
            XCTAssertEqual(out.filter(\.reconstructed).count, first || second ? 0 : 4)
            XCTAssertEqual(out.suffix(4).map(\.clockUncertain), b.samples.map(\.clockUncertain))
        }
    }

    func testNoBridgeFromABrokenOrientation() {
        var recovery = PacketRecovery()
        var a = packet(1, at: 1)
        a.samples[3].q = Quat(0, 0, 0, 0)
        _ = recovery.accept(a)
        XCTAssertEqual(recovery.accept(packet(3, at: 1 + 8.0 / 104)).count, 4)
    }
}
