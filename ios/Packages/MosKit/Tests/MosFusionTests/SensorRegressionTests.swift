import Foundation
import XCTest
@testable import MosBLE
@testable import MosFusion

/// One test per defect that was found in the 2.9 sensor path. Each of them failed before its fix.
final class SensorRegressionTests: XCTestCase {
    private let still = Vec3(0, 0, 9.81)

    private func sample(_ t: Double, roll: Double = 0, gyro: Vec3 = Vec3()) -> SensorSample {
        let q = Quat(cos(roll * rad / 2), sin(roll * rad / 2), 0, 0)
        return SensorSample(t: t, q: q, acc: q.matrix.transposed * still, gyro: gyro)
    }

    private func restored() -> Calibrator {
        var c = Calibrator()
        c.restore(MountCalibration(rBS: .identity, theta0: 0))
        return c
    }

    // MARK: angles and turn boundaries

    func testRollingOverIsNoEdgeChange() {
        var s = TurnSegmenter()
        var spans = 0
        // 2 s right edge, then the boot rolls over during a fall: +179 is followed by -179
        for i in 0..<350 {
            let t = Double(i) / 100
            var phi = t < 2 ? 30 : 30 + (t - 2) * 150
            if phi > 180 { phi -= 360 }
            if s.push(t: t, phi: phi) != nil { spans += 1 }
        }
        XCTAssertEqual(spans, 0)
        XCTAssertEqual(s.lastEdgeChange ?? 0, 0, accuracy: 0.02)
    }

    func testOppositeBranchesDoNotAverageToAFlatSki() {
        let e = SessionEngine()
        var changes = 0
        for i in 0..<300 {
            let t = Double(i) / 100
            // both boots upside down: the mean of +170 and -170 is 0, the mean of +176 and -164 is 6
            let wobble = i % 40 < 20 ? 6.0 : -6.0
            for case .edgeChange in e.process(t: t, BodySample(roll: 170 + wobble), BodySample(roll: -170 + wobble)) { changes += 1 }
        }
        XCTAssertEqual(changes, 0)
    }

    func testShortSpikeDoesNotSplitATurn() {
        var s = TurnSegmenter()
        var spans: [TurnSpan] = []
        for i in 0...440 {
            let t = Double(i) / 104
            var phi = 40 * sin(.pi * t / 2)
            if (100...102).contains(i) { phi = -8 }       // 30 ms
            if let x = s.push(t: t, phi: phi) { spans.append(x) }
        }
        XCTAssertEqual(spans.map(\.sign), [1, -1])
        XCTAssertEqual(spans.first?.end ?? 0, 2, accuracy: 0.02)
    }

    func testInsideSkiOnTheWrongEdgeIsNotSimilar() throws {
        let rows = (0...130).map { i -> PairedSample in
            let t = Double(i) / 100 - 0.3, w = sin(.pi * max(0, t))
            return PairedSample(t: t, left: BodySample(roll: 25 * w), right: BodySample(roll: -20 * w))    // snowplough
        }
        let m = try XCTUnwrap(TurnAnalyzer.analyze(rows, span: TurnSpan(start: 0, end: 1, sign: 1)))
        XCTAssertEqual(m.edgeDifference, 45, accuracy: 1)
        XCTAssertEqual(m.edgeSimilarity, 0, accuracy: 1)
        XCTAssertEqual(m.maxEdgeInside, 0, accuracy: 0.5)
    }

    // MARK: time

    func testStaleFutureSamplesDoNotBlockPairing() {
        var p = SamplePairer()
        // the first packets still carry the uptime of the sensor, then the time sync arrives
        _ = p.add((0..<104).map { sample(50_000 + Double($0) / 104) }, side: .left)
        var pairs = 0
        for i in 0..<208 {
            pairs += p.add([sample(10 + Double(i) / 104)], side: .left).count
            pairs += p.add([sample(10 + Double(i) / 104)], side: .right).count
        }
        XCTAssertGreaterThan(pairs, 200)
    }

