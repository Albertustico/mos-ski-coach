import Foundation
import XCTest
@testable import MosCoachCore
@testable import MosFusion

/// Simulated ski days with the iPhone in the thigh pocket. No real recording exists yet.
final class PhoneTests: XCTestCase {
    private struct Phase { var seconds: Double; var speed: Double; var climb: Double; var turn: Double; var period = 2.0; var fidget = 0.0 }

    /// World attitude of the thigh: yaw (left positive), forward flexion, sideways inclination.
    private func thigh(yaw: Double, flex: Double, lean: Double) -> Mat3 {
        func m(_ a: Double, _ f: (Double, Double) -> Mat3) -> Mat3 { f(cos(a * rad), sin(a * rad)) }
        let z = m(yaw) { c, s in Mat3(Vec3(c, -s, 0), Vec3(s, c, 0), Vec3(0, 0, 1)) }
        let y = m(flex) { c, s in Mat3(Vec3(c, 0, s), Vec3(0, 1, 0), Vec3(-s, 0, c)) }
        let x = m(lean) { c, s in Mat3(Vec3(1, 0, 0), Vec3(0, c, -s), Vec3(0, s, c)) }
        return z * x * y
    }

    /// `turn`: peak turn rate in deg/s, half a period is one turn. Returns the events.
    private func ride(_ phases: [Phase], mount: Mat3, finish: Bool = false) -> [SessionEngine.Event] {
        let engine = SessionEngine(phone: true)
        var events: [SessionEngine.Event] = []
        var t0 = 0.0, yaw0 = 0.0, alt = 1800.0
        for p in phases {
            let w = 2 * Double.pi / p.period
            func rate(_ t: Double) -> Double { p.turn * sin(w * t) }                        // to the right
            func yaw(_ t: Double) -> Double { yaw0 + p.turn / w * (cos(w * t) - 1) + p.fidget * sin(5 * t) }
            func lean(_ t: Double) -> Double { atan2(p.speed * rate(t) * rad, 9.81) * deg }
            // the leg bends and stretches once per turn, and shakes on the snow at a frequency of its own
            func flex(_ t: Double) -> Double { 35 + (p.speed > 2 ? 12 * cos(2 * w * t) + 4 * sin(9 * t) : 0) }
            func pose(_ t: Double) -> Mat3 { thigh(yaw: yaw(t), flex: flex(t), lean: lean(t)) * mount }
            for i in 0..<Int(p.seconds * 100) {
                let t = Double(i) / 100, e = 1e-4
                let r = pose(t), d = r.transposed * pose(t + e)
                let twist = Vec3(d.r2.y - d.r1.z, d.r0.z - d.r2.x, d.r1.x - d.r0.y), scale: Double = 1 / (2 * e)
                let gyro = twist * scale
                let g = r.transposed * Vec3(0, 0, -1)
                let pull = p.speed * rate(t) * rad / 9.81
                let bump = p.speed > 2 ? 0.1 * sin(60 * t) : 0
                events += engine.phone(PhoneSample(t: t0 + t, gravity: g, rotation: gyro,
                                                   acceleration: r.transposed * Vec3(0, pull, -1 - bump)))
                if i % 100 == 0 {
                    events += engine.barometer(altitude: alt + p.climb * t, t: t0 + t)
                    events += engine.location(LocationFix(t: t0 + t, lat: 47.5 - (t0 + t) * 8e-5, lon: 12.2, speed: p.speed, course: 180))
                }
            }
            t0 += p.seconds
            yaw0 = yaw(p.seconds)
            alt += p.climb * p.seconds
        }
        if finish { events += engine.finish() }
        return events
    }

    private func runs(_ e: [SessionEngine.Event]) -> [FinishedRun] { e.compactMap { if case .runFinished(let r) = $0 { return r } else { return nil } } }
    private func states(_ e: [SessionEngine.Event]) -> [SkiState] { e.compactMap { if case .state(let s, _) = $0 { return s } else { return nil } } }

    private let pockets: [(String, Mat3)] = [
        ("upright", Mat3(Vec3(0, 0, 1), Vec3(1, 0, 0), Vec3(0, 1, 0))),
        ("upside down", Mat3(Vec3(0, 0, 1), Vec3(-1, 0, 0), Vec3(0, -1, 0))),
        ("crooked", MountCalibration.matrix(x: Vec3(0.5, -0.6, 0.4), z: Vec3(0.3, 0.8, 0.5))),
    ]

