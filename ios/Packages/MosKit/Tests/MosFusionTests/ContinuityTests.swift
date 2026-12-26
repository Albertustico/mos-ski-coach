import Foundation
import XCTest
@testable import MosBLE
@testable import MosFusion

/// Missing readings, values at the end of the range and flights that nobody measured (N06, N08, N10). Calculated data.
final class ContinuityTests: XCTestCase {
    // MARK: readings that the firmware skipped

    /// The packet logic of the firmware: 400 readings a second, 104 are sent, 4 in a packet, only the first with a time in ms.
    /// `skipped` readings are missing after the first sample of a packet at 6 s. Returns packets with their arrival.
    private func packets(skipped: Int, seconds: Double = 12) -> [(p: MosProtocol.ImuPacket, arrival: Double, times: [Double])] {
        var out: [(MosProtocol.ImuPacket, Double, [Double])] = []
        var phase = 0, times: [Double] = [], tick = 0, seq = 0, missed = false
        while Double(tick) * 0.0025 < seconds {
            let t = 10 + Double(tick) * 0.0025
            tick += 1
            phase += 104
            guard phase >= 400 else { continue }
            phase -= 400
            times.append(t)
            if t > 16, times.count == 1, !missed { missed = true; tick += skipped }
            guard times.count == 4 else { continue }
            let first = (times[0] * 1000).rounded(.down) / 1000
            let samples = (0..<4).map { SensorSample(t: first + Double($0) / 104, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3()) }
            out.append((.init(seq: UInt16(seq), still: false, biasKnown: true, freefall: false, samples: samples), times[3] + 0.02, times))
            seq += 1
            times = []
        }
        return out
    }

    func testSkippedReadingsAreNoticedAtTheNextPacket() throws {
        for skipped in [0, 1, 4, 8, 20, 40] {
            var clock = PacketClock(), flagged: [Int] = [], worst = (index: 0, error: 0.0)
            for (i, row) in packets(skipped: skipped).enumerated() {
                let p = clock.align(row.p, arrival: row.arrival)
                // the first second only settles the clock
                if p.samples[0].afterTimeGap || (row.arrival > 12 && p.samples[0].clockUncertain) { flagged.append(i) }
                let error = zip(p.samples, row.times).map { abs(($0.t - $1) - (p.samples[0].t - row.times[0])) }.max()!
                if error > worst.error { worst = (i, error) }
            }
            // up to one reading is within the resolution of the time stamps
            if skipped <= 1 { XCTAssertEqual(flagged, [], "\(skipped)"); XCTAssertLessThan(worst.error, 0.004); continue }
            if skipped < 40 { XCTAssertEqual(flagged.count, 1, "\(skipped)") }      // from 0.1 s on the clock has to settle again
            // the wrong times are in the packet before
            XCTAssertEqual(try XCTUnwrap(flagged.first), worst.index + 1, "\(skipped)")
            XCTAssertGreaterThan(worst.error, Double(skipped) * 0.0025 - 0.002)
        }
    }

    /// Where in the packet the readings stop must not matter. A pause inside a packet delays that packet, and the next one shows the gap.
    func testThePauseIsKnownWhereverItFalls() throws {
        for skipped in [20, 40, 80, 160, 400] {
            for at in 1...4 {
                var clock = PacketClock(), seen: [Double] = []
                var t = 10.0, seq = 0, arrival = 0.0
                while t < 22 {
                    let hit = seq == 200
                    var times = (0..<4).map { t + Double($0) / 104 }
                    if hit { for i in at..<4 { times[i] += Double(skipped) * 0.0025 } }
                    let stamp = (times[0] * 1000).rounded(.down) / 1000
                    let p = MosProtocol.ImuPacket(seq: UInt16(seq), still: false, biasKnown: true, freefall: false, samples: (0..<4).map {
                        SensorSample(t: stamp + Double($0) / 104, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3())
                    })
                    arrival = max(arrival, times[3] + (seq % 3 == 0 ? 0.002 : 0.03))
                    let out = clock.align(p, arrival: arrival)
                    if out.samples[0].skipped > 0 {
                        seen.append(out.samples[0].skipped)
                        XCTAssertTrue(out.samples.allSatisfy { $0.skipped > 0 && $0.afterTimeGap })
                    }
                    t += 4.0 / 104 + (hit ? Double(skipped) * 0.0025 : 0)
                    seq += 1
                }
                XCTAssertEqual(seen.count, 1, "\(skipped) at \(at)")
                XCTAssertEqual(seen.first ?? 0, Double(skipped) * 0.0025, accuracy: 0.004, "\(skipped) at \(at)")
            }
        }
    }

