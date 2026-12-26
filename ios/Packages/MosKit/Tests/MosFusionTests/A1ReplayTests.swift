import Foundation
import XCTest
@testable import MosBLE
@testable import MosFusion

/// What the firmware of the A1 (firmware/a1) sent over a simulated radio, sent through the whole receiving side of the app.
/// Two sensors whose motion sensors run 6 % too slow and 6 % too fast and whose crystals differ by 120 ppm. Both boots roll by 45 degrees
/// at 0.4 Hz from second 5 on. From 15.65 to 16.45 s nothing gets through, so that an apex is among the late packets. Made by firmware/a1/tests/radio, no hardware was involved.
final class A1ReplayTests: XCTestCase {
    private struct Row { var arrival: Double, side: Side, uncertain: Bool, samples: [SensorSample] }
    private struct Told { var arrival: Double, event: SessionEngine.Event }

    private static let replay = run(), unaware = run(knowsArrival: false)

    private static func run(knowsArrival: Bool = true) -> (rows: [Row], told: [Told], stale: [(Double, Bool)], permits: [(Double, Bool)], turns: [TurnMetrics]) {
        let file = (0..<3).reduce(URL(fileURLWithPath: #filePath)) { u, _ in u.deletingLastPathComponent() }
            .appendingPathComponent("Fixtures/sensor/a1.bin")
        guard let blob = try? Data(contentsOf: file) else { return ([], [], [], [], []) }
        var config = FusionConfig()
        config.minTurn = 0.4        // as SkiSession does for the boot sensors
        let engine = SessionEngine(config: config)
        engine.enforceQuality = true
        for side in Side.allCases { engine.restoreCalibration(MountCalibration(rBS: .identity, theta0: 0), side: side, confirmed: true) }
        var clocks = [PacketClock(), PacketClock()], recovery = [PacketRecovery(), PacketRecovery()]
        var rows: [Row] = [], told: [Told] = [], stale: [(Double, Bool)] = [], permits: [(Double, Bool)] = [], turns: [TurnMetrics] = []
        var second = 0.0
        for o in stride(from: blob.startIndex, to: blob.endIndex, by: 97) {
            let now = Double(bitPattern: blob[o..<(o + 8)].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
            while second <= now {        // a slope for the simulated boots: 15 m/s, 3 m of height a second
                _ = engine.barometer(altitude: 2000 - 3 * second, t: second)
                _ = engine.location(LocationFix(t: second, lat: 47 - second * 15 * 9e-6, lon: 12, speed: 15, course: 180, accuracy: 4))
                second += 1
            }
            let b = Int(blob[o + 8] & 1), side: Side = b == 0 ? .left : .right
            if blob[o + 8] > 1 { clocks[b].syncSent(at: now); continue }
            guard let p = MosProtocol.decodeImu(Data(blob[(o + 9)..<(o + 97)])) else { continue }
            let samples = recovery[b].accept(clocks[b].align(p, arrival: now))
            rows.append(Row(arrival: now, side: side, uncertain: samples.contains(where: \.clockUncertain), samples: samples))
            engine.health.add(samples, side: side, arrival: now)
            for e in engine.sensor(samples, side: side, arrival: knowsArrival ? now : nil) {
                told.append(Told(arrival: now, event: e))
                if case .turn(let m) = e { turns.append(m) }
            }
            stale.append((now, engine.live.stale))
            permits.append((now, engine.health.permits(samples.last?.t ?? 0)))
        }
        return (rows, told, stale, permits, turns)
    }

    private func roll(_ s: SensorSample) -> Double { 2 * atan2(s.q.x, s.q.w) * 180 / .pi }
    private func truth(_ t: Double) -> Double { 45 * sin(2 * .pi * 0.4 * (t - 5)) }

    func testTheAppAcceptsTheFirmware() throws {
        let s = try XCTUnwrap(MosProtocol.decodeStatus(Data([0x01, 0x02, 0x0A, 0x19, 0x3C, 0x0F, 0x01, 0x00, 0x42])))    // as received
        XCTAssertEqual(s.firmware, "2.10")
        XCTAssertEqual(s.battery, 66)
        var i = SensorInfo()
        i.connected = true
        i.take(s, as: .right, at: 0)
        i.link.subscribed = true
        XCTAssertEqual(i.stage, .ready)
    }

    func testNothingIsMissingOutsideTheSilence() {
        let r = Self.replay.rows
        XCTAssertGreaterThan(r.count, 1500)
        for side in Side.allCases {
            let s = r.filter { $0.side == side }.flatMap(\.samples)
            XCTAssertFalse(s.contains(where: \.reconstructed))
            XCTAssertTrue(s.allSatisfy { !$0.offsetUnknown || $0.t < 5 })
            let steps = zip(s, s.dropFirst()).map { $1.t - $0.t }
            XCTAssertGreaterThan(steps.min() ?? 0, 0.004, "\(side): time never runs backwards")
            XCTAssertEqual(steps.filter { $0 > 0.03 }.count, 1, "\(side): one hole")
            XCTAssertLessThan(r.filter { $0.side == side && $0.arrival > 5 && $0.uncertain && !(15...18.5).contains($0.arrival) }.count, 1, "\(side)")
        }
    }

    /// The angle at the time that the app gives a sample, against the angle the boot had at this time.
    func testAnglesAndTimesFitTogether() {
        for side in Side.allCases {
            let s = Self.replay.rows.filter { $0.side == side && $0.arrival > 6 && !$0.uncertain }.flatMap(\.samples)
            XCTAssertGreaterThan(s.count, 2000)
            // 113 degrees/s at most: 1 degree is 9 ms. The way over the radio is part of it, nobody can measure it.
            let late = (0..<60).min { a, b in off(s, Double(a) / 1000) < off(s, Double(b) / 1000) } ?? 99
            print("SIMULATED A1 \(side): times \(late) ms after the truth, then", String(format: "%.2f degrees off", off(s, Double(late) / 1000)))
            XCTAssertLessThan(late, 30)
            XCTAssertLessThan(off(s, Double(late) / 1000), 1)
        }
    }
    private func off(_ s: [SensorSample], _ late: Double) -> Double {
        (s.reduce(0) { $0 + pow(roll($1) - truth($1.t - late), 2) } / Double(max(s.count, 1))).squareRoot()
    }

    func testBothSidesAreVouchedFor() {
        let p = Self.replay.permits.filter { (7..<15).contains($0.0) || $0.0 > 27 }
        XCTAssertGreaterThan(p.count, 500)
        XCTAssertTrue(p.allSatisfy(\.1))
    }

    /// A few packets are already in the radio when the connection falls silent. They come 0.8 s late: into the record, never live.
    func testWhatComesLateIsNeverLive() {
        let r = Self.replay, old = r.rows.filter { row in row.samples.contains { row.arrival - $0.t > SessionEngine.maxToneDelay } }
        XCTAssertGreaterThan(old.count, 4, "the ride has to contain late packets")
        XCTAssertTrue(old.allSatisfy { (16.45...16.55).contains($0.arrival) })
        func late(_ told: [Told]) -> Int {
            told.filter { if case .apex(_, let t) = $0.event { return $0.arrival - t > SessionEngine.maxToneDelay }; return false }.count
        }
        XCTAssertEqual(late(Self.unaware.told), 1, "without the arrival it would be told, so the ride really tests the limit")
        XCTAssertEqual(late(r.told), 0)
        XCTAssertTrue(r.told.contains { if case .apex = $0.event { return $0.arrival > 17 }; return false }, "live again after it")
        XCTAssertFalse(r.stale.filter { $0.0 > 16.6 }.contains(where: \.1))
    }

    func testTurnsAreFoundAndTheHoleIsNotRated() {
        let t = Self.replay.turns
        print("SIMULATED A1: \(t.count) turns, \(t.filter { $0.reliable == true }.count) rated")
        XCTAssertGreaterThan(t.count, 15)                                       // one every 1.25 s
        XCTAssertGreaterThan(t.filter { $0.reliable == true }.count, 8)
        for m in t where m.reliable == true {
            XCTAssertEqual(m.maxEdge, 45, accuracy: 3)
            XCTAssertFalse(m.start < 16.2 && m.end > 15.8, "a turn with half a second missing is rated")
        }
    }
}