    func testDayInAnyPocketPosition() throws {
        // standing, 60 turns of 1 s at 36 km/h, chair lift with moving legs
        let day = [Phase(seconds: 20, speed: 0, climb: 0, turn: 0),
                   Phase(seconds: 60, speed: 10, climb: -3, turn: 45),
                   Phase(seconds: 70, speed: 5, climb: 2, turn: 0, fidget: 8)]
        for (name, mount) in pockets {
            let e = ride(day, mount: mount)
            XCTAssertEqual(states(e), [.run, .lift], name)
            let r = try XCTUnwrap(runs(e).first, name)
            XCTAssertEqual(runs(e).count, 1, name)
            let s = r.summary, p = try XCTUnwrap(s.phone)
            XCTAssertGreaterThanOrEqual(s.turnCount, 40, name)
            XCTAssertLessThanOrEqual(s.turnCount, 61, name)
            XCTAssertLessThanOrEqual(abs(r.turns.filter(\.isRight).count * 2 - s.turnCount), 2, name)
            // true value: atan(10 m/s * 45 deg/s / g) = 38.7 degrees
            XCTAssertEqual(try XCTUnwrap(p.inclination), 38.7, accuracy: 8, name)
            XCTAssertEqual(try XCTUnwrap(p.leftSeconds), 1, accuracy: 0.1, name)
            // the turns are exactly even, the shaking leg costs about 20 points
            XCTAssertGreaterThan(try XCTUnwrap(p.rhythm), 70, name)
            XCTAssertEqual(s.topSpeed, 10, accuracy: 0.1, name)
            XCTAssertGreaterThan(s.descent, 130, name)
            XCTAssertEqual(s.end, 81, accuracy: 3, name)        // not the time when the lift was recognised
            XCTAssertEqual(s.distance, (s.end - s.start) * 8.9, accuracy: 40, name)
            // nothing that needs the boot sensors
            XCTAssertNil(s.msi, name)
            XCTAssertEqual(s.maxEdge, 0, name)
            XCTAssertEqual(s.sub.balance, 0, name)
            XCTAssertTrue(r.track.count > 300 && r.track.allSatisfy { $0.edgeLeft == 0 && $0.edgeRight == 0 }, name)
            print("pocket", name, s.turnCount, "turns, inclination", p.inclination ?? -1, "G", s.gPeak)
        }
    }

    func testDirectionOfTheTurns() {
        // a single long right turn: the rate stays positive for the first half period
        let e = ride([Phase(seconds: 20, speed: 0, climb: 0, turn: 0), Phase(seconds: 4.2, speed: 10, climb: -3, turn: 30, period: 8)], mount: pockets[2].1, finish: true)
        let turns = e.compactMap { e -> TurnMetrics? in if case .turn(let m) = e { return m } else { return nil } }
        XCTAssertEqual(turns.first?.isRight, true)
    }

    func testStraightRunCounts() throws {
        let r = runs(ride([Phase(seconds: 10, speed: 0, climb: 0, turn: 0), Phase(seconds: 60, speed: 12, climb: -2, turn: 0)], mount: pockets[0].1, finish: true))
        XCTAssertEqual(r.count, 1)
        XCTAssertEqual(r[0].summary.turnCount, 0)
        XCTAssertNil(r[0].summary.phone?.rhythm)
        var c = Coach(phone: true)
        XCTAssertEqual(c.runFinished(r[0]), [Cue("phone_glide", [1, 43])])
    }

    func testWalkingAndStandingIsNoRun() {
        let e = ride([Phase(seconds: 30, speed: 0, climb: 0, turn: 0, fidget: 20), Phase(seconds: 90, speed: 1.3, climb: -0.2, turn: 60, period: 1.1)],
                     mount: pockets[1].1, finish: true)
        XCTAssertTrue(runs(e).isEmpty)
        XCTAssertFalse(states(e).contains(.run))
    }

