import Foundation
import XCTest
@testable import MosBLE
@testable import MosFusion

/// Simulated radio link. The delays are assumptions about Bluetooth on the iPhone, not measurements.
final class PacketClockTests: XCTestCase {
    private struct Random: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s }
        mutating func delay(_ r: ClosedRange<Double>) -> Double { Double.random(in: r, using: &self) }
    }
    private struct Row { var arrival, truth: Double; var raw, aligned: MosProtocol.ImuPacket }

    /// `ppm`: crystal error. `lostSyncs`: these syncs do not reach the sensor.
    private func link(seed: UInt64, seconds: Double, ppm: Double, delay: ClosedRange<Double> = 0.002...0.032,
                      lostSyncs: Set<Int> = [], uptime: Double = 5000) -> [Row] {
        var random = Random(s: seed), clock = PacketClock(), rows: [Row] = []
        func device(_ t: Double) -> Double { uptime + t * (1 + ppm * 1e-6) }
        var offset = 0.0, sync = 0, applyAt = 0.0, pending: Double?
        var free = 0.0
        for k in 0..<Int(seconds * 26) {
            let start = Double(k) * 4 / 104 + 0.1, end = start + 3.0 / 104
            if end >= Double(sync) * 30 {
                clock.syncSent(at: max(Double(sync) * 30, 0))
                if !lostSyncs.contains(sync) {
                    applyAt = Double(sync) * 30 + random.delay(delay)
                    pending = Double(sync) * 30 - device(applyAt)
                }
                sync += 1
            }
            if let p = pending, start >= applyAt { offset = p; pending = nil }
            // 2.5 ms sampling grid and whole milliseconds, as in the firmware
            let stamp = ((device((start / 0.0025).rounded(.up) * 0.0025) + offset) * 1000).rounded(.down) / 1000
            let samples = (0..<4).map { SensorSample(t: stamp + Double($0) / 104, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3()) }
            let p = MosProtocol.ImuPacket(seq: UInt16(truncatingIfNeeded: k + 65_000), still: false, biasKnown: true, freefall: false, samples: samples)
            free = max(free, end + random.delay(delay))       // packets stay in order
            rows.append(Row(arrival: free, truth: end, raw: p, aligned: clock.align(p, arrival: free)))
        }
        return rows
    }

    private func skew(_ l: [Row], _ r: [Row], _ time: (Row) -> Double) -> [Double] {
        zip(l, r).map { (time($0) - $0.truth) - (time($1) - $1.truth) }
    }

    /// The sensor counts milliseconds in 32 bits, that is 49.7 days. The clock of the phone goes on.
    func testTheClockGoesOnWhenTheMillisecondsStartAgain() throws {
        let wrap = 4_294_967.296
        for turns in [0.0, 1, 2] {
            var clock = PacketClock(), recovery = PacketRecovery(), last = -Double.infinity, trusted = 0
            for k in -60..<120 {
                let start = max(turns, 0.001) * wrap + Double(k) * 4 / 104, arrival = start + 3.0 / 104 + 0.02
                let stamp = UInt32(truncatingIfNeeded: Int64((start * 1000).rounded()))
                var bytes = Data(count: 88), seq = UInt16(truncatingIfNeeded: k)
                withUnsafeBytes(of: &seq) { bytes.replaceSubrange(0..<2, with: $0) }
                withUnsafeBytes(of: stamp.littleEndian) { bytes.replaceSubrange(2..<6, with: $0) }
                bytes[6] = 130; bytes[7] = 4
                for i in 0..<4 { bytes[9 + 20 * i] = 64 }       // upright
                let rows = recovery.accept(clock.align(try XCTUnwrap(MosProtocol.decodeImu(bytes)), arrival: arrival))
                XCTAssertEqual(rows.count, 4)
                XCTAssertGreaterThan(rows[0].t, last)
                last = rows[3].t
                XCTAssertEqual(last, arrival, accuracy: 0.003)
                if k >= 0, !clock.needsSync, !rows.contains(where: \.clockUncertain) { trusted += 1 }
            }
            XCTAssertEqual(trusted, 120, "\(turns)")
        }
    }

    func testBothSidesShareOneClock() {
        var before: [Double] = [], after: [Double] = []
        for seed in 1...20 as ClosedRange<UInt64> {
            let l = link(seed: seed * 7919, seconds: 200, ppm: 40), r = link(seed: seed * 104_729, seconds: 200, ppm: -40)
            let good = zip(l, r).map { !$0.aligned.samples[3].clockUncertain && !$1.aligned.samples[3].clockUncertain }
            XCTAssertGreaterThan(good.filter { $0 }.count, l.count * 98 / 100)
            before += skew(l, r) { $0.raw.samples[3].t }
            after += zip(skew(l, r) { $0.aligned.samples[3].t }, good).filter(\.1).map(\.0)
            for side in [l, r] {
                for (a, b) in zip(side, side.dropFirst()) {
                    XCTAssertGreaterThan(b.aligned.samples[0].t, a.aligned.samples[3].t)
                }
            }
        }
        func p95(_ v: [Double]) -> Double { v.map(abs).sorted()[v.count * 95 / 100] }
        print("simulated left/right clock error, p95:", p95(before) * 1000, "->", p95(after) * 1000, "ms")
        XCTAssertGreaterThan(p95(before), 0.015)
        XCTAssertLessThan(p95(after), 0.006)
        XCTAssertLessThan(after.map(abs).max() ?? 1, 0.012)
    }

    func testLostSyncIsNoticedAndNotTrusted() {
        let rows = link(seed: 5, seconds: 60, ppm: 0, lostSyncs: [0])
        XCTAssertTrue(rows[100].aligned.samples[3].clockUncertain)
        XCTAssertEqual(rows[100].aligned.samples[3].t, rows[100].truth, accuracy: 0.03)      // still usable for the display
        XCTAssertFalse(rows.last!.aligned.samples[3].clockUncertain)                          // after the next sync
        var clock = PacketClock()
        _ = clock.align(rows[0].raw, arrival: rows[0].arrival)
        XCTAssertTrue(clock.needsSync)
    }

    func testSlowLinkIsNotTrusted() {
        let rows = link(seed: 9, seconds: 20, ppm: 0, delay: 0.05...0.08)
        XCTAssertTrue(rows.allSatisfy { $0.aligned.samples[0].clockUncertain })
    }

    func testRepeatedPacketChangesNothing() {
        let rows = link(seed: 3, seconds: 5, ppm: 0)
        var a = PacketClock(), b = PacketClock()
        for (i, r) in rows.enumerated() {
            let x = a.align(r.raw, arrival: r.arrival), y = b.align(r.raw, arrival: r.arrival)
            XCTAssertEqual(x.samples[0].t, y.samples[0].t)
            if i % 7 == 3 { _ = b.align(r.raw, arrival: r.arrival + 0.01) }
            if i % 7 == 5 { _ = b.align(rows[i - 2].raw, arrival: r.arrival + 0.01) }
        }
    }

    func testRateChange() {
        func packet(_ seq: UInt16, _ t: Double, _ slow: Bool) -> MosProtocol.ImuPacket {
            .init(seq: seq, still: false, biasKnown: true, freefall: false, samples: (0..<4).map {
                var s = SensorSample(t: t + Double($0) * (slow ? 0.1 : 1.0 / 104), q: Quat(), acc: Vec3(), gyro: Vec3())
                s.lowRate = slow
                return s
            })
        }
        for syncing in [false, true] {
            var clock = PacketClock()
            for i in 0..<60 {
                let t = 1 + Double(i) * 4 / 104
                _ = clock.align(packet(UInt16(i), t, false), arrival: t + 0.04)
            }
            if syncing { clock.syncSent(at: 3.5) }
            // the clock goes on through a change of rate, unless a sync may have moved it at the same moment
            let next = clock.align(packet(60, 3.4, true), arrival: 3.75)
            XCTAssertEqual(next.samples[0].clockUncertain, syncing)
        }
    }

    func testTurnsCountAgainSoonAfterTheClockSettled() {
        var health = LinkHealth()
        for i in 0..<208 {
            let t = Double(i) / 104
            for side in Side.allCases {
                var s = SensorSample(t: t, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3())
                s.clockUncertain = t < 1
                health.add([s], side: side, arrival: t + 0.01)
            }
            if t < 1.3 { XCTAssertFalse(health.permits(t)) }
        }
        XCTAssertTrue(health.permits(207.0 / 104))
    }
}
