import Foundation
import XCTest
@testable import MosFusion

/// Packets go on in time, but the values of one boot stand still (N30). Calculated data with the noise of a real resolution.
final class FreezeTests: XCTestCase {
    private struct Noise { // the same in every run
        var state: UInt64 = 7
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 33) / Double(1 << 31) * 2 - 1
        }
    }
    private enum Fault { case none, all, orientationGoesOn, oneChannel, lost }
    private struct Ride { var turns: [TurnMetrics] = []; var run: FinishedRun?; var engine = SessionEngine() }

    /// 3 s of standing, then turns of 1 s until 60 s. The values of `side` stand still in `hole`.
    private func ride(_ fault: Fault, _ hole: Range<Double> = 30..<31, side: Side = .left, both: Bool = false,
                      map: PisteIndex? = nil, course: (Double) -> Double = { _ in 180 }) -> Ride {
        var out = Ride(), noise = Noise(), held: [Side: SensorSample] = [:]
        if let map { out.engine = SessionEngine(index: map) }
        let e = out.engine
        e.enforceQuality = true
        for s in Side.allCases { e.restoreCalibration(MountCalibration(rBS: .identity, theta0: 0), side: s, confirmed: true) }
        func take(_ events: [SessionEngine.Event]) {
            for case .turn(let m) in events { out.turns.append(m) }
            for case .runFinished(let r) in events { out.run = r }
        }
        let a = 0.488e-3 * 9.80665, w = 0.070 * Double.pi / 180
        func raw(_ v: Vec3, _ unit: Double) -> Vec3 {
            func r(_ x: Double) -> Double { ((x / unit) + 2 * noise.next()).rounded() * unit }
            return Vec3(r(v.x), r(v.y), r(v.z))
        }
        for k in 0..<1560 {
            let start = Double(k * 4) / 104
            for s in Side.allCases {
                if fault == .lost, both || s == side, hole.contains(start) { continue }
                let packet = (0..<4).map { i -> SensorSample in
                    let t = start + Double(i) / 104, moving = t >= 3
                    let phi = moving ? 40 * sin(.pi * (t - 3)) * .pi / 180 : 0
                    let rate = moving ? 40 * .pi * cos(.pi * (t - 3)) * .pi / 180 : 0
                    let q = Quat(cos(phi / 2), sin(phi / 2), 0, 0)
                    var x = SensorSample(t: t, q: q, acc: raw(q.matrix.transposed * Vec3(0, 0, 9.81), a), gyro: raw(Vec3(rate, 0, 0), w))
                    guard fault != .none, both || s == side, hole.contains(t) else { held[s] = x; return x }
                    let h = held[s]!
                    if fault == .oneChannel { x.acc.x = h.acc.x; return x }
                    x.acc = h.acc; x.gyro = h.gyro
                    if fault == .all { x.q = h.q }
                    return x
                }
                e.health.add(packet, side: s, arrival: packet[3].t + 0.02)
                take(e.sensor(packet, side: s))
            }
            if k % 26 == 0 {
                take(e.barometer(altitude: 2000 - 3 * max(0, start - 3), t: start))
                take(e.location(LocationFix(t: start, lat: 47 - max(0, start - 3) * 1e-4, lon: 12, speed: start < 3 ? 0 : 11, course: course(start), accuracy: 4)))
            }
        }
        take(e.finish())
        return out
    }
    private func touching(_ r: Ride, _ hole: Range<Double>) -> [TurnMetrics] {
        r.turns.filter { $0.reliable == true && $0.start < hole.upperBound && $0.end > hole.lowerBound }
    }

    func testAFrozenBootIsNotRated() {
        let good = ride(.none)
        XCTAssertGreaterThan(good.turns.filter { $0.reliable == true }.count, 40)
        XCTAssertNotNil(good.run?.summary.score)
        for fault in [Fault.all, .orientationGoesOn] {
            for (side, both) in [(Side.left, false), (.right, false), (.left, true)] {
                for hole in [30.2..<30.5, 30.0..<31.0, 30.4..<34.4] {
                    let r = ride(fault, hole, side: side, both: both), name = "\(fault) \(side) \(both) \(hole)"
                    XCTAssertTrue(touching(r, hole).isEmpty, name)
                    // like after lost packets: this run has no score, the way down stays
                    XCTAssertNil(r.run?.summary.score, name)
                    XCTAssertEqual(r.run?.summary.hasGap, true, name)
                    XCTAssertEqual(r.run?.summary.distance ?? 0, good.run?.summary.distance ?? -1, accuracy: 1, name)
                    XCTAssertTrue(r.turns.contains { $0.reliable == true && $0.start > hole.upperBound + 12 }, "rated again, " + name)
                }
            }
        }
    }

    func testShortRepetitionsAndOneConstantChannelChangeNothing() {
        let good = ride(.none)
        for r in [ride(.orientationGoesOn, 30.2..<30.25), ride(.oneChannel, 20..<40)] {
            XCTAssertEqual(r.turns.filter { $0.reliable == true }.count, good.turns.filter { $0.reliable == true }.count)
            XCTAssertNotNil(r.run?.summary.score)
        }
    }

    /// Both faults have the same limit: up to 75 ms the run keeps its score, a longer hole takes it away.
    func testAFrozenStretchCostsAsMuchAsLostPackets() {
        for (hole, scored) in [(30.2..<30.24, true), (30.2..<30.5, false)] {
            for fault in [Fault.lost, .all] {
                let r = ride(fault, hole)
                XCTAssertEqual(r.run?.summary.score != nil, scored, "\(fault) \(hole)")
                XCTAssertEqual(r.run?.summary.hasGap == true, !scored, "\(fault) \(hole)")
            }
        }
    }

    /// N53: the turn after a hole is not compared with the turns before it, and the comparison grows again turn by turn.
    func testRhythmIsNotComparedAcrossAHole() throws {
        for fault in [Fault.lost, .all] {
            let turns = ride(fault, 30.2..<30.5).turns
            for (i, m) in turns.enumerated() where m.reliable == true && m.start > 10 {       // surely within the run
                let last = i > 0 ? turns[i - 1] : nil
                let unbroken = last.map { $0.reliable == true && abs(m.start - $0.end) <= AltoScore.maxPause } == true
                XCTAssertEqual(m.consistency != nil, unbroken, "\(fault) \(m.start)")
            }
            XCTAssertTrue(turns.contains { $0.reliable == true && $0.start > 31 && $0.consistency == nil })
        }
    }

    /// N50: a map must not change what the boots measured. The course is a second late, and the line on the map is not the slope under the ski.
    func testAMapDoesNotChangeTheEdges() throws {
        let json = #"{"runs":[[12,46.98,1000,12,47.01,2800]],"lifts":[]}"#
        let plain = ride(.none), mapped = ride(.none, map: try PisteIndex(json: Data(json.utf8)), course: { 180 + 60 * sin(.pi * $0) })
        XCTAssertTrue(mapped.turns.contains { ($0.prediction?.grade ?? 0) > 10 }, "the piste was found")
        XCTAssertEqual(mapped.turns.map(\.maxEdge), plain.turns.map(\.maxEdge))
        XCTAssertEqual(mapped.run?.summary.score?.quality, plain.run?.summary.score?.quality)
        XCTAssertTrue(mapped.run?.track.allSatisfy { $0.boots?.crossSlope ?? 0 == 0 } == true)
    }

    // MARK: the detector itself

    private func still(_ t: Double, _ acc: Vec3 = Vec3(0, 0, 9.81), turning: Double = 0) -> SensorSample {
        SensorSample(t: t, q: Quat(), acc: acc, gyro: Vec3(turning, 0, 0))
    }

    func testStandingStillIsNoFault() {
        var d = FreezeDetector(config: FusionConfig())
        for i in 0..<2000 {
            let t = Double(i) / 104
            for side in Side.allCases {
                let r = d.check([still(t, turning: 0.05)], side: side)      // an offset of 3 deg/s
                XCTAssertNil(r.frozenFrom); XCTAssertEqual(r.fresh.count, 1)
            }
        }
    }

    /// The boot that stands still in its values is found from the first movement of the other one on, and free again with the first new value.
    func testTheOtherBootShowsTheMovement() {
        var d = FreezeDetector(config: FusionConfig()), from: Double?, fresh = 0
        for i in 0..<416 {
            let t = Double(i) / 104
            _ = d.check([still(t, turning: i < 208 ? 0 : 1 + Double(i) / 1000)], side: .right)
            var s = still(t, i < 312 ? Vec3(0, 0, 9.81) : Vec3(0, 0, 9.81 + Double(i) / 1000))
            if i == 250 { s.reconstructed = true }
            let r = d.check([s], side: .left)
            from = from ?? r.frozenFrom
            if i >= 208 { fresh += r.fresh.count }
            if i < 208 || i >= 312 { XCTAssertNil(r.frozenFrom); XCTAssertEqual(r.fresh.count, 1) }
        }
        XCTAssertEqual(from ?? 0, 2, accuracy: 0.001)
        XCTAssertEqual(fresh, 104)      // nothing repeated and nothing calculated from it
    }

    /// Ten a second on the lift: one repetition is already longer than the limit, and no turn is rated there anyway.
    func testTheSlowRateIsLeftAlone() {
        var d = FreezeDetector(config: FusionConfig())
        for i in 0..<50 {
            var s = still(Double(i) / 10, turning: 2)
            s.lowRate = true
            XCTAssertNil(d.check([s], side: .left).frozenFrom)
        }
    }
}
