import XCTest
@testable import MosBLE
@testable import MosFusion

/// Independent check (P60) of alto/integration b96277b. Every test states the behaviour the app promises.
/// The ones named in QA_REPORT.md fail until the package named there has fixed the cause. All signals are synthetic.
final class QASessionTests: XCTestCase {
    /// The engine as the app sets it up for the boots, see SkiSession.start.
    private func engine() -> SessionEngine {
        var config = FusionConfig()
        config.stillSeconds = 5
        config.minTurn = 0.4
        let e = SessionEngine(config: config)
        e.enforceQuality = true
        return e
    }
    /// A descent with 1 s turns at 3 m/s sink rate. The boots, the GPS and the barometer can be silent in parts of it.
    private func ride(_ e: SessionEngine, _ time: Range<Double>, boots: Bool = true, gps: Double? = 11) -> [SessionEngine.Event] {
        var events: [SessionEngine.Event] = []
        for i in Int((time.lowerBound * 100).rounded())..<Int((time.upperBound * 100).rounded()) {
            let t = Double(i) / 100
            if boots {
                let b = BodySample(roll: 40 * sin(.pi * t))
                for side in Side.allCases {
                    e.health.add([SensorSample(t: t, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3())], side: side, arrival: t + 0.02)
                }
                events += e.process(t: t, b, b)
            }
            guard i % 100 == 0 else { continue }
            events += e.barometer(altitude: 2000 - 3 * t, t: t)
            if let gps {
                events += e.location(LocationFix(t: t, lat: 47 - t * gps * 9e-6, lon: 12, speed: gps, course: 180, accuracy: 4))
            }
        }
        return events
    }
    private func runs(_ events: [SessionEngine.Event]) -> [FinishedRun] {
        events.compactMap { if case .runFinished(let r) = $0 { return r }; return nil }
    }

    func testHelperGivesARatedRun() throws {
        let e = engine()
        let run = try XCTUnwrap(runs(ride(e, 0..<60) + e.finish()).first)
        XCTAssertGreaterThan(run.summary.turnCount, 30)
        XCTAssertNotNil(run.summary.quality)
        XCTAssertNotEqual(run.summary.hasGap, true)
    }

    // MARK: speed

    /// QA-01. The app calls a pause below 1 m/s "stopped" and then allows long debriefs, the microphone and questions.
    /// Without any position the speed is not known, so it must not be reported as 0 while the skier links turns downhill.
    func testMovingWithoutGPSIsNotStandingStill() {
        let e = engine()
        _ = ride(e, 0..<60, gps: nil)
        let countsAsStopped = e.live.state == .pause && e.live.speed < 1        // AppModel.voicePhase
        XCTAssertFalse(countsAsStopped, "60 s of turns and 180 m of descent count as standing still")
    }

    /// QA-01. The same after the position is lost while waiting at the top.
    func testGPSLostWhileWaitingIsNotStandingStill() {
        let e = engine()
        for t in 0..<10 { _ = e.location(LocationFix(t: Double(t), lat: 47, lon: 12, speed: 0, course: -1, accuracy: 4)) }
        _ = ride(e, 10..<70, gps: nil)
        XCTAssertFalse(e.live.state == .pause && e.live.speed < 1, "the speed is 60 s old")
    }

    /// QA-02. A position that is a minute old must not go on giving a speed to the track, the replay and the CSV.
    func testOldSpeedDoesNotEnterTheTrack() throws {
        let e = engine()
        var events = ride(e, 0..<30, gps: 12)
        events += ride(e, 30..<90, gps: nil)
        events += e.finish()
        let run = try XCTUnwrap(runs(events).first)
        let old = run.track.filter { p in p.fixTime.map { p.t - $0 > 10 } ?? false }
        XCTAssertFalse(old.isEmpty)
        XCTAssertEqual(old.filter { $0.speed > 0 }.count, 0, "points with a speed that was measured more than 10 s earlier")
    }

    /// QA-02. Turns without a current position have no speed either. RideCoach compares it with its limit of 17 m/s.
    func testTurnDoesNotCarryAnOldSpeed() {
        let e = engine()
        _ = ride(e, 0..<30, gps: 12)
        let late = ride(e, 45..<60, gps: nil).compactMap { e -> TurnMetrics? in if case .turn(let m) = e { return m }; return nil }
        XCTAssertFalse(late.isEmpty)
        XCTAssertEqual(late.filter { $0.speed == 12 }.count, 0, "turns 15 s and more after the last position")
    }