    /// A boot on the snow that tips by 100 deg/s about its long axis. Packets lost on the way do not touch the angles, readings that
    /// the sensor skipped do, until it has stood still and agrees with gravity again.
    func testAnglesStayDoubtfulAfterSkippedReadingsUntilTheBootStands() throws {
        func sample(_ t: Double, rate: Double = 0, tipped: Double = 0, skipped: Double = 0) -> SensorSample {
            let h = tipped * rad / 2
            var s = SensorSample(t: t, q: Quat(cos(h), sin(h), 0, 0), acc: Vec3(0, 0, 9.81), gyro: Vec3(rate * rad, 0, 0))
            s.skipped = skipped; s.afterTimeGap = skipped > 0
            return s
        }
        func ride(_ gaps: [Double], lost: Double = 0, tippedAfter: Double = 0) throws -> (after: Bool, wrong: Bool, stood: Bool) {
            var c = Calibrator(), t = 0.0
            c.restore(MountCalibration(rBS: Mat3(array: [1, 0, 0, 0, 1, 0, 0, 0, 1])!, theta0: 0), confirmed: true)
            func go(_ seconds: Double, rate: Double = 0, tipped: Double = 0, skipped: Double = 0) {
                for i in 0..<Int(seconds * 104) { _ = c.process(sample(t, rate: rate, tipped: tipped, skipped: i < 4 ? skipped : 0), speed: rate == 0 ? 0 : 10); t += 1 / 104.0 }
            }
            go(1, rate: 100)
            t += lost
            for g in gaps { t += g; go(1, rate: 100, skipped: g) }
            let after = try XCTUnwrap(c.body(sample(t, rate: 100))).quality == .doubtful
            // still wrong while the boot stands: calm alone is no proof
            go(3, tipped: 6)
            let wrong = try XCTUnwrap(c.body(sample(t, tipped: 6))).quality == .doubtful
            go(2)
            return (after, wrong, try XCTUnwrap(c.body(sample(t))).quality == .doubtful)
        }
        XCTAssertTrue(try ride([]) == (false, false, false))
        XCTAssertTrue(try ride([], lost: 0.3) == (false, false, false), "lost on the way")
        XCTAssertTrue(try ride([0.01, 0.01, 0.01]) == (false, false, false), "too short to matter")
        XCTAssertTrue(try ride([0.1]) == (true, true, false))
        XCTAssertTrue(try ride([0.04, 0.04]) == (true, true, false), "two short ones together")
        XCTAssertTrue(try ride([0.6]) == (true, true, false))
    }

    func testNoBridgeAcrossSkippedReadings() {
        func packet(_ k: Int, gap: Bool = false) -> MosProtocol.ImuPacket {
            .init(seq: UInt16(k), still: false, biasKnown: true, freefall: false, samples: (0..<4).map {
                var s = SensorSample(t: Double(k * 4 + $0) / 104, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3())
                s.afterTimeGap = gap
                return s
            })
        }
        for gap in [false, true] {
            var r = PacketRecovery()
            _ = r.accept(packet(1))
            XCTAssertEqual(r.accept(packet(3, gap: gap)).filter(\.reconstructed).count, gap ? 0 : 4)
        }
    }

    // MARK: turns

    /// 34 s of turns of 0.8 s with a known descent. `change` may damage a sample, nil removes it.
    private func ride(phone: Bool = false, enforce: Bool = true, _ change: (Double, inout BodySample, inout BodySample) -> Bool = { _, _, _ in true })
        -> (turns: [TurnMetrics], jumps: [Jump], run: FinishedRun?, engine: SessionEngine) {
        var config = FusionConfig()
        config.minTurn = 0.4
        let e = SessionEngine(config: config, phone: phone)
        e.enforceQuality = enforce
        var turns: [TurnMetrics] = [], jumps: [Jump] = [], run: FinishedRun?
        func take(_ events: [SessionEngine.Event]) {
            for x in events {
                switch x {
                case .turn(let m): turns.append(m)
                case .jump(let j): jumps.append(j)
                case .runFinished(let r): run = r
                default: break
                }
            }
        }
        for i in 0..<3536 {
            let t = Double(i) / 104
            var l = BodySample(roll: 34 * sin(.pi * t / 0.8)), r = l
            for side in Side.allCases {
                e.health.add([SensorSample(t: t, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3())], side: side, arrival: t + 0.02)
            }
            if change(t, &l, &r) {
                take(e.process(t: t, l, r, measured: l.quality != .filled && r.quality != .filled))
            }
            if i % 104 == 0 {
                take(e.barometer(altitude: 2000 - 3 * t, t: t))
                take(e.location(LocationFix(t: t, lat: 47 - t * 6 * 9e-6, lon: 12, speed: 6, course: 180, accuracy: 4)))
            }
        }
        take(e.finish())
        return (turns, jumps, run, e)
    }
    private func hit(_ turns: [TurnMetrics], _ t: Double) -> TurnMetrics? { turns.first { $0.start <= t && $0.end >= t } }

