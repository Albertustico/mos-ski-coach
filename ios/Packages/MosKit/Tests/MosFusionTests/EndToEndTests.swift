import Foundation
import XCTest
@testable import MosBLE
@testable import MosFusion

/// Simulated ski day with crooked mounting and gyro offset, encoded as real BLE packets.
final class EndToEndTests: XCTestCase {
    /// R_WB for yaw (left positive), roll (right edge positive), in degrees.
    private func attitude(yaw: Double, roll: Double) -> Mat3 {
        let cy = cos(yaw * rad), sy = sin(yaw * rad), cr = cos(roll * rad), sr = sin(roll * rad)
        let rz = Mat3(Vec3(cy, -sy, 0), Vec3(sy, cy, 0), Vec3(0, 0, 1))
        let rx = Mat3(Vec3(1, 0, 0), Vec3(0, cr, -sr), Vec3(0, sr, cr))
        return rz * rx
    }

    private func put(_ v: Double, _ d: inout [UInt8]) {
        let i = UInt16(bitPattern: Int16(clamp(v.rounded(), -32768, 32767)))
        d.append(UInt8(i & 0xFF)); d.append(UInt8(i >> 8))
    }

    private func packet(seq: Int, samples: [(t: Double, q: Quat, a: Vec3, w: Vec3)]) -> Data {
        let ms = UInt32(samples[0].t * 1000)
        var d: [UInt8] = [UInt8(seq & 0xFF), UInt8(seq >> 8 & 0xFF)]
        d += (0..<4).map { UInt8(ms >> (8 * UInt32($0)) & 0xFF) }
        d += [2, 4]     // the sensor knows the offset of its gyroscope
        for s in samples {
            for v in [s.q.w, s.q.x, s.q.y, s.q.z] { put(v * 16384, &d) }
            for v in [s.a.x, s.a.y, s.a.z] { put(v / (0.488e-3 * 9.80665), &d) }
            for v in [s.w.x, s.w.y, s.w.z] { put(v * deg / 0.070, &d) }
        }
        return Data(d)
    }

    func testFullDay() {
        let engine = SessionEngine()
        let z = Vec3(0.2, -0.3, 0.9).unit
        let mounts: [Side: Mat3] = [
            .left: MountCalibration.matrix(x: Vec3(1, 0.4, 0), z: z),
            .right: MountCalibration.matrix(x: Vec3(-0.8, 0.5, 0.1), z: Vec3(-0.1, 0.2, 1)),   // mounted backwards
        ]
        let offset = Vec3(0.03, -0.02, 0.01)
        let dt = MosProtocol.streamPeriod

        // 0-5 s standing, then 60 turns of 1 s, then 60 s in the lift
        func roll(_ t: Double) -> Double { t < 5 || t > 65 ? 0 : 40 * sin(.pi * (t - 5)) }
        func yaw(_ t: Double) -> Double { t < 5 || t > 65 ? 0 : 25 * cos(.pi * (t - 5)) }   // turning right while leaning right

        var events: [SessionEngine.Event] = []
        var queue: [Side: [(t: Double, q: Quat, a: Vec3, w: Vec3)]] = [.left: [], .right: []]
        var seq = 0, nextGps = 0.0, course = 180.0
        var i = 0
        while Double(i) * dt < 125 {
            let t = Double(i) * dt
            let rWB = attitude(yaw: yaw(t), roll: roll(t))
            // body rates from finite differences
            let e = 1e-4
            let dR = rWB.transposed * attitude(yaw: yaw(t + e), roll: roll(t + e))
            let w = Vec3(dR.r2.y - dR.r1.z, dR.r0.z - dR.r2.x, dR.r1.x - dR.r0.y) * (1 / (2 * e))
            let a = rWB.transposed * Vec3(0, 0, 9.81)
            for side in Side.allCases {
                let m = mounts[side]!
                let toS = m.transposed
                queue[side]!.append((t, Quat(matrix: rWB * m), toS * a, toS * w + offset))
                if queue[side]!.count == 4 {
                    let p = MosProtocol.decodeImu(packet(seq: seq, samples: queue[side]!))!
                    events += engine.sensor(p.samples, side: side)
                    queue[side] = []
                    seq += 1
                }
            }
            if t >= nextGps {
                nextGps += 1
                let moving = t >= 5 && t < 65
                course = 180 - yaw(t)
                let alt = t < 65 ? 1800 - max(0, t - 5) * 3 : 1620 + (t - 65) * 2
                events += engine.barometer(altitude: alt, t: t)
                events += engine.location(LocationFix(t: t, lat: 47.5 - t * 8e-5, lon: 12.2, speed: moving ? 10 : (t < 5 ? 0 : 5), course: course))
            }
            i += 1
        }

        var calibrated: [Side: Mat3] = [:], finished: [FinishedRun] = [], states: [SkiState] = []
        for e in events {
            switch e {
            case .calibrated(let s, let m): calibrated[s] = m.rBS
            case .runFinished(let r): finished.append(r)
            case .state(let s, _): states.append(s)
            case .slipped(let s): XCTFail("false slip warning \(s)")
            default: break
            }
        }
        for side in Side.allCases {
            let m = calibrated[side] ?? .identity
            XCTAssertLessThan(m.r0.angle(to: mounts[side]!.r0), 3, "\(side) long axis")
            XCTAssertLessThan(m.r2.angle(to: mounts[side]!.r2), 1, "\(side) vertical axis")
        }
        XCTAssertEqual(states, [.run, .lift])
        XCTAssertEqual(finished.count, 1)
        let s = finished[0].summary
        XCTAssertGreaterThan(s.turnCount, 35)
        XCTAssertEqual(s.medianEdge, 40, accuracy: 1.5)
        XCTAssertGreaterThan(s.edgeSimilarity, 95)
        XCTAssertGreaterThan(s.parallelism, 95)
        XCTAssertEqual(s.rollRate, 125.7, accuracy: 4)
        XCTAssertNotNil(s.msi)
        XCTAssertEqual(s.topSpeed, 10, accuracy: 0.1)
        XCTAssertEqual(s.descent, 150, accuracy: 40)
        XCTAssertFalse(finished[0].track.isEmpty)
        print("simulated run:", s.turnCount, "turns, MSI", s.msi ?? -1)
    }

