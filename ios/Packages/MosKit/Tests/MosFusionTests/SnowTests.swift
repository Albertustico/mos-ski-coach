import Foundation
import XCTest
@testable import MosBLE
@testable import MosFusion

/// What recordings on snow have and clean calculated turns do not: a ski that shakes, legs that flex and sway, sensors with a wrong zero,
/// snowplough and A-frame, skating and swinging legs. Calculated, no recording. The measurements behind it are in tools/bench/turns.
final class SnowTests: XCTestCase {
    /// One boot. Angles in deg, times in s. The orientation is exact, only the rates and the acceleration are shaken.
    private struct Boot {
        var rBS = MountCalibration.matrix(x: Vec3(1, 0.4, 0), z: Vec3(0.2, -0.3, 0.9))
        var stand = 6.0
        var edge = 40.0, turn = 1.2
        /// Change of direction in one turn, and how far the knees bend in it.
        var arc = 60.0, flex = 0.0
        /// A quick push at the change of edge: how much of it tips the boot, and how much bends it forward or back.
        var push = 0.0, bend = 0.0
        var toeIn = 0.0
        /// deg/s and g of vibration.
        var shake = 0.0, knock = 0.0
        var sway = 0.0
        var gravity = 1.0

        private func attitude(_ t: Double) -> Mat3 {
            let p = Double.pi / turn, s = t - stand, on = s > 0
            let roll = (on ? edge * sin(p * s) + push * sin(3 * p * s) : 0) * rad
            let bent = flex * pow(sin(p * s), 2) + flex * 0.4 * sin(2.3 * p * s) + bend * sin(3 * p * s)
            let pitch = (on ? bent : sway / 9 * sin(9 * t)) * rad
            let yaw = (on ? arc / 2 * cos(p * s) : arc / 2) * rad + toeIn * rad
            let rx = Mat3(Vec3(1, 0, 0), Vec3(0, cos(roll), -sin(roll)), Vec3(0, sin(roll), cos(roll)))
            let ry = Mat3(Vec3(cos(pitch), 0, sin(pitch)), Vec3(0, 1, 0), Vec3(-sin(pitch), 0, cos(pitch)))
            let rz = Mat3(Vec3(cos(yaw), -sin(yaw), 0), Vec3(sin(yaw), cos(yaw), 0), Vec3(0, 0, 1))
            return rz * (ry * rx)
        }
        func sample(_ t: Double) -> SensorSample {
            let r = attitude(t), e = 1e-4
            let d = r.transposed * attitude(t + e)
            var w = Vec3(d.r2.y - d.r1.z, d.r0.z - d.r2.x, d.r1.x - d.r0.y) * (1 / (2 * e))
            var a = r.transposed * Vec3(0, 0, 9.81 * gravity)
            if t > stand {
                w = w + Vec3(buzz(t, 0), buzz(t, 1), buzz(t, 2)) * (shake * rad)
                a = a + Vec3(buzz(t, 3), buzz(t, 4), buzz(t, 5)) * (knock * 9.81)
            }
            return SensorSample(t: t, q: Quat(matrix: r * rBS), acc: rBS.transposed * a, gyro: rBS.transposed * w)
        }
    }
    /// 13 to 47 Hz without a pattern that repeats in a turn, effective value 1.
    private static func buzz(_ t: Double, _ k: Int) -> Double {
        [13.3, 21.7, 33.1, 46.9].enumerated().reduce(0) { $0 + sin(2 * .pi * ($1.element + 0.37 * Double(k)) * t + Double($1.offset * 5 + k)) } / 2.0.squareRoot()
    }
    private func feed(_ c: inout Calibrator, _ boot: Boot, _ range: Range<Double>, speed: Double? = 9, descending: Bool = true) -> [(Double, Calibrator.Event)] {
        var out: [(Double, Calibrator.Event)] = [], last = Int(max(0, range.lowerBound - boot.stand) / boot.turn)
        for i in Int(range.lowerBound * 104)..<Int(range.upperBound * 104) {
            let t = Double(i) / 104, n = Int(max(0, t - boot.stand) / boot.turn)
            if n != last { last = n; if let e = c.turnFinished() { out.append((t, e)) } }
            if let e = c.process(boot.sample(t), speed: t < boot.stand ? 0 : speed, descending: descending) { out.append((t, e)) }
        }
        return out
    }