    /// The nearest measurement of the other boot may be the nearest one of two. It must not count for both.
    func testNoMeasurementIsPairedTwice() {
        for (rate, delay) in [(52.0, 0.0), (52, 0.004), (104, 0.0048), (208, 0.001)] {
            var p = SamplePairer(), pairs = [(SensorSample, SensorSample)]()
            for k in 0..<100 {
                pairs += p.add((0..<4).map { sample(10 + Double(4 * k + $0) / 104) }, side: .left)
                let n = Int(rate / 26)
                pairs += p.add((0..<n).map { sample(10 + delay + Double(n * k + $0) / rate) }, side: .right)
            }
            XCTAssertGreaterThan(pairs.count, Int(min(rate, 104) / 104 * 380), "\(rate)")
            for (a, b) in zip(pairs, pairs.dropFirst()) {
                XCTAssertGreaterThan(b.0.t, a.0.t)
                XCTAssertGreaterThan(b.1.t, a.1.t)
            }
            XCTAssertTrue(pairs.allSatisfy { abs($0.0.t - $0.1.t) <= p.tolerance })
        }
    }

    func testHealthRecoversAfterAWrongClock() {
        var h = LinkHealth()
        h.add([sample(50_000)], side: .left, arrival: 1)
        for i in 0..<1200 {
            let t = 1 + Double(i) / 104
            for side in Side.allCases { h.add([sample(t)], side: side, arrival: t + 0.01) }
        }
        XCTAssertTrue(h.permits(1 + 1199.0 / 104))
    }

    func testRestartedSequenceIsAccepted() {
        func packet(_ seq: UInt16, _ t: Double) -> MosProtocol.ImuPacket {
            .init(seq: seq, still: false, biasKnown: true, freefall: false, samples: (0..<4).map { sample(t + Double($0) / 104) })
        }
        var r = PacketRecovery()
        XCTAssertEqual(r.accept(packet(20_000, 100)).count, 4)
        XCTAssertTrue(r.accept(packet(19_999, 100 - 4.0 / 104)).isEmpty)
        XCTAssertEqual(r.accept(packet(0, 130)).count, 4)        // sensor started again, its counter too
        XCTAssertEqual(r.accept(packet(1, 130 + 4.0 / 104)).count, 4)
    }

    // MARK: invalid data

    func testBrokenOrientationGivesNoValue() {
        // the firmware turns NaN into 32767, which decodes to 2.0 per component
        for q in [Quat(0, 0, 0, 0), Quat(2, 2, 2, 2), Quat(.nan, 0, 0, 0)] {
            var s = sample(0)
            s.q = q
            XCTAssertNil(restored().body(s), "\(q)")
        }
    }

    func testUnreliableTurnsDoNotEnterTheSummary() {
        var turns = (0..<10).map { i -> TurnMetrics in
            var m = TurnMetrics()
            m.start = Double(i); m.duration = 1; m.isRight = i % 2 == 0; m.maxEdge = 40; m.reliable = true
            return m
        }
        turns[4].maxEdge = 85
        turns[4].reliable = false
        let s = RunSummary(turns: turns)
        XCTAssertEqual(s.turnCount, 10)
        XCTAssertEqual(s.maxEdge, 40)
    }

    // MARK: calibration

    func testLegsSwingingOnTheChairAreNoSkiing() {
        var c = Calibrator()
        var t = 0.0
        while t < 6 { _ = c.process(sample(t), speed: 0); t += 1.0 / 104 }
        XCTAssertEqual(c.phase, .ride)
        for i in 0..<3000 {
            let a = 20 * sin(Double(i) / 104 * 4) * rad, w = 20 * rad * 4 * cos(Double(i) / 104 * 4)
            let q = Quat(cos(a / 2), 0, sin(a / 2), 0)       // about the lateral axis
            let e = c.process(SensorSample(t: t, q: q, acc: q.matrix.transposed * still, gyro: Vec3(0, w, 0)), speed: 5)
            XCTAssertNotEqual(e, .calibrated)
            t += 1.0 / 104
        }
        XCTAssertNil(c.mount)
    }

    func testOffsetIsLearnedWithAStoredMounting() {
        var c = restored()
        let offset = Vec3(0, 0, 5 * rad)        // more than the 3 deg/s that count as still
        for i in 0..<1040 { _ = c.process(sample(Double(i) / 104, gyro: offset), speed: 0) }
        XCTAssertEqual(c.gyroBias.z * deg, 5, accuracy: 0.1)
    }

