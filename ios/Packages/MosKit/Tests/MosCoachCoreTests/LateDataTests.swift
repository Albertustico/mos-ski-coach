import XCTest
@testable import MosFusion
@testable import MosCoachCore

/// Motion data that arrive late belong into the record and never into live coaching. Calculated data.
final class LateDataTests: XCTestCase {
    private struct Heard { var arrival, delay: Double; var id: String }
    private struct Ride { var turns: [TurnMetrics] = [], run: FinishedRun?, cues: [Heard] = [], apex: [Heard] = [], shownAsLive = 0, stale = 0 }

    /// 3 s of standing, then turns of 1 s until 90 s. What the boots measured in `held` arrives together at its end, in order and complete.
    /// Position and height stay on time. The calls are those of `SkiSession`.
    /// `right`: the right boot is late by that much from 20 s on. `block`: what was held comes as one single packet of each boot.
    private func ride(held: Range<Double>, right: Double = 0, block: Bool = false) -> Ride {
        var out = Ride(), coach = Coach()
        coach.selection = .angle                      // says something about every turn it may speak about
        let e = SessionEngine()
        e.enforceQuality = true
        for s in Side.allCases { e.restoreCalibration(MountCalibration(rBS: .identity, theta0: 0), side: s, confirmed: true) }
        var inputs: [(arrival: Double, order: Int, call: () -> [SessionEngine.Event], samples: [SensorSample])] = []
        var blocks: [Side: [SensorSample]] = [:]
        for k in 0..<2340 {
            let start = Double(k * 4) / 104
            for side in Side.allCases {
                let packet = (0..<4).map { i -> SensorSample in
                    let t = start + Double(i) / 104, moving = t >= 3, phase = Double.pi * (t - 3)
                    let phi = moving ? 40 * sin(phase) * rad : 0, rate = moving ? 40 * Double.pi * cos(phase) * rad : 0
                    let q = Quat(cos(phi / 2), sin(phi / 2), 0, 0), wobble = 0.02 * sin(977 * t)
                    return SensorSample(t: t, q: q, acc: q.matrix.transposed * Vec3(wobble, 0, 9.81 * (1 + (moving ? 0.5 * abs(sin(phase)) : 0))), gyro: Vec3(rate + wobble, 0, 0))
                }
                let normal = packet[3].t + 0.02 + (side == .right && start > 20 ? right : 0)
                if block, held.contains(normal) { blocks[side, default: []] += packet; continue }
                let arrival = held.contains(normal) ? held.upperBound : normal
                inputs.append((arrival, inputs.count, {
                    e.health.add(packet, side: side, arrival: arrival)
                    return e.sensor(packet, side: side, arrival: arrival)
                }, packet))
            }
            if k % 26 == 0 {
                inputs.append((start, inputs.count, {
                    e.barometer(altitude: 2000 - 3 * max(0, start - 3), t: start)
                        + e.location(LocationFix(t: start, lat: 47 - max(0, start - 3) * 1e-4, lon: 12, speed: start < 3 ? 0 : 11, course: 180, accuracy: 4))
                }, []))
            }
        }
        for (n, side) in Side.allCases.enumerated() where blocks[side] != nil {
            let all = blocks[side]!
            inputs.append((held.upperBound, -2 + n, {
                e.health.add(all, side: side, arrival: held.upperBound)
                return e.sensor(all, side: side, arrival: held.upperBound)
            }, all))
        }
        func take(_ events: [SessionEngine.Event], _ now: Double) {
            for event in events {
                switch event {
                case .turn(let m):
                    out.turns.append(m)
                    if e.live.state == .run, let cue = coach.turn(m, t: e.live.t, now: now, motion: e.live.motion) { out.cues.append(.init(arrival: now, delay: now - m.end, id: cue.id)) }
                case .apex(_, let time): out.apex.append(.init(arrival: now, delay: now - time, id: "apex"))
                case .runFinished(let r): out.run = r
                default: break
                }
            }
        }
        for input in inputs.sorted(by: { ($0.arrival, $0.order) < ($1.arrival, $1.order) }) {
            take(input.call(), input.arrival)
            guard let last = input.samples.last, e.live.t > 0 else { continue }
            if input.arrival - last.t > 1, !e.live.stale { out.shownAsLive += 1 }
            if input.arrival - last.t < 0.1, input.arrival > 5, e.live.stale { out.stale += 1 }
        }
        take(e.finish(), 90)
        return out
    }