    // MARK: missing boot data

    /// Boots silent from `from` to `to`, then `after` seconds of normal skiing.
    private func gap(_ from: Double, _ to: Double, until end: Double) throws -> RunSummary {
        let e = engine()
        let events = ride(e, 0..<from) + ride(e, from..<to, boots: false) + ride(e, to..<end) + e.finish()
        return try XCTUnwrap(runs(events).first).summary
    }

    /// Short dropouts are recognised, in the middle of a turn and between two turns.
    func testShortDropoutIsAGap() throws {
        for from in [30.0, 30.3, 30.5, 30.8] {
            XCTAssertEqual(try gap(from, from + 2, until: 60).hasGap, true, "2 s from \(from)")
        }
    }

    /// QA-03. Half a minute without boots is a larger gap than 2 s, not a smaller one.
    func testLongDropoutIsAGap() throws {
        for from in [30.0, 30.3, 30.5, 30.8] {
            let s = try gap(from, from + 30, until: 90)
            XCTAssertEqual(s.hasGap, true, "30 s from \(from)")
            XCTAssertNil(s.quality, "score of a run with 30 s of missing data")
        }
    }

    /// QA-03. The boots fail and never come back.
    func testBootsLostUntilTheEndIsAGap() throws {
        let s = try gap(30.5, 120, until: 120)
        XCTAssertEqual(s.hasGap, true)
        XCTAssertNil(s.quality, "\(s.turnCount) rated turns speak for a run of \(Int(s.end - s.start)) s")
    }

    /// QA-04. The way down is measured by GPS and barometer. It must not vanish because no turn was recognised.
    func testDescentWithSilentBootsIsKept() {
        let e = engine()
        let events = ride(e, 0..<120, boots: false) + e.finish()
        XCTAssertEqual(runs(events).count, 1, "360 m of descent with GPS are lost")
    }

    // MARK: R126 replay, judged as R60 asks for: coverage, bias and error, never as a field result

    func testReplayAgreementIsReportedPerFault() throws {
        struct Trace: Decodable { var offset, packets: Int; var fault: String; var start, duration, maxEdge: Double }
        let folder = (0..<3).reduce(URL(fileURLWithPath: #filePath)) { u, _ in u.deletingLastPathComponent() }.appendingPathComponent("Fixtures/sensor")
        let traces = try JSONDecoder().decode([Trace].self, from: Data(contentsOf: folder.appendingPathComponent("replay.json")))
        let blob = try Data(contentsOf: folder.appendingPathComponent("replay.bin"))
        var errors: [String: [Double]] = [:], count: [String: Int] = [:]
        for trace in traces {
            count[trace.fault, default: 0] += 1
            var config = FusionConfig()
            config.minTurn = 0.4
            let engine = SessionEngine(config: config)
            engine.enforceQuality = true
            for side in Side.allCases { engine.restoreCalibration(MountCalibration(rBS: .identity, theta0: 0), side: side, confirmed: true) }
            var clocks = [PacketClock(), PacketClock()], recovery = [PacketRecovery(), PacketRecovery()]
            let middle = trace.start + trace.duration / 2
            for i in 0..<trace.packets {
                let o = blob.startIndex + trace.offset + i * 97
                let now = Double(bitPattern: blob[o..<(o + 8)].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
                let b = Int(blob[o + 8]), side: Side = b == 0 ? .left : .right
                guard let p = MosProtocol.decodeImu(Data(blob[(o + 9)..<(o + 97)])) else { continue }
                let samples = recovery[b].accept(clocks[b].align(p, arrival: now))
                engine.health.add(samples, side: side, arrival: now)
                for case .turn(let m) in engine.sensor(samples, side: side) where m.start < middle && m.end > middle && m.reliable == true {
                    errors[trace.fault, default: []].append(m.maxEdge - trace.maxEdge)
                }
            }
        }
        for (fault, n) in count.sorted(by: { $0.key < $1.key }) {
            let e = errors[fault] ?? []
            let bias = e.isEmpty ? 0 : mean(e), mae = e.isEmpty ? 0 : mean(e.map(abs))
            print("SYNTHETIC R126 \(fault):", String(format: "rated %d of %d, bias %.1f, mean error %.1f, largest %.1f degrees",
                         e.count, n, bias, mae, e.map(abs).max() ?? 0))
        }
        XCTAssertEqual(traces.count, 60)
        XCTAssertLessThan(mean((errors["clean"] ?? [99]).map(abs)), 3)
    }
}