    func testOneOddTurnKeepsTheCalibration() {
        var c = restored()
        var t = 0.0
        func turn(_ angle: Double) -> Calibrator.Event? {
            for i in 0..<104 {
                let w = Vec3(cos(angle * rad), sin(angle * rad), 0) * (2 * cos(.pi * Double(i) / 104))
                _ = c.process(SensorSample(t: t, q: Quat(), acc: Vec3(0, 0, 15), gyro: w), speed: 8)
                t += 1.0 / 104
            }
            return c.turnFinished()
        }
        XCTAssertNil(turn(0))
        XCTAssertNil(turn(17))          // the boot flexes together with the roll in a single turn
        XCTAssertNil(turn(1))
        XCTAssertEqual(c.phase, .done)
    }

    // MARK: engine

    /// Turns of 1 s to both sides, `extra` is added to the left boot.
    private func ride(_ e: SessionEngine, turns: Int, extra: (Double) -> Double) -> [TurnMetrics] {
        var found: [TurnMetrics] = []
        for i in 0..<(turns * 104 + 20) {
            let t = Double(i) / 104, roll = 40 * sin(.pi * t)
            for case .turn(let m) in e.process(t: t, BodySample(roll: roll + extra(roll)), BodySample(roll: roll)) { found.append(m) }
        }
        return found
    }

    func testCrookedSensorIsNotRated() {
        let crooked = SessionEngine(), aFrame = SessionEngine()
        let bad = ride(crooked, turns: 12) { _ in 12 }
        XCTAssertTrue(crooked.live.mountDoubt)
        XCTAssertTrue(bad.suffix(5).allSatisfy { $0.reliable == false && $0.quality == nil })
        let good = ride(aFrame, turns: 12) { $0 * 0.4 }       // changes sides with the turn: technique
        XCTAssertFalse(aFrame.live.mountDoubt)
        XCTAssertTrue(good.suffix(5).allSatisfy { $0.reliable == true })
        crooked.recalibrate()
        XCTAssertFalse(crooked.live.mountDoubt)
    }

    func testOldAnglesAreMarked() {
        let e = SessionEngine()
        _ = ride(e, turns: 1) { _ in 0 }
        _ = e.location(LocationFix(t: 1.5, lat: 47, lon: 12, speed: 5, course: 0))
        XCTAssertFalse(e.live.stale)
        _ = e.location(LocationFix(t: 4, lat: 47, lon: 12, speed: 5, course: 0))
        XCTAssertTrue(e.live.stale)
    }

    /// The way is recorded on, but nobody may read an old angle or 0 degrees from it.
    func testTrackGoesOnWithoutBootData() {
        let e = SessionEngine()
        func fix(_ t: Double) {
            _ = e.barometer(altitude: 2000 - 3 * t, t: t)
            _ = e.location(LocationFix(t: t, lat: 47 - t * 1e-4, lon: 12, speed: 11, course: 180, accuracy: 4))
        }
        var track: [TrackPoint] = []
        for i in 0..<(30 * 104) {
            let t = Double(i) / 104
            _ = e.process(t: t, BodySample(roll: 40 * sin(.pi * t)), BodySample(roll: 40 * sin(.pi * t)))
            if i % 104 == 0 { fix(t) }
        }
        XCTAssertEqual(e.live.state, .run)
        for t in 32..<40 { fix(Double(t)) }
        XCTAssertTrue(e.live.stale)
        for case .runFinished(let run) in e.finish() { track = run.track }
        XCTAssertEqual(track.map(\.t), track.map(\.t).sorted())
        let without = track.filter { $0.t > 31 }
        XCTAssertEqual(without.count, 8)
        for p in without {
            XCTAssertNil(p.edges().left)
            XCTAssertNil(p.edges().right)
            XCTAssertNil(p.strongestEdge())
            XCTAssertNil(p.knownG)
            XCTAssertEqual(p.fixTime, p.t)
            XCTAssertEqual(p.accuracy, 4)
        }
        XCTAssertTrue(track.contains { $0.t < 30 && $0.strongestEdge() != nil && $0.knownG != nil })
    }