    func testATurnNextToSkippedReadingsIsNotRated() {
        // the flag comes with the packet after, just behind the end of a turn at 24.0 s
        for at in [23.5, 24.03] {
            let r = ride { t, l, _ in if t >= at && t < at + 0.038 { l.timeDoubt = true }; return true }
            XCTAssertEqual(hit(r.turns, 23.5)?.reliable, false, "\(at)")
            XCTAssertEqual(hit(r.turns, 22)?.reliable, true)
            XCTAssertEqual(hit(r.turns, 26)?.reliable, true)
        }
    }

    /// A calm change or a traverse belongs to the turn before it. Only a stretch that is no turn leaves a gap, which ends a streak.
    func testCalmChangesAndTraversesLeaveNoGap() {
        func gaps(_ calm: @escaping (Int) -> Double, _ roll: @escaping (_ side: Double, _ time: Double) -> Double) -> [Double] {
            var starts = [0.0]
            while let last = starts.last, last < 40 { starts.append(last + 1.2 + calm(starts.count - 1)) }
            let turns = ride { t, l, b in
                let k = starts.lastIndex { $0 <= t }!, u = t - starts[k], side = k % 2 == 0 ? 1.0 : -1
                l.roll = u < 1.2 ? side * 34 * sin(.pi * u / 1.2) : roll(side, u - 1.2)
                b.roll = l.roll
                return true
            }.turns
            XCTAssertGreaterThan(turns.filter { $0.reliable == true }.count, 5)
            return zip(turns, turns.dropFirst()).map { $1.start - $0.end }.filter { $0 > AltoScore.maxPause }
        }
        for seconds in [0.3, 0.5, 1, 1.5, 2.5] {
            XCTAssertEqual(gaps({ _ in seconds }) { _, _ in 0 }, [], "flat \(seconds)")
            XCTAssertEqual(gaps({ _ in seconds }) { _, t in 1.5 * sin(9 * t) }, [], "restless \(seconds)")
        }
        for seconds in [2.0, 4] { XCTAssertEqual(gaps({ $0 == 9 ? seconds : 0 }) { side, _ in side * 12 }, [], "traverse \(seconds)") }
        // longer than a turn can be, or tipping from edge to edge without a turn
        XCTAssertEqual(gaps({ $0 == 9 ? 8 : 0 }) { side, _ in side * 12 }.count, 1)
        XCTAssertFalse(gaps({ _ in 1 }) { _, t in 8 * sin(12 * t) }.isEmpty)
    }

    func testARowAtTheEndOfTheRangeRejectsTheTurnButOneHitDoesNot() {
        for (n, reliable) in [(1, true), (2, false), (20, false)] {
            let r = ride { t, _, b in if t >= 23.5 && t < 23.5 + (Double(n) - 0.5) / 104 { b.clipped = true }; return true }
            XCTAssertEqual(hit(r.turns, 23.5)?.reliable, reliable, "\(n)")
        }
    }

    /// 0.2 s are 2 % of the ten seconds that the link check looks at, but a quarter of the turn.
    func testMissingPartsCountWithinTheTurn() {
        for (seconds, reliable) in [(0.03, true), (0.2, false)] {
            let r = ride { t, l, _ in if t >= 23.4 && t < 23.4 + seconds { l.quality = .filled }; return true }
            XCTAssertEqual(hit(r.turns, 23.4)?.reliable, reliable, "\(seconds)")
        }
    }