    func testLateTurnsAreRecordedButNotCoached() throws {
        let live = ride(held: 0..<0)
        XCTAssertGreaterThan(live.cues.count, 4)
        XCTAssertGreaterThan(live.apex.count, 40)
        XCTAssertEqual(live.stale, 0)
        for held in [40.0..<43, 40..<48, 30..<60] {
            let r = ride(held: held), name = "\(held)"
            XCTAssertEqual(r.cues.filter { $0.delay >= 1 }.map(\.id), [], name)
            XCTAssertEqual(r.apex.filter { $0.delay > 0.3 }.count, 0, "tones, " + name)
            XCTAssertEqual(r.shownAsLive, 0, "display, " + name)
            XCTAssertEqual(r.stale, 0, "current again at once, " + name)
            XCTAssertTrue(r.cues.contains { $0.arrival > held.upperBound }, "speaks again, " + name)
            // the record is as complete as without the delay
            XCTAssertEqual(r.turns.map(\.start), live.turns.map(\.start), name)
            XCTAssertEqual(r.turns.map(\.reliable), live.turns.map(\.reliable), name)
            let track = try XCTUnwrap(r.run).track.map(\.t)
            XCTAssertEqual(zip(track, track.dropFirst()).filter { $0 >= $1 }.count, 0, "order of the track, " + name)
        }
    }

    /// The age counts for each pair: one boot later than the other, or a packet that holds seconds (ASTRA 7d6f28b, late).
    func testTonesKeepTheirLimitForEveryPair() {
        for right in [0.2, 0.27, 0.285, 0.31, 0.5] {
            XCTAssertEqual(ride(held: 0..<0, right: right).apex.filter { $0.delay > 0.3 }.map(\.delay), [], "right \(right)")
        }
        XCTAssertGreaterThan(ride(held: 0..<0, right: 0.2).apex.filter { $0.arrival > 21 }.count, 10)
        let r = ride(held: 40..<43, block: true)
        XCTAssertEqual(r.apex.filter { $0.delay > 0.3 }.map(\.delay), [])
        XCTAssertEqual(r.cues.filter { $0.delay >= 1 }.map(\.id), [])
    }

    func testALiveMomentEnds() {
        var m = TurnMetrics(); m.start = 99; m.duration = 1
        let turn = LiveMoment.turn(m), tone = LiveMoment.tone(at: 100)
        XCTAssertEqual(turn.remaining(100.25), 0.75, accuracy: 1e-9)
        for now in [99.95, 100, 100.999] { XCTAssertTrue(turn.isCurrent(now)); XCTAssertEqual(turn.isCurrent(now), m.justEnded(at: now)) }
        for now in [101, 99.8, .nan, .infinity, -.infinity] { XCTAssertFalse(turn.isCurrent(now), "\(now)") }
        XCTAssertTrue(tone.isCurrent(100.29)); XCTAssertFalse(tone.isCurrent(100.301))
        XCTAssertFalse(LiveMoment.tone(at: .nan).isCurrent(100))
    }

    /// The hint waits behind a sentence, an unfinished call or the session of iOS, and its time runs on (ASTRA 7d6f28b, voicequeue).
    func testAWaitingLiveHintIsNotSaidLate() throws {
        func gate(_ left: Double, live: Bool = true) -> SpeechGate {
            var g = SpeechGate()
            _ = g.enter(.ride, now: 10)
            _ = g.submit([Cue("long")], priority: .system, phases: [.ride], patience: 4, now: 10)
            _ = g.submit([Cue("hint")], priority: .correction, phases: [.ride], patience: left, live: live, now: 10)
            return g
        }
        for (end, heard) in [(10.5, true), (10.949, true), (10.95, false), (11.25, false), (12.95, false)] {
            var g = gate(0.95)
            let running = try XCTUnwrap(g.active)
            XCTAssertEqual(g.finished(running.ticket, now: end).start?.cues.first?.id, heard ? "hint" : nil, "\(end)")
        }
        // next in time, but then iOS needs a while for the audio
        var g = gate(0.95)
        _ = g.finished(try XCTUnwrap(g.active).ticket, now: 10.5)
        XCTAssertTrue(g.mayStart(10.9)); XCTAssertFalse(g.mayStart(10.95)); XCTAssertFalse(g.stillFresh(10.95))
        // what is not live keeps its patience, and nothing starts without any time left
        var other = gate(3, live: false)
        _ = other.finished(try XCTUnwrap(other.active).ticket, now: 12.9)
        XCTAssertTrue(other.mayStart(20))
        var empty = SpeechGate()
        _ = empty.enter(.ride, now: 10)
        XCTAssertEqual(empty.submit([Cue("hint")], priority: .correction, patience: 0, live: true, now: 10), .nothing)
        XCTAssertNil(empty.active)
        // a call: nothing is said afterwards
        var call = gate(0.95)
        _ = call.hold(.interruption, now: 10.1); call.release(.interruption)
        XCTAssertNil(call.active); XCTAssertTrue(call.waiting.isEmpty)
    }

    /// iOS hands over the motion of the phone late as well, after the queue was busy.
    func testLatePhoneMotionIsNotLive() {
        let e = SessionEngine(phone: true)
        func push(_ t: Double, _ arrival: Double) { _ = e.phone(PhoneSample(t: t, gravity: Vec3(0, -1, 0), rotation: Vec3(), acceleration: Vec3(0, -1, 0)), arrival: arrival) }
        push(10, 10.01); XCTAssertFalse(e.live.stale)
        push(10.01, 11.5); XCTAssertTrue(e.live.stale)
        push(11.5, 11.52); XCTAssertFalse(e.live.stale)
    }
}