    func testHeightNeedsABase() {
        XCTAssertEqual(trackHeight(base: 1800, relative: -120), 1680)
        XCTAssertEqual(trackHeight(base: nil, relative: -120), 0)
        XCTAssertEqual(trackHeight(base: nil, relative: -120, gps: 1700, gpsAccuracy: 5), 0)    // two different scales
        XCTAssertEqual(trackHeight(base: nil, relative: nil, gps: 1700, gpsAccuracy: 5), 1700)
        XCTAssertEqual(trackHeight(base: nil, relative: nil, gps: 1700, gpsAccuracy: 60), 0)
        XCTAssertEqual(trackHeight(base: nil, relative: nil, gps: 1700, gpsAccuracy: -1), 0)
    }

    /// Without GPS and barometer only the other boot can tell that one of them has gone silent.
    func testOldAnglesAreMarkedByTheOtherBoot() {
        let e = SessionEngine()
        _ = ride(e, turns: 1) { _ in 0 }
        func left(_ t: Double) { _ = e.sensor([SensorSample(t: t, q: Quat(), acc: Vec3(0, 0, 1), gyro: Vec3())], side: .left) }
        left(1.5)
        XCTAssertFalse(e.live.stale)
        left(4)
        XCTAssertTrue(e.live.stale)
        _ = e.process(t: 4.1, BodySample(), BodySample())
        XCTAssertFalse(e.live.stale)

        let new = SessionEngine()
        _ = new.sensor([SensorSample(t: 1, q: Quat(), acc: Vec3(0, 0, 1), gyro: Vec3())], side: .left)
        XCTAssertTrue(new.live.stale)
    }

    // MARK: speed

    private func fix(_ t: Double, _ speed: Double) -> LocationFix { LocationFix(t: t, lat: 47, lon: 12, speed: speed, course: 0) }

    func testSpeedIsKnownOnlyWhileItIsCurrent() {
        let e = SessionEngine()
        XCTAssertNil(e.live.knownSpeed)
        XCTAssertEqual(e.live.phase, .uncertain, "no position yet")
        _ = e.location(fix(0, 0))
        XCTAssertEqual(e.live.knownSpeed, 0)
        XCTAssertEqual(e.live.phase, .stopped)
        _ = e.barometer(altitude: 2000, t: 2.9)
        XCTAssertEqual(e.live.phase, .stopped)
        _ = e.barometer(altitude: 2000, t: 3.1)
        XCTAssertNil(e.live.knownSpeed)
        XCTAssertEqual(e.live.phase, .uncertain)
        _ = e.location(fix(10, 5))
        XCTAssertEqual(e.live.knownSpeed, 5, "the 0 from before the gap does not count")
        XCTAssertEqual(e.live.phase, .uncertain, "moving, but no run")
        _ = e.location(fix(11, -1))
        XCTAssertNil(e.live.knownSpeed, "invalid")
        _ = e.location(fix(12, 0))
        XCTAssertEqual(e.live.phase, .stopped)
        // each input alone lets it expire
        _ = e.process(t: 15.5, BodySample(), BodySample())
        XCTAssertNil(e.live.knownSpeed)
        _ = e.location(fix(16, 0))
        _ = e.sensor([SensorSample(t: 20, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3())], side: .left)
        XCTAssertNil(e.live.knownSpeed)
        // a position that arrives too late, and one wrong time stamp
        _ = e.location(fix(16.5, 0))
        _ = e.barometer(altitude: 2000, t: 20.1)
        XCTAssertNil(e.live.knownSpeed)
        _ = e.barometer(altitude: 2000, t: 9_000)
        _ = e.location(fix(21, 4))
        XCTAssertEqual(e.live.knownSpeed, 4)
    }

    func testUnknownSpeedIsNoStandstill() {
        var a = LiftDetector(), b = LiftDetector()
        for i in 0..<30 {       // both ski
            _ = a.step(altitude: 2000 - 3 * Double(i), speed: 8, rollVariance: 200, edgeChanges: 6)
            _ = b.step(altitude: 2000 - 3 * Double(i), speed: 8, rollVariance: 200, edgeChanges: 6)
        }
        for _ in 0..<60 {
            _ = a.step(altitude: 1910, speed: 0)
            _ = b.step(altitude: 1910, speed: nil)
        }
        XCTAssertEqual(a.state, .pause)
        XCTAssertEqual(b.state, .run)
        // walking down the stairs without GPS is no run
        var c = LiftDetector()
        for i in 0..<60 { _ = c.step(altitude: 2000 - 0.5 * Double(i), speed: nil, rollVariance: 200, edgeChanges: 8) }
        XCTAssertEqual(c.state, .pause)
    }