    // MARK: calibration

    /// Flexing and vibration turn the boot as fast as the turns do. The old axis from the gyroscope never became clear then.
    func testCalibrationOnAShakingSkiWithBendingKnees() throws {
        for rBS in [MountCalibration.matrix(x: Vec3(1, 0.4, 0), z: Vec3(0.2, -0.3, 0.9)), MountCalibration.matrix(x: Vec3(-0.8, 0.5, 0.1), z: Vec3(-0.1, 0.2, 1))] {
            let boot = Boot(rBS: rBS, flex: 12, shake: 60, knock: 0.5)
            var c = Calibrator()
            let events = feed(&c, boot, 0..<26)
            XCTAssertEqual(events.map(\.1), [.calibrated])
            XCTAssertLessThan(try XCTUnwrap(events.first).0, 16)
            let m = try XCTUnwrap(c.mount)
            XCTAssertLessThan(m.rBS.r0.angle(to: rBS.r0), 6)
            XCTAssertLessThan(m.rBS.r2.angle(to: rBS.r2), 1)
        }
    }

    /// A leg in a boot sways, and the zero of the sensor makes gravity up to 0.1 g too long. Both used to look like movement for ever.
    func testStandingWithSwayingLegsAndAWrongZeroIsStanding() {
        for gravity in [0.94, 1.06] {
            var c = Calibrator()
            _ = feed(&c, Boot(sway: 6, gravity: gravity), 0..<6)
            XCTAssertEqual(c.phase, .ride, "\(gravity)")
        }
        var moving = Calibrator()
        _ = feed(&moving, Boot(sway: 25), 0..<6)
        XCTAssertEqual(moving.phase, .stand)
    }

    /// With a packet lost or overtaken every second there was never a standstill without a hole, and so no calibration all day.
    func testLostPacketsDoNotPreventTheCalibration() {
        // one packet that was filled in, one and two that are missing
        for (lost, filled) in [(1, true), (1, false), (2, false)] {
            var config = FusionConfig()
            config.stillSeconds = 5
            var c = Calibrator(config: config)
            let boot = Boot(stand: 8, sway: 3)
            var events: [Calibrator.Event] = []
            for i in 0..<(26 * 104) {
                var s = boot.sample(Double(i) / 104)
                if i / 4 % 25 < lost { guard filled else { continue }; s.reconstructed = true }
                if let e = c.process(s, speed: s.t < 8 ? 0 : 9) { events.append(e) }
            }
            XCTAssertEqual(events, [.calibrated], "\(lost) \(filled)")
        }
        // half a second is long enough to take a step
        var c = Calibrator()
        for i in 0..<(12 * 104) where i % 156 > 52 { _ = c.process(Boot(stand: 20).sample(Double(i) / 104), speed: 0) }
        XCTAssertEqual(c.phase, .stand)
    }

    func testOnlySkiingTeachesTheAxis() {
        var lift = Calibrator(), flat = Calibrator(), straight = Calibrator()
        _ = feed(&lift, Boot(edge: 10, flex: 20), 0..<40, speed: 4, descending: false)
        _ = feed(&flat, Boot(edge: 10, arc: 4), 0..<40)             // skating: the edge changes, the way hardly does
        _ = feed(&straight, Boot(edge: 0, arc: 0, flex: 15, shake: 60, knock: 0.5), 0..<40)
        for c in [lift, flat, straight] { XCTAssertEqual(c.phase, .ride); XCTAssertNil(c.mount) }
    }

    /// In a snowplough the boots point inwards, and so does the axis found there. Clear turns put it right without a new calibration.
    func testTheAxisOfASnowploughIsCorrectedByRealTurns() throws {
        var c = Calibrator()
        let plough = Boot(rBS: MountCalibration.matrix(x: Vec3(1, 0.3, 0), z: Vec3(0, 0, 1)), edge: 9, turn: 2, arc: 50)
        XCTAssertEqual(feed(&c, plough, 0..<20).map(\.1), [.calibrated])
        // the same sensor, but until now the boot was turned inwards by 16 deg against the way it leaned
        var clear = plough
        clear.rBS = MountCalibration.matrix(x: Vec3(1, 0.3 + 0.32, 0), z: Vec3(0, 0, 1))
        clear.edge = 35; clear.stand = 20
        let events = feed(&c, clear, 20.1..<45)
        XCTAssertEqual(events.map(\.1), [.corrected])
        XCTAssertEqual(c.phase, .done)
        XCTAssertLessThan(try XCTUnwrap(c.mount).rBS.r0.angle(to: clear.rBS.r0), 3)
        XCTAssertFalse(c.slipSuspected)
    }