    /// At home: 40 s, the leg turns left and right, no speed.
    func testSessionWithoutDescentCanBeSaved() throws {
        let e = SessionEngine(phone: true)
        XCTAssertNil(e.wholeSession())
        for i in 0..<4000 {
            let t = Double(i) / 100
            let w = 1.5 * sin(Double.pi * t)
            _ = e.phone(PhoneSample(t: t, gravity: Vec3(0, 0, -1), rotation: Vec3(0, 0, w), acceleration: Vec3(0, 0, -1)))
            if i % 100 == 0 { _ = e.location(LocationFix(t: t, lat: 47.5, lon: 12.2, speed: 0, course: -1)) }
        }
        XCTAssertTrue(runs(e.finish()).isEmpty)
        XCTAssertEqual(e.phoneCheck.samples, 4000)
        XCTAssertEqual(e.phoneCheck.seconds, 40, accuracy: 0.1)
        XCTAssertEqual(Double(e.phoneCheck.swings), 39, accuracy: 1)
        let r = try XCTUnwrap(e.wholeSession())
        XCTAssertEqual(r.summary.phone?.manual, true)
        XCTAssertEqual(r.summary.turnCount, 0)
        XCTAssertEqual(r.summary.distance, 0)
        XCTAssertEqual(r.summary.end - r.summary.start, 40, accuracy: 0.1)
        XCTAssertEqual(Double(r.track.count), 400, accuracy: 50)
    }

    func testOldGPSDoesNotMakeTurns() {
        let e = SessionEngine(phone: true)
        _ = e.location(LocationFix(t: 0, lat: 47.5, lon: 12.2, speed: 10, course: 0))
        let s: (Double) -> PhoneSample = { t in PhoneSample(t: t, gravity: Vec3(0, 0, -1), rotation: Vec3(0, 0, -1), acceleration: Vec3(0, 0, -1)) }
        for i in 0..<900 { _ = e.phone(s(Double(i) / 100)) }
        XCTAssertEqual(e.live.roll, 45.5, accuracy: 1)      // turning right
        for i in 1001..<1100 { _ = e.phone(s(Double(i) / 100)) }
        XCTAssertEqual(e.live.roll, 0, accuracy: 0.01)
    }

    /// N48: a speed counts from the time on at which it was measured, not before.
    func testASpeedFromTheFutureIsNotUsed() {
        let e = SessionEngine(phone: true)
        let s: (Double) -> PhoneSample = { t in PhoneSample(t: t, gravity: Vec3(0, 0, -1), rotation: Vec3(0, 0, -1), acceleration: Vec3(0, 0, -1)) }
        _ = e.location(LocationFix(t: 4, lat: 47.5, lon: 12.2, speed: 10, course: 0))
        for i in 0..<390 { _ = e.phone(s(Double(i) / 100)) }
        XCTAssertEqual(e.live.roll, 0, accuracy: 0.01)
        _ = e.location(LocationFix(t: 6, lat: 47.5, lon: 12.2, speed: 0, course: 0))
        for i in 400..<590 { _ = e.phone(s(Double(i) / 100)) }
        XCTAssertEqual(e.live.roll, 45.5, accuracy: 1, "the speed of 4 s, not the later one")
    }

