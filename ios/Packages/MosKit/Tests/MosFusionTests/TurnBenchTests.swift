import Foundation
import XCTest
@testable import MosBLE
@testable import MosFusion

/// Plays the rides of tools/bench/turns through the whole receiving side of the app, from the packet to the finished run, and
/// writes down what came out and when. Judging it against the known turns is the job of tools/bench/turns/score.py.
/// Skipped unless ALTO_BENCH points to a folder with rides, because real recordings may not be part of this repository.
final class TurnBenchTests: XCTestCase {
    private struct Label: Decodable { var up: [[[Double]]] }
    private struct Turn: Encodable {
        var start, end, seen: Double
        var right, reliable, inRun, rating: Bool
        var edge, inside: Double
        var style: String?
        var state: String
        var values: [String: Double]
    }
    private static func values(_ m: TurnMetrics) -> [String: Double] {
        var v = ["parallel": m.parallelism, "similar": m.edgeSimilarity, "jerk": m.lateralJerk ?? -1, "lean": m.lean, "g": m.gPeak,
                 "rotation": m.rotationDPS ?? -1, "wedge": m.wedge == true ? 1 : 0, "drift": m.drift == true ? 1 : 0, "aFrame": m.aFrame ? 1 : 0]
        if let b = m.bootTurn { v["bootTurn"] = b }
        if let h = m.heldEdge { v["heldEdge"] = h }
        if let p = m.prediction {
            v["band"] = p.highBand
            v["snow"] = p.surface.flatMap { Surface.allCases.firstIndex(of: $0) }.map(Double.init) ?? -1
            v["chopped"] = p.chopped.map { $0 ? 1 : 0 } ?? -1
        }
        if let x = m.syncMS { v["sync"] = Double(x) }
        if let x = m.transitionMS { v["transition"] = Double(x) }
        if let x = m.engagementMS { v["engagement"] = Double(x) }
        if let q = m.quality { v["balance"] = q.balance; v["edging"] = q.edging; v["rotary"] = q.rotary; v["rhythm"] = q.rhythm; v["iq"] = Double(q.iq) }
        return v
    }
    private struct Result: Encodable {
        var turns: [Turn] = []
        var changes: [[Double]] = []        // time of the edge change, time at which the app knew
        var calibrated: [String: [Double]] = [:]
        var axis: [String: [[Double]]] = [:]
        var waiting: [String] = []          // what the app still asks for at the end
        var slips = 0
        var peaks = 0                       // "clean" signals during a turn
        var doubt = 0.0                     // s with "one sensor sits crooked"
        var kept: [Double] = []             // starts of the turns that ended up in a run
        var runs: [[String: Double]] = []
        var jumps: [[Double]] = []          // take-off, time in the air
        var roll: [[Double]] = []           // 10 Hz: time, left, right
    }