    /// Whoever bends the knees with every change of edge tilts the axis of the rates in every turn. The lean shows that nothing moved.
    func testBendingAtTheChangeOfEdgeIsNoSlippedSensor() {
        var c = Calibrator()
        let boot = Boot(push: 8, bend: 7)
        c.restore(MountCalibration(rBS: boot.rBS, theta0: 0), confirmed: true)
        XCTAssertEqual(feed(&c, boot, 6..<40).map(\.1), [])
        XCTAssertFalse(c.slipSuspected)
        XCTAssertEqual(c.phase, .done)
    }

    // MARK: offset of the gyroscope

    /// The sensor says in every packet whether it knows its offset. Until then its angles prove nothing.
    func testAnUnknownOffsetRatesNothing() throws {
        var packet = [UInt8](repeating: 0, count: 88)
        packet[7] = 4
        for k in 0..<4 { packet[9 + 20 * k] = 0x40 }
        XCTAssertEqual(MosProtocol.decodeImu(Data(packet))?.samples.allSatisfy(\.offsetUnknown), true)
        packet[6] = 2
        XCTAssertEqual(MosProtocol.decodeImu(Data(packet))?.samples.contains(where: \.offsetUnknown), false)

        var c = Calibrator()
        c.restore(MountCalibration(rBS: Boot().rBS, theta0: 0), confirmed: true)
        var s = Boot().sample(1)
        _ = c.process(s, speed: 0)
        XCTAssertEqual(c.body(s)?.quality, .measured)
        XCTAssertEqual(c.progress, 1)
        s.offsetUnknown = true; s.t += 0.01
        _ = c.process(s, speed: 0)
        XCTAssertEqual(c.body(s)?.quality, .doubtful)
        XCTAssertLessThan(c.progress, 1)
        XCTAssertEqual(c.text, Calibrator.Phase.stand.rawValue)
    }

    /// The generous limit for standing still may only be on while nobody turns: a long slow bend would be taken for an offset.
    func testTheSensorsMayLearnTheirOffsetOnlyAtRest() {
        let e = SessionEngine()
        var said: [(Double, Bool)] = []
        func take(_ events: [SessionEngine.Event], _ t: Double) { for case .generousOffset(let on) in events { said.append((t, on)) } }
        let boot = Boot()
        for i in 0..<(60 * 104) {
            let t = Double(i) / 104
            if i % 104 == 0 {
                take(e.barometer(altitude: 2000 - 3 * max(0, t - 6), t: t), t)
                take(e.location(LocationFix(t: t, lat: 47 - max(0, t - 6) * 8e-5, lon: 12, speed: t < 6 ? 0 : 9, course: 180, accuracy: 4)), t)
            }
            for side in Side.allCases { take(e.sensor([boot.sample(t)], side: side), t) }
        }
        XCTAssertEqual(said.map(\.1), [true, false])
        XCTAssertLessThan(said.last?.0 ?? 99, 8.5)
    }

    /// Without GPS the height shows that somebody skis. Swinging legs on a level way or on the lift still teach nothing.
    func testTheWayDownWithoutGPSCalibratesToo() {
        func calibrated(_ sink: Double?) -> (sides: Int, turns: Int) {
            let e = SessionEngine(), boot = Boot()
            var sides = 0, turns = 0
            for i in 0..<(60 * 104) {
                let t = Double(i) / 104
                var events = Side.allCases.flatMap { e.sensor([boot.sample(t)], side: $0) }
                if i % 104 == 0, let sink { events += e.barometer(altitude: 2000 - sink * max(0, t - 6), t: t) }
                for x in events {
                    if case .calibrated = x { sides += 1 }
                    if case .turn = x { turns += 1 }
                }
            }
            return (sides, turns)
        }
        let down = calibrated(3)
        XCTAssertEqual(down.sides, 2)
        XCTAssertGreaterThan(down.turns, 15)
        for no in [calibrated(0), calibrated(-2), calibrated(nil)] { XCTAssertEqual(no.sides, 0) }
    }