    func testTheEndOfTheRangeOfTheSensor() {
        func s(_ acc: Vec3, _ gyro: Vec3 = Vec3()) -> SensorSample { SensorSample(t: 0, q: Quat(), acc: acc, gyro: gyro) }
        XCTAssertFalse(s(Vec3(0, 0, 9.81)).clipped)
        XCTAssertFalse(s(Vec3(10 * 9.81, 10 * 9.81, 10 * 9.81)).clipped)        // 17 g in total, but every axis was measured
        var raw = [UInt8](repeating: 0, count: 88)
        raw[7] = 4
        for i in 0..<4 { raw[8 + i * 20 + 1] = 0x40; raw[8 + i * 20 + 12] = 0xFF; raw[8 + i * 20 + 13] = 0x7F }
        let p = MosProtocol.decodeImu(Data(raw))
        XCTAssertEqual(p?.samples.allSatisfy(\.clipped), true)
        XCTAssertTrue(s(Vec3(), Vec3(0, -1998 * rad, 0)).clipped)
        // a link that only delivers such values is not good
        var health = LinkHealth()
        for i in 0..<208 {
            for side in Side.allCases {
                var x = s(side == .left ? Vec3(0, 0, 15.99 * 9.80665) : Vec3(0, 0, 9.81))
                x.t = Double(i) / 104
                health.add([x], side: side, arrival: x.t + 0.02)
            }
        }
        XCTAssertFalse(health.permits(2))
    }

    func testVibrationAtTheEndOfItsRangeNamesNoSnow() {
        func snow(_ word: UInt16) -> Snow {
            var m = MotionAnalyzer()
            for i in 0..<300 { m.sample(Double(i) / 104, 0, word, word) }
            return m.snow
        }
        XCTAssertEqual(snow(100 | 120 << 8), .hard)
        let ends: [UInt16] = [255 | 120 << 8, 100 | 255 << 8, 0xFFFF]
        for word in ends { XCTAssertEqual(snow(word), .unknown) }
    }

    // MARK: flights

    private func flight(_ t: Double) -> Double { t >= 23.2 && t < 23.6 ? 0.05 : t >= 23.6 && t < 23.7 ? 3 : 1 }

    func testAMeasuredFlightIsFound() {
        let r = ride { t, l, b in l.g = self.flight(t); b.g = self.flight(t); return true }
        XCTAssertEqual(r.jumps.count, 1)
        XCTAssertEqual(r.jumps.first?.airTime ?? 0, 0.4, accuracy: 0.02)
        XCTAssertEqual(r.run?.jumps.count, 1)
        // neither the score nor the rating of a turn depends on it
        XCTAssertNotNil(r.run?.summary.altoIQ)
    }

    func testAGapIsNoFlight() {
        var d = JumpDetector()
        XCTAssertNil(d.push(t: 0, gLeft: 0.1, gRight: 0.1))
        XCTAssertNil(d.push(t: 8, gLeft: 3, gRight: 3))
        XCTAssertNil(d.push(t: 8.01, gLeft: 3, gRight: 3))
        let cases: [(String, (Double, inout BodySample, inout BodySample) -> Bool)] = [
            ("gap in the flight", { t, _, _ in !(t > 23.3 && t < 23.36) }),
            ("gap before the landing", { t, _, _ in !(t > 23.58 && t < 23.65) }),
            ("interpolated", { t, l, _ in if t > 23.3 && t < 23.34 { l.quality = .filled }; return true }),
            ("doubtful", { t, _, b in if t > 23.3 && t < 23.34 { b.quality = .doubtful }; return true }),
            ("uncertain time", { t, _, b in if t > 23.3 && t < 23.34 { b.timeDoubt = true }; return true }),
            ("one boot", { _, _, b in b.g = 1; return true })]
        for (name, change) in cases {
            let r = ride { t, l, b in l.g = self.flight(t); b.g = self.flight(t); return change(t, &l, &b) }
            XCTAssertTrue(r.jumps.isEmpty, name)
        }
    }

    func testNoFlightFromThePhoneOrOutsideARun() {
        XCTAssertTrue(ride(phone: true) { t, l, b in l.g = self.flight(t); b.g = self.flight(t); return true }.jumps.isEmpty)
        // in the first second no run has been recognised yet
        XCTAssertTrue(ride { t, l, b in l.g = self.flight(t + 22.7); b.g = l.g; return true }.jumps.isEmpty)
    }

    func testABrokenSensorDoesNotFly() {
        var d = JumpDetector(), found = 0
        for i in 0..<1040 {
            let t = Double(i) / 104
            if d.push(t: t, gLeft: t < 8 ? 0 : 3, gRight: t < 8 ? 0 : 3) != nil { found += 1 }
        }
        XCTAssertEqual(found, 0)
        XCTAssertNil(d.push(t: .nan, gLeft: 0, gRight: 0))
        XCTAssertNil(d.push(t: 20, gLeft: .nan, gRight: 0))
    }
}