    func testBench() throws {
        let env = ProcessInfo.processInfo.environment
        guard let folder = env["ALTO_BENCH"] else { throw XCTSkip("no rides given") }
        let out = URL(fileURLWithPath: env["ALTO_BENCH_OUT"] ?? folder)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "bench" }.sorted { $0.path < $1.path }
        let lock = NSLock()
        var failed: [String] = []
        DispatchQueue.concurrentPerform(iterations: files.count) { i in
            let name = files[i].deletingPathExtension().lastPathComponent
            do {
                // with ALTO_BENCH_MOUNT the mounting is given: the search for turns, judged apart from the calibration
                let label = try JSONDecoder().decode(Label.self, from: Data(contentsOf: files[i].deletingPathExtension().appendingPathExtension("json")))
                let result = Self.play(try Data(contentsOf: files[i]), mounts: env["ALTO_BENCH_MOUNT"] == nil ? [] : label.up)
                try JSONEncoder().encode(result).write(to: out.appendingPathComponent(name + ".out.json"))
            } catch { lock.lock(); failed.append(name); lock.unlock() }
        }
        XCTAssertEqual(failed, [])
        XCTAssertFalse(files.isEmpty)
    }

    private static func play(_ data: Data, mounts: [[[Double]]]) -> Result {
        let b = [UInt8](data)
        func number(_ o: Int) -> Double { Double(bitPattern: (0..<8).reduce(UInt64(0)) { $0 | UInt64(b[o + $1]) << (8 * UInt64($1)) }) }
        var config = FusionConfig()         // as SkiSession sets it for the boot sensors
        config.minTurn = 0.4
        config.stillSeconds = 5
        // The piste of the simulated rides, 14 deg straight down the fall line: the best case for the cross slope from a map.
        let piste = ProcessInfo.processInfo.environment["ALTO_BENCH_PISTE"] == nil ? nil
            : try? PisteIndex(json: Data(#"{"runs":[[12,47.03,1167.3,12,46.999,2027.8]],"lifts":[]}"#.utf8))
        let engine = SessionEngine(index: piste, config: config)
        engine.enforceQuality = true
        var clocks = [PacketClock(), PacketClock()], recovery = [PacketRecovery(), PacketRecovery()]
        var r = Result(), o = 0, now = 0.0, lastRoll = 0.0, lastDoubt: Double?
        for (side, m) in zip(Side.allCases, mounts) {
            engine.restoreCalibration(MountCalibration(rBS: Mat3(array: m.flatMap { $0 })!, theta0: 0), side: side, confirmed: true)
            r.calibrated[side.rawValue] = [0]
        }
        func take(_ events: [SessionEngine.Event]) {
            for e in events {
                switch e {
                case .turn(let m):
                    r.turns.append(Turn(start: m.start, end: m.end, seen: now, right: m.isRight, reliable: m.reliable == true,
                                        inRun: engine.live.state == .run, rating: m.quality != nil, edge: m.maxEdge, inside: m.maxEdgeInside,
                                        style: m.prediction?.style?.rawValue, state: engine.live.state.rawValue,
                                        values: values(m)))
                case .edgeChange(let t): r.changes.append([t, now])
                case .calibrated(let s, let m):
                    r.calibrated[s.rawValue, default: []].append(now)
                    r.axis[s.rawValue, default: []].append(m.rBS.array)
                case .slipped: r.slips += 1
                case .apex: r.peaks += 1
                case .jump(let j): r.jumps.append([j.t, j.airTime])
                case .runFinished(let run):
                    r.kept += run.turns.map(\.start)
                    // what the run says in the end counts: a rating may have been taken back
                    for m in run.turns { if let i = r.turns.lastIndex(where: { $0.start == m.start }) { r.turns[i].reliable = m.reliable == true } }
                    r.runs.append(["start": run.summary.start, "end": run.summary.end, "turns": Double(run.turns.count),
                                   "rated": Double(run.turns.filter { $0.reliable == true }.count),
                                   "score": run.summary.score.map { Double($0.value) } ?? -1, "gap": run.summary.hasGap == true ? 1 : 0])
                default: break
                }
            }
        }
        // The sensors did what the app told them, so there may be two recordings of one ride: see `boot` in common.py.
        let asked = ProcessInfo.processInfo.environment["ALTO_BENCH_GENEROUS"] != nil
        var both = false
        while o + 9 <= b.count, !both { both = b[o + 8] == 4; o += 9 + (b[o + 8] == 2 ? 48 : b[o + 8] == 3 ? 16 : 88) }
        o = 0
        while o + 9 <= b.count {
            now = number(o)
            var kind = Int(b[o + 8])
            o += 9
            if both, kind < 2 || kind == 4 || kind == 5 {
                guard (kind >= 4) == asked else { o += 88; continue }
                kind %= 4
            }
            switch kind {
            case 0, 1:
                if let p = MosProtocol.decodeImu(Data(b[o..<(o + 88)])) {
                    let side: Side = kind == 0 ? .left : .right
                    let samples = recovery[kind].accept(clocks[kind].align(p, arrival: now))
                    engine.health.add(samples, side: side, arrival: now)
                    take(engine.sensor(samples, side: side))
                }
                o += 88
            case 6, 7:
                // An adapter that hands on every value with its own time (wit.py --loss), so without clock and recovery. Byte 7 tells which there are.
                var body = Array(b[o..<(o + 88)])
                let mask = body[7], side: Side = kind == 6 ? .left : .right
                body[7] = 4
                if let p = MosProtocol.decodeImu(Data(body)) {
                    var samples = p.samples.indices.filter { mask & (1 << $0) != 0 }.map { p.samples[$0] }
                    if mask & 16 != 0 { for i in samples.indices { samples[i].vibration = nil } }
                    engine.health.add(samples, side: side, arrival: now)
                    take(engine.sensor(samples, side: side))
                }
                o += 88
            case 2:
                take(engine.location(LocationFix(t: number(o), lat: number(o + 8), lon: number(o + 16), speed: number(o + 24),
                                                 course: number(o + 32), accuracy: number(o + 40))))
                o += 48
            default:
                take(engine.barometer(altitude: number(o + 8), t: number(o)))
                o += 16
            }
            if engine.live.mountDoubt { r.doubt += now - (lastDoubt ?? now); lastDoubt = now } else { lastDoubt = nil }
            if now - lastRoll >= 0.1, let p = engine.live.boots, let a = p.left, let b = p.right {
                lastRoll = now
                r.roll.append([engine.live.bootsTime, a.roll, b.roll])
            }
        }
        take(engine.finish())
        r.waiting = Side.allCases.map { engine.live.calibration[$0]?.text ?? "" }
        return r
    }
}