    /// Whoever turns on the spot for seconds must not teach it either. Two boots that sway against each other are standing.
    func testTurningOnTheSpotIsNoOffset() {
        func allowed(_ rate: Double, _ other: Double) -> Bool? {
            let e = SessionEngine(), boot = Boot(stand: 99)
            var last: Bool?
            for i in 0..<(16 * 104) {
                let t = Double(i) / 104
                if i % 104 == 0 { _ = e.location(LocationFix(t: t, lat: 47, lon: 12, speed: 0, course: 180, accuracy: 4)) }
                for (n, side) in Side.allCases.enumerated() {
                    var s = boot.sample(t)
                    if t > 10 {
                        let r = (n == 0 ? rate : other) * rad, a = r * (t - 10)
                        s.gyro = s.gyro + s.q.matrix.transposed * Vec3(0, 0, r)
                        s.q = Quat(matrix: Mat3(Vec3(cos(a), -sin(a), 0), Vec3(sin(a), cos(a), 0), Vec3(0, 0, 1)) * s.q.matrix)
                    }
                    for case .generousOffset(let on) in e.sensor([s], side: side) { last = on }
                }
            }
            return last
        }
        XCTAssertEqual(allowed(0, 0), true)
        XCTAssertEqual(allowed(8, 8), false)
        XCTAssertEqual(allowed(-5, -6), false)
        XCTAssertEqual(allowed(8, -8), true)
        XCTAssertEqual(allowed(8, 0), true)
    }

    // MARK: turns

    /// Turns straight into the engine, with the mounting known. `change` gets the time, the number of the turn and both boots.
    private func ride(_ count: Int, edge: Double = 40, turn: Double = 1.2, rate: Double = 60, rest: Double = 0,
                      _ change: (Double, Int, inout BodySample, inout BodySample) -> Void = { _, _, _, _ in }) -> (turns: [TurnMetrics], engine: SessionEngine) {
        var config = FusionConfig()
        config.minTurn = 0.4
        let e = SessionEngine(config: config)
        var turns: [TurnMetrics] = []
        let whole = turn + rest
        for i in 0..<Int((Double(count) * whole + 1) * 104) {
            let t = Double(i) / 104, n = Int(t / whole), s = t - Double(n) * whole, sign = n % 2 == 0 ? 1.0 : -1
            let wave = s < turn ? sign * sin(.pi * s / turn) : 0
            var a = BodySample(roll: edge * wave, yawRate: -rate * wave * .pi / 2, g: 1 + 0.6 * abs(wave))
            var b = a
            change(t, n, &a, &b)
            for case .turn(let m) in e.process(t: t, a, b) { turns.append(m) }
        }
        return (turns, e)
    }

    /// The outside ski always tips more: that is a style, no crooked sensor, although the difference is the same to both sides.
    func testAnAFrameIsNoCrookedSensor() {
        let frame = ride(12) { _, _, a, b in let more = 13.5 * min(1, abs(a.roll) / 30) / 2; a.roll += more; b.roll -= more }
        XCTAssertFalse(frame.engine.live.mountDoubt)
        XCTAssertGreaterThan(frame.turns.filter { $0.reliable == true }.count, 9)
    }

    /// Backwards the boots lean to one side and turn to the other. One such turn may be a leg, two in a row are not rated.
    func testTurnsBackwardsAreNotRated() {
        func rated(_ backwards: ClosedRange<Int>) -> [Bool] {
            ride(12) { _, n, a, b in if backwards.contains(n) { a.yawRate = -a.yawRate; b.yawRate = a.yawRate } }.turns.map { $0.reliable == true }
        }
        let plain = rated(99...99)
        XCTAssertGreaterThan(plain.filter { $0 }.count, 9)
        XCTAssertEqual(rated(5...5), plain)
        XCTAssertLessThanOrEqual(rated(0...11).filter { $0 }.count, 1)
    }