    // MARK: runs with missing data

    private enum Way { case ski, stand, glide }
    /// 100 Hz boots, 1 Hz barometer and GPS. Skiing: 1 s turns and 3 m/s down. Every source can be silent.
    private func go(_ e: SessionEngine, _ time: Range<Int>, _ way: Way = .ski, from height: Double, boots: Bool = true,
                    gps: Double? = 11, barometer: Bool = true) -> [SessionEngine.Event] {
        var events: [SessionEngine.Event] = []
        for i in (time.lowerBound * 100)..<(time.upperBound * 100) {
            let t = Double(i) / 100, s = t - Double(time.lowerBound)
            if boots {
                let b = BodySample(roll: way == .ski ? 40 * sin(.pi * t) : 1)
                for side in Side.allCases {
                    e.health.add([SensorSample(t: t, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3())], side: side, arrival: t + 0.02)
                }
                events += e.process(t: t, b, b)
            }
            guard i % 100 == 0 else { continue }
            if barometer { events += e.barometer(altitude: way == .stand ? height : height - 3 * s, t: t) }
            if let gps { events += e.location(LocationFix(t: t, lat: 47 - t * gps * 9e-6, lon: 12, speed: gps, course: 180)) }
        }
        return events
    }
    private func rated() -> SessionEngine {
        var c = FusionConfig()
        c.minTurn = 0.4
        let e = SessionEngine(config: c)
        e.enforceQuality = true
        return e
    }
    private func runs(_ events: [SessionEngine.Event]) -> [FinishedRun] {
        events.compactMap { if case .runFinished(let r) = $0 { return r }; return nil }
    }

    func testOldSpeedIsNotRecorded() throws {
        let e = rated()
        let run = try XCTUnwrap(runs(go(e, 0..<30, from: 2000) + go(e, 30..<60, from: 1910, gps: nil) + e.finish()).first)
        for p in run.track { XCTAssertEqual(p.knownSpeed == nil, p.t - p.fixTime! > 3, "\(p.t)") }
        XCTAssertTrue(run.track.contains { $0.speed == -1 })
        let late = run.turns.filter { $0.end > 33 }
        XCTAssertGreaterThan(late.count, 20)
        XCTAssertTrue(late.allSatisfy { $0.speed == -1 && $0.prediction == nil })
        XCTAssertEqual(run.summary.topSpeed, 11)
        XCTAssertEqual(run.summary.descent, 180, accuracy: 60)
    }

    func testMissingBootDataIsAGap() throws {
        func run(_ silent: Range<Int>, end: Int) throws -> RunSummary {
            let e = rated()
            var events = go(e, 0..<silent.lowerBound, from: 2000)
            events += go(e, silent, from: 2000 - 3 * Double(silent.lowerBound), boots: false)
            events += go(e, silent.upperBound..<end, from: 2000 - 3 * Double(silent.upperBound))
            return try XCTUnwrap(runs(events + e.finish()).first).summary
        }
        for (silent, end) in [(30..<32, 60), (30..<60, 90), (30..<90, 90)] {
            let s = try run(silent, end: end)
            XCTAssertEqual(s.hasGap, true, "\(silent)")
            XCTAssertNil(s.quality)
            XCTAssertNil(s.msi)
        }
        XCTAssertNotNil(try run(30..<30, end: 60).quality)
    }

    /// The boots may sleep in the lift. That is no gap in the run before.
    func testSilenceAfterTheRunIsNoGap() throws {
        let e = rated()
        var events = go(e, 0..<60, from: 2000)
        events += go(e, 60..<65, .stand, from: 1820, gps: 0)
        for t in 65..<120 { events += e.barometer(altitude: 1820 + 2 * Double(t - 65), t: Double(t)) }
        let s = try XCTUnwrap(runs(events).first).summary
        XCTAssertNotEqual(s.hasGap, true)
        XCTAssertNotNil(s.quality)
        XCTAssertLessThan(s.end, 66)
    }

