import Foundation
import XCTest
@testable import MosBLE
@testable import MosFusion

/// The 60 modelled turns of R126, sent through the fusion of the firmware and the whole receiving side of the app.
/// Synthetic: this shows how the code reacts to faults, not how exact it is on snow. See Fixtures/sensor/make.py.
final class ReplayTests: XCTestCase {
    private struct Trace: Decodable {
        var run, turn, offset, packets: Int
        var fault: String
        var start, duration, maxEdge, maxMean, clockOffset: Double
        var right: Bool
    }
    private struct Result { var trace: Trace; var found: TurnMetrics? }

    private static let folder = (0..<3).reduce(URL(fileURLWithPath: #filePath)) { u, _ in u.deletingLastPathComponent() }
        .appendingPathComponent("Fixtures/sensor")

    private static let results: [Result] = {
        guard let json = try? Data(contentsOf: folder.appendingPathComponent("replay.json")),
              let traces = try? JSONDecoder().decode([Trace].self, from: json),
              let blob = try? Data(contentsOf: folder.appendingPathComponent("replay.bin")) else { return [] }
        return traces.map { trace in
            var config = FusionConfig()
            config.minTurn = 0.4        // as SkiSession does for the boot sensors
            let engine = SessionEngine(config: config)
            engine.enforceQuality = true
            for side in Side.allCases { engine.restoreCalibration(MountCalibration(rBS: .identity, theta0: 0), side: side, confirmed: true) }
            var clocks = [PacketClock(), PacketClock()], recovery = [PacketRecovery(), PacketRecovery()]
            var turns: [TurnMetrics] = []
            for i in 0..<trace.packets {
                let o = blob.startIndex + trace.offset + i * 97
                let arrival = blob[o..<(o + 8)].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                let now = Double(bitPattern: arrival), b = Int(blob[o + 8]), side: Side = b == 0 ? .left : .right
                guard let p = MosProtocol.decodeImu(Data(blob[(o + 9)..<(o + 97)])) else { continue }
                let samples = recovery[b].accept(clocks[b].align(p, arrival: now))
                engine.health.add(samples, side: side, arrival: now)
                for case .turn(let m) in engine.sensor(samples, side: side) { turns.append(m) }
            }
            // the turn that covers the middle of the modelled one
            let middle = trace.start + trace.duration / 2
            return Result(trace: trace, found: turns.first { $0.start < middle && $0.end > middle })
        }
    }()

    private func group(_ faults: String...) -> [Result] { Self.results.filter { faults.contains($0.trace.fault) } }
    /// R126 only models the roll: its boots never change their direction, which no turn on snow does. With little edge that is what
    /// skating and swinging legs look like, and it is not counted. A wrong clock makes the mean of both boots 3 deg smaller.
    private func couldBeATurn(_ r: Result) -> Bool { r.found != nil || r.trace.maxMean >= FusionConfig().clearEdge + 3 }
    private func error(_ r: Result) -> Double { abs((r.found?.maxEdge ?? .infinity) - r.trace.maxEdge) }

    func testAllTracesAreRead() {
        XCTAssertEqual(Self.results.count, 60)
        let found = Self.results.filter { $0.found != nil }, rated = found.filter { $0.found?.reliable == true }
        print("replay (synthetic): \(found.count) of 60 turns found, \(rated.count) rated")
        for r in found { XCTAssertEqual(r.found?.isRight, r.trace.right, "direction \(r.trace.run)/\(r.trace.turn)") }
    }

    func testCleanTurnsAreFoundAndRated() {
        for r in group("clean") where couldBeATurn(r) {
            XCTAssertEqual(r.found?.reliable, true)
            XCTAssertLessThan(error(r), 3)
            XCTAssertEqual(r.found?.duration ?? 0, r.trace.duration, accuracy: 0.25)
        }
    }

    /// The clocks differ by up to 0.3 s here. The angles are right all the same, but a large offset is not vouched for.
    func testWrongClocks() {
        for r in group("clock") where couldBeATurn(r) {
            XCTAssertLessThan(error(r), 4)
            if abs(r.trace.clockOffset) > 0.06 { XCTAssertNotEqual(r.found?.reliable, true) }
        }
    }

    func testLossAndVibrationGiveNoWrongRating() {
        for r in group("loss", "vibration") where r.found?.reliable == true { XCTAssertLessThan(error(r), 6) }
        XCTAssertLessThan(group("loss").filter { $0.found?.reliable == true }.count, 3)
    }

    /// Known limit: a single turn does not show that a sensor sits crooked. SessionEngine.checkMounting needs three turns to each side.
    func testCrookedMountingIsNotVisibleInOneTurn() {
        XCTAssertGreaterThan(group("mount").filter { $0.found?.reliable == true }.map(error).max() ?? 0, 10)
    }
}