    /// The turns that showed it were measured with the same crooked sensor.
    func testACrookedSensorTakesTheRatingFromTheTurnsThatShowIt() throws {
        let crooked = SessionEngine()
        var run: FinishedRun?, live: [Bool] = []
        for i in 0..<(40 * 104) {
            let t = Double(i) / 104
            if i % 104 == 0 {
                _ = crooked.barometer(altitude: 2000 - 3 * t, t: t)
                _ = crooked.location(LocationFix(t: t, lat: 47 - t * 9e-5, lon: 12, speed: 10, course: 180, accuracy: 4))
            }
            let wave = sin(.pi * t / 1.2)
            let a = BodySample(roll: 40 * wave + 12, yawRate: -90 * wave, g: 1.3), b = BodySample(roll: 40 * wave, yawRate: -90 * wave, g: 1.3)
            for case .turn(let m) in crooked.process(t: t, a, b) { live.append(m.reliable == true) }
        }
        for case .runFinished(let r) in crooked.finish() { run = r }
        XCTAssertTrue(crooked.live.mountDoubt || run != nil)
        XCTAssertTrue(live.contains(true))              // nobody could know at first
        let turns = try XCTUnwrap(run).turns
        XCTAssertGreaterThan(turns.count, 15)
        XCTAssertTrue(turns.allSatisfy { $0.reliable != true && $0.quality == nil })
    }

    func testASnowploughIsNoCrookedSensor() {
        let plough = ride(12, edge: 9, turn: 2, rate: 25) { _, _, a, b in a.roll += 10; b.roll -= 10 }
        XCTAssertFalse(plough.engine.live.mountDoubt)
        let rated = plough.turns.filter { $0.reliable == true }
        XCTAssertGreaterThan(rated.count, 9)
        // both boots turn at the same rate in it, and still nobody may call it parallel
        XCTAssertTrue(rated.allSatisfy { $0.wedge == true && !$0.aFrame && $0.parallelism < 80 })
    }

    func testACrookedSensorIsStillFound() {
        for tilt in [12.0, -12] {
            XCTAssertTrue(ride(12) { _, _, a, _ in a.roll += tilt }.engine.live.mountDoubt, "\(tilt)")
        }
        // both boots on their outside edges at little edge is no snowplough
        XCTAssertTrue(ride(12, edge: 12, turn: 2, rate: 25) { _, _, a, b in a.roll -= 6; b.roll += 6 }.engine.live.mountDoubt)
    }

    /// The ski shakes the boots, each in its own way. That says nothing about how parallel they are, how hard the turn was or its style.
    func testVibrationDoesNotChangeTheTechnique() throws {
        let calm = ride(12), shaken = ride(12) { t, _, a, b in
            a.yawRate += 45 * Self.buzz(t, 0); b.yawRate += 45 * Self.buzz(t, 1)
            a.linY += 5 * Self.buzz(t, 2); b.linY += 5 * Self.buzz(t, 3)
            a.linX += 5 * Self.buzz(t, 4); b.linX += 5 * Self.buzz(t, 5)
            a.g = abs(a.g + 0.6 * Self.buzz(t, 6)); b.g = abs(b.g + 0.6 * Self.buzz(t, 7))
        }
        XCTAssertEqual(shaken.turns.count, calm.turns.count)
        for (a, b) in zip(calm.turns, shaken.turns).dropFirst() {
            XCTAssertEqual(a.parallelism, b.parallelism, accuracy: 8)
            XCTAssertEqual(a.gPeak, b.gPeak, accuracy: 0.25)
            XCTAssertNotEqual(b.drift, true)
            let qa = try XCTUnwrap(a.quality), qb = try XCTUnwrap(b.quality)
            XCTAssertEqual(qa.rotary, qb.rotary, accuracy: 8)
        }
    }

    func testTheApexSignalSurvivesVibration() {
        var detector = ApexDetector()
        var hits = 0
        for i in 0..<1040 {
            let t = Double(i) / 104, wave = sin(.pi * t)
            var a = BodySample(roll: 40 * wave, g: 1.4)
            a.linY = 0.5 * Self.buzz(t, 0)                          // what the filter of 3 Hz leaves of 5 m/s^2
            if detector.push(PairedSample(t: t, left: a, right: a)) != nil { hits += 1 }
        }
        XCTAssertGreaterThanOrEqual(hits, 9)
    }

    /// Skating steps and legs that swing on the chair change the edge, but not the direction.
    func testChangingEdgesWithoutADirectionIsNoTurn() {
        XCTAssertEqual(ride(20, edge: 14, rate: 6).turns.count, 0)
        XCTAssertGreaterThan(ride(20, edge: 14, rate: 30).turns.count, 17)
        XCTAssertGreaterThan(ride(20, edge: 40, rate: 6).turns.count, 17)       // tipped that far it is a turn, however little the legs rotate
    }