    /// N48: without GPS nobody knows the lean. It is neither 0 nor spoken nor exported as 0.
    func testUnknownLeanStaysUnknown() throws {
        var turns = (0..<10).map { turn(Double($0), 1, right: $0 % 2 == 0) }
        for i in turns.indices { turns[i].inclination = nil }
        var s = RunSummary.phone(turns: turns, config: FusionConfig())
        XCTAssertNil(s.phone?.inclination); XCTAssertNil(s.phone?.maxInclination)
        let o = try JSONDecoder().decode([String: JSONValue].self, from: JSONEncoder().encode(s.known()))
        XCTAssertEqual(o["phone"]?["maxInclination"], .null)
        s.topSpeed = 10
        var c = Coach(phone: true)
        XCTAssertEqual(c.runFinished(FinishedRun(summary: s, turns: turns, jumps: [], track: [])), [])
        XCTAssertFalse(CoachChat.answer("Wie war ich heute?", runs: [s], memory: CoachMemory()).contains("lean"))
        turns[3].inclination = 25
        XCTAssertEqual(RunSummary.phone(turns: turns, config: FusionConfig()).phone?.inclination, 25)
        // saved before the values could be unknown
        let old = try JSONDecoder().decode(PhoneSummary.self, from: Data(#"{"inclination":0,"maxInclination":0,"leftSeconds":1}"#.utf8))
        XCTAssertNil(old.maxInclination); XCTAssertNil(old.inclination); XCTAssertEqual(old.leftSeconds, 1)
        let known = try JSONDecoder().decode(PhoneSummary.self, from: Data(#"{"inclination":20,"maxInclination":31}"#.utf8))
        XCTAssertEqual(known.maxInclination, 31); XCTAssertEqual(known.inclination, 20)
    }

    private func turn(_ t: Double, _ d: Double, right: Bool) -> TurnMetrics {
        var m = TurnMetrics()
        m.start = t; m.duration = d; m.isRight = right; m.inclination = 30; m.speed = 10
        return m
    }

    /// Every sixth turn is missing, because iOS delivered no motion data. Nobody skied 8 turns in a row that Alto has seen.
    func testMissingTurnsEndTheRowOfEvenTurns() {
        var c = Coach(phone: true), said: [Cue] = []
        for i in 0..<60 where i % 6 != 5 {
            if let q = c.turn(turn(Double(i), 1, right: i % 2 == 0), t: Double(i + 1)) { said.append(q) }
        }
        XCTAssertFalse(said.contains { $0.id == "phone_rhythm" }, "\(said)")
    }

    func testCoachWithThePhone() {
        var memory = CoachMemory()
        memory.runsTotal = 7
        var c = Coach(memory: memory, phone: true)
        XCTAssertEqual(c.focus, .rhythm)
        XCTAssertEqual(c.runStarted(t: 0), Cue("focus_rhythm"))
        var t = 0.0, said: [Cue] = []
        for i in 0..<40 { t += 1; if let q = c.turn(turn(t - 1, 1, right: i % 2 == 0), t: t) { said.append(q) } }
        XCTAssertEqual(said.map(\.id), ["phone_rhythm"])
        for i in 0..<30 { let d = i % 3 == 0 ? 3.0 : 0.8; t += d; if let q = c.turn(turn(t - d, d, right: i % 2 == 0), t: t) { said.append(q) } }
        XCTAssertTrue(said.dropFirst().contains(Cue("phone_uneven")))

        var turns: [TurnMetrics] = []
        for i in 0..<20 {
            let right = i % 2 == 0
            let start = Double(i) * 1.5, seconds: Double = right ? 2 : 1
            turns.append(turn(start, seconds, right: right))
        }
        let s = RunSummary.phone(turns: turns, config: FusionConfig())
        let cues = c.runFinished(FinishedRun(summary: s, turns: turns, jumps: [], track: []))
        XCTAssertEqual(cues, [Cue("phone_asym", side: .left)], "the speed is unknown, not 0")
        var timed = s
        timed.topSpeed = 10
        XCTAssertEqual(c.runFinished(FinishedRun(summary: timed, turns: turns, jumps: [], track: [])),
                       [Cue("phone_summary", [2, 20, 36, 30]), Cue("phone_asym", side: .left)])
        // what was learned with the boot sensors stays as it is
        XCTAssertEqual(c.memory, memory)

        XCTAssertTrue(CoachChat.answer("Wie gut sind meine Kanten?", runs: [s], memory: memory).contains("can't measure"))
        XCTAssertTrue(CoachChat.answer("Wie war ich heute?", runs: [s], memory: memory).contains("20 turns"))
    }

    func testRecordedLiftAndLegacyLiftMetadataRoundTrip() throws {
        let old = Data(#"{"liftsBefore":[{"start":10,"end":13,"seconds":3,"distance":12,"fixes":4}]}"#.utf8)
        let legacy = try JSONDecoder().decode(PhoneSummary.self, from: old)
        XCTAssertEqual(legacy.liftsBefore?.first?.seconds, 3)
        XCTAssertNil(legacy.isLift)
        let engine = SessionEngine(phone: true)
        for i in 0..<90 {
            let time = Double(i)
            _ = engine.barometer(altitude: 1000 + time, t: time)
            _ = engine.location(LocationFix(t: time, lat: 47 + time / 37065, lon: 12, speed: 3, course: 0, accuracy: 3))
        }
        _ = engine.finish()
        let lift = try XCTUnwrap(engine.takePhoneLifts().first)
        let copy = try JSONDecoder().decode(FinishedRun.self, from: JSONEncoder().encode(lift))
        XCTAssertEqual(copy.summary.phone?.isLift, true)
        XCTAssertEqual(copy.summary.phone?.liftSeconds, copy.summary.activeSeconds)
        XCTAssertEqual(copy.summary.confirmed, false)
        XCTAssertFalse(copy.summary.countsInTotals)
        XCTAssertEqual(copy.track, lift.track)
    }

    func testOldRunsCanStillBeRead() throws {
        var s = RunSummary()
        s.turnCount = 5; s.msi = 90
        let old = try JSONEncoder().encode(s)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("phone"))
        XCTAssertNil(try JSONDecoder().decode(RunSummary.self, from: old).phone)
        s.phone = PhoneSummary()
        XCTAssertNotNil(try JSONDecoder().decode(RunSummary.self, from: JSONEncoder().encode(s)).phone)
    }
}