    func testSlipIsDetected() {
        var c = Calibrator()
        c.restore(MountCalibration(rBS: MountCalibration.matrix(x: Vec3(1, 0, 0), z: Vec3(0, 0, 1)), theta0: 0))
        var n = 0                       // the clock goes on from turn to turn, otherwise it is a gap
        func turn(axis: Vec3) -> Calibrator.Event? {
            defer { n += 104 }
            for i in 0..<104 {
                let w = axis * (2 * cos(.pi * Double(i) / 104))
                _ = c.process(SensorSample(t: Double(n + i) / 104, q: Quat(), acc: Vec3(0, 0, 15), gyro: w), speed: 8)
            }
            return c.turnFinished()
        }
        XCTAssertNil(turn(axis: Vec3(cos(5 * rad), sin(5 * rad), 0)))
        for _ in 0..<2 {
            XCTAssertNil(turn(axis: Vec3(cos(15 * rad), sin(15 * rad), 0)))
            XCTAssertTrue(c.slipSuspected)
        }
        XCTAssertEqual(turn(axis: Vec3(cos(15 * rad), sin(15 * rad), 0)), .slipped)
        XCTAssertEqual(c.phase, .stand)
    }

    func testCalibrationAndStatusCoding() {
        let m = MountCalibration(rBS: MountCalibration.matrix(x: Vec3(1, 0.4, 0), z: Vec3(0.2, -0.3, 0.9)), theta0: 1.5)
        let d = MosProtocol.encode(m)
        XCTAssertEqual(d.count, 40)
        let back = MosProtocol.decodeCalibration(d)
        XCTAssertEqual(back?.theta0 ?? 0, 1.5, accuracy: 1e-6)
        XCTAssertLessThan(back?.rBS.r0.angle(to: m.rBS.r0) ?? 99, 0.01)
        XCTAssertNil(MosProtocol.decodeCalibration(MosProtocol.encode(MountCalibration(rBS: .identity, theta0: 0))))
        let st = MosProtocol.decodeStatus(Data([1, 1, 0, 0xF6, 0x10, 0x0F, 1, 2]))
        XCTAssertEqual(st?.side, .right)
        XCTAssertEqual(st?.temperature, -10)
        XCTAssertEqual(st?.millivolts, 3856)
        XCTAssertEqual(st?.batteryLow, true)
        XCTAssertEqual(MosProtocol.Command.timeSync(0x01020304).data, Data([3, 4, 3, 2, 1]))
        XCTAssertNil(MosProtocol.decodeImu(Data(count: 87)))
    }

    func testPairing() {
        var p = SamplePairer()
        func s(_ t: Double) -> SensorSample { SensorSample(t: t, q: Quat(), acc: Vec3(), gyro: Vec3()) }
        XCTAssertTrue(p.add((0..<8).map { s(Double($0) * 0.0096) }, side: .left).isEmpty)
        let pairs = p.add((0..<8).map { s(Double($0) * 0.0096 + 0.004) }, side: .right)
        XCTAssertGreaterThanOrEqual(pairs.count, 7)
        XCTAssertTrue(pairs.allSatisfy { abs($0.0.t - $0.1.t) <= 0.006 })
        p.reset()
        XCTAssertTrue(p.add([s(1)], side: .left).isEmpty)
        XCTAssertTrue(p.add([s(2)], side: .right).isEmpty)
    }
}