    func testALongTurnCountsAndATraverseDoesNot() {
        let long = ride(6, edge: 30, turn: 8, rate: 12)
        XCTAssertGreaterThanOrEqual(long.turns.count, 5)
        XCTAssertTrue(long.turns.allSatisfy { $0.reliable == true })
        XCTAssertEqual(ride(6, edge: 30, turn: 8, rate: 3).turns.count, 0)
    }

    /// Two turns in the same direction with something else in between: the second one is not rated, but it is no fault of the sensors.
    func testATurnInTheSameDirectionDoesNotCostTheRunItsScore() throws {
        let e = SessionEngine()
        e.enforceQuality = true
        for side in Side.allCases { e.restoreCalibration(MountCalibration(rBS: .identity, theta0: 0), side: side, confirmed: true) }
        let boot = Boot(rBS: .identity, stand: 1)
        var turns: [TurnMetrics] = [], run: FinishedRun?
        func take(_ events: [SessionEngine.Event]) {
            for x in events { if case .turn(let m) = x { turns.append(m) } else if case .runFinished(let r) = x { run = r } }
        }
        // after 20 and 25 turns a second in which only the edge changes, and then the same side again
        let jumps = [1 + 20 * 1.2, 1 + 25 * 1.2]
        for i in 0..<(45 * 104) {
            let t = Double(i) / 104
            var s = t, tip: Boot?
            for (k, j) in jumps.enumerated() {
                let at = j + Double(k) * 2.2
                if t >= at { s -= t >= at + 1 ? 2.2 : 0 }
                if t >= at, t < at + 1 { tip = Boot(rBS: .identity, stand: at, edge: k == 0 ? 12 : -12, turn: 1, arc: 0) }
            }
            var x = tip?.sample(t) ?? boot.sample(s)
            x.t = t
            for side in Side.allCases { e.health.add([x], side: side, arrival: t + 0.02); take(e.sensor([x], side: side)) }
            if i % 104 == 0 {
                take(e.barometer(altitude: 2000 - 3 * t, t: t))
                take(e.location(LocationFix(t: t, lat: 47 - t * 8e-5, lon: 12, speed: 9, course: 180, accuracy: 4)))
            }
        }
        take(e.finish())
        let summary = try XCTUnwrap(run).summary
        let twice = zip(turns, turns.dropFirst()).filter { $0.isRight == $1.isRight }
        XCTAssertGreaterThan(twice.count, 0)
        XCTAssertTrue(twice.allSatisfy { $0.1.reliable != true })
        XCTAssertNotNil(summary.altoIQ)
    }

    // MARK: first run of the day

    /// The first turns teach the mounting. They are not rated, but the turns after them are, and nothing counts as lost.
    func testTheFirstRunOfTheDayGetsAScore() throws {
        var config = FusionConfig()
        config.minTurn = 0.4; config.stillSeconds = 5
        let e = SessionEngine(config: config)
        e.enforceQuality = true
        let boots: [Side: Boot] = [.left: Boot(flex: 8, shake: 40, knock: 0.4),
                                   .right: Boot(rBS: MountCalibration.matrix(x: Vec3(-0.8, 0.5, 0.1), z: Vec3(-0.1, 0.2, 1)), flex: 8, shake: 40, knock: 0.4)]
        var run: FinishedRun?, calibrated = 0
        func take(_ events: [SessionEngine.Event]) {
            for x in events { if case .calibrated = x { calibrated += 1 } else if case .runFinished(let r) = x { run = r } }
        }
        for i in 0..<(50 * 104) {
            let t = Double(i) / 104
            for side in Side.allCases {
                let s = boots[side]!.sample(t)
                e.health.add([s], side: side, arrival: t + 0.02)
                take(e.sensor([s], side: side))
            }
            if i % 104 == 0 {
                let ridden = max(0, t - 6)
                take(e.barometer(altitude: 2000 - 3 * ridden, t: t))
                take(e.location(LocationFix(t: t, lat: 47 - ridden * 8e-5, lon: 12, speed: t < 6 ? 0 : 9, course: 180, accuracy: 4)))
            }
        }
        take(e.finish())
        XCTAssertEqual(calibrated, 2)
        let summary = try XCTUnwrap(run).summary
        XCTAssertNotNil(summary.altoIQ)
        XCTAssertNotEqual(summary.hasGap, true)
    }
}