    func testDescentWithoutTurnsIsKeptWithoutTechnique() throws {
        let e = rated()
        let run = try XCTUnwrap(runs(go(e, 0..<120, .glide, from: 2000, boots: false) + e.finish()).first), s = run.summary
        XCTAssertEqual(s.turnCount, 0)
        XCTAssertFalse(s.measured)
        XCTAssertEqual(s.hasGap, true)
        XCTAssertNil(s.quality)
        XCTAssertNil(s.msi)
        XCTAssertGreaterThan(s.descent, 250)
        XCTAssertGreaterThan(s.distance, 900)
        XCTAssertEqual(s.topSpeed, 11)
        XCTAssertGreaterThan(run.track.count, 80)
        XCTAssertTrue(run.track.allSatisfy { $0.edges().left == nil && $0.knownSpeed == 11 })
        let copy = try JSONDecoder().decode(FinishedRun.self, from: JSONEncoder().encode(run))
        XCTAssertEqual(copy.summary, s)
        // it may have been a gondola, so it counts only when the rider says so
        XCTAssertNil(s.confirmed)
        XCTAssertTrue(s.needsConfirmation)
        XCTAssertFalse(s.countsInTotals)
        XCTAssertEqual([e.live.descent, e.live.distance, e.live.topSpeed], [0, 0, 0])
        for answer in [true, false] {
            var a = s
            a.confirmed = answer
            XCTAssertEqual(a.countsInTotals, answer)
            XCTAssertFalse(a.needsConfirmation)
        }
        // runs with turns and phone runs need no answer
        let skied = rated()
        let run2 = try XCTUnwrap(runs(go(skied, 0..<60, from: 2000) + skied.finish()).first).summary
        XCTAssertGreaterThan(skied.live.descent, 100)
        var phone = RunSummary()
        phone.phone = PhoneSummary()
        for r in [run2, phone] {
            XCTAssertTrue(r.countsInTotals)
            XCTAssertFalse(r.needsConfirmation)
        }

        // boots that work and see no turn: riding a lift down
        let down = rated()
        XCTAssertTrue(runs(go(down, 0..<120, .glide, from: 2000) + down.finish()).isEmpty)
        // too short to be a run
        let short = rated()
        XCTAssertTrue(runs(go(short, 0..<20, .glide, from: 2000, boots: false) + short.finish()).isEmpty)
    }

    func testABreakWithoutGPSEndsTheRun() throws {
        let e = rated()
        var events = go(e, 0..<60, from: 2000)
        XCTAssertEqual(e.live.phase, .run)
        events += go(e, 60..<110, .stand, from: 1820, gps: nil)
        XCTAssertTrue(runs(events).isEmpty)
        events += go(e, 110..<600, .stand, from: 1820, gps: nil)
        let run = try XCTUnwrap(runs(events).first)
        XCTAssertEqual(run.summary.end, 60, accuracy: 3, "the last movement")
        XCTAssertNotNil(run.summary.quality)
        XCTAssertLessThanOrEqual(run.track.last!.t, run.summary.end)
        XCTAssertEqual(e.live.state, .pause)
        XCTAssertEqual(e.live.phase, .uncertain)
        // the way on is a run of its own
        events += go(e, 600..<660, from: 1820) + e.finish()
        XCTAssertEqual(runs(events).count, 2)
        XCTAssertGreaterThan(runs(events)[1].summary.start, 599)
    }

    /// Without the barometer nobody can tell. The run stays open, but it does not get longer.
    func testABreakWithoutBarometerKeepsTheRunOpen() throws {
        for boots in [true, false] {
            let e = rated()
            let events = go(e, 0..<60, from: 2000) + go(e, 60..<300, .stand, from: 1820, boots: boots, gps: nil, barometer: false)
            XCTAssertTrue(runs(events).isEmpty)
            XCTAssertEqual(e.live.phase, .run)
            XCTAssertLessThan(try XCTUnwrap(runs(e.finish()).first).summary.end, 65)
        }
    }

    /// GPS and the boots go silent at the moment of stopping. The barometer alone ends the run, without STOP: its
    /// filter needs 30 s to show the level, and then the 60 s begin. Moving boots would get 180 s.
    func testSilentBootsOnTheLevelEndTheRun() throws {
        let e = rated()
        let before = go(e, 0..<60, from: 2000) + go(e, 60..<120, .stand, from: 1820, boots: false, gps: nil)
        XCTAssertTrue(runs(before).isEmpty)
        let run = try XCTUnwrap(runs(go(e, 120..<155, .stand, from: 1820, boots: false, gps: nil)).first)
        XCTAssertEqual(run.summary.end, 60, accuracy: 3)
    }

    /// The boots go silent after a minute of steps on the level. The 60 s begin with the silence, although the last
    /// steps are still in the 10 s window of the detector.
    func testTheQuietMinuteBeginsWithTheSilence() {
        let e = rated()
        var events = go(e, 0..<60, from: 2000)
        for i in 6000..<12000 {
            let t = Double(i) / 100, b = BodySample(roll: 15 * sin(.pi * t))
            events += e.process(t: t, b, b)
            if i % 100 == 0 { events += e.barometer(altitude: 1820, t: t) }
        }
        events += go(e, 120..<175, .stand, from: 1820, boots: false, gps: nil)
        XCTAssertTrue(runs(events).isEmpty)
        XCTAssertEqual(runs(go(e, 175..<185, .stand, from: 1820, boots: false, gps: nil)).count, 1)
    }

    /// GPS is lost at the moment of stopping, and then the rider walks: 1 s steps with 15 degrees of roll.
    func testStepsOnTheLevelEndTheRun() throws {
        let e = rated()
        var events = go(e, 0..<60, from: 2000)
        for i in 6000..<30000 {
            let t = Double(i) / 100, b = BodySample(roll: 15 * sin(.pi * t))
            events += e.process(t: t, b, b)
            if i % 100 == 0 { events += e.barometer(altitude: 1820, t: t) }
        }
        let run = try XCTUnwrap(runs(events).first)
        XCTAssertEqual(run.summary.end, 60, accuracy: 3)
        XCTAssertLessThan(run.turns.count, 65)
        XCTAssertTrue(run.turns.allSatisfy { $0.end <= run.summary.end })
    }

    /// GPS is lost during a short stop, and the rider goes on. The barometer shows it, so the run goes on as well.
    func testSkiingOnFromAStopWithoutGPS() throws {
        let e = rated()
        var events = go(e, 0..<60, from: 2000)
        events += go(e, 60..<68, .stand, from: 1820, gps: 0)
        events += go(e, 68..<120, from: 1820, gps: nil)
        events += go(e, 120..<150, from: 1664)
        XCTAssertTrue(runs(events).isEmpty)
        let s = try XCTUnwrap(runs(events + e.finish()).first).summary
        XCTAssertGreaterThan(s.end, 145)
        XCTAssertGreaterThan(s.turnCount, 120)
        XCTAssertNotEqual(s.hasGap, true)
    }

    /// Standing explains only the silence while standing.
    func testSilenceThatGoesOnAfterAStopIsAGap() throws {
        for (silent, gap) in [(62..<66, false), (62..<78, true)] {
            let e = rated()
            var events = go(e, 0..<60, from: 2000)
            for t in 60..<90 {
                let standing = t < 70
                events += go(e, t..<(t + 1), standing ? .stand : .ski, from: standing ? 1820 : 1820 - 3 * Double(t - 70),
                             boots: !silent.contains(t), gps: standing ? 0 : 11)
            }
            let s = try XCTUnwrap(runs(events + e.finish()).first).summary
            XCTAssertEqual(s.hasGap == true, gap, "\(silent)")
            XCTAssertEqual(s.quality == nil, gap)
        }
    }

    func testClockSetBackDoesNotStopTheEngine() {
        let e = SessionEngine()
        _ = e.process(t: 50_000, BodySample(), BodySample())
        XCTAssertGreaterThanOrEqual(ride(e, turns: 6) { _ in 0 }.count, 5)
        XCTAssertEqual(e.live.t, 6, accuracy: 0.3)
    }

    func testSavedNamesStayWhileTitlesAreEnglish() {
        XCTAssertEqual(SwingKind.allCases.map(\.rawValue), ["Kurzschwung", "Mittelradius", "GS-Carve", "Gedriftet"])
        XCTAssertEqual(Surface.allCases.map(\.rawValue), ["Eis", "Hartschnee", "Griffig", "Sulz / Tiefschnee"])
        XCTAssertEqual(SkiState(rawValue: "Abfahrt")?.title, "Run")
        XCTAssertEqual(SwingKind.allCases.map(\.title), ["Short turn", "Medium turn", "Long turn", "Skidded"])
        XCTAssertEqual(Surface.allCases.map(\.title), ["Ice", "Hard snow", "Grippy", "Slush / powder"])
    }
}
