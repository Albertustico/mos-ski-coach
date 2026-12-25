import XCTest
@testable import MosFusion

/// What was counted from the `.turn` events has to match the finished run. All data is made up.
final class WithdrawnTurnTests: XCTestCase {
    private struct Heard {
        var kept = [TurnMetrics](), told = 0, withdrawals = [Double](), run: FinishedRun?
        /// A turn that was told and taken back in the same call.
        var contradiction = false
        /// `SkiSession` counts only turns of a run.
        mutating func take(_ events: [SessionEngine.Event], _ e: SessionEngine) {
            let turns = events.compactMap { e -> TurnMetrics? in if case .turn(let m) = e { return m }; return nil }
            for x in events {
                switch x {
                case .turn(let m): if e.live.state == .run { kept.append(m); told += 1 }
                case .withdrawn(let from):
                    XCTAssertNil(run, "a finished run is final")
                    XCTAssertTrue(kept.contains { $0.end >= from }, "sent without need")
                    if turns.contains(where: { $0.end >= from }) { contradiction = true }
                    kept.removeAll { $0.end >= from }
                    withdrawals.append(from)
                case .runFinished(let r): run = r
                default: break
                }
            }
        }
    }

    /// Turns of 0.8 s. At `stop` the rider stands, with or without a hard knock. The boots go on moving, as in a fall.
    private func ride(stop: Double?, knock: Bool = false, phone: Bool = false, lift: Double? = nil, end: Double = 40) -> (heard: Heard, engine: SessionEngine) {
        var config = FusionConfig()
        config.minTurn = 0.4
        let e = SessionEngine(config: config, phone: phone)
        e.enforceQuality = false
        var heard = Heard()
        for i in 0..<Int(end * 104) {
            let t = Double(i) / 104, standing = stop.map { t >= $0 } ?? false, up = lift.map { max(0, t - $0) } ?? 0
            var l = BodySample(roll: 34 * sin(.pi * t / 0.8))
            if knock, let stop, abs(t - stop) < 0.03 { l.g = 5 }
            heard.take(e.process(t: t, l, l), e)
            if i % 26 == 0 {
                heard.take(e.barometer(altitude: 2000 - 3 * min(t, stop ?? t, lift ?? t) + 3 * up, t: t), e)
                heard.take(e.location(LocationFix(t: t, lat: 47 - min(t, stop ?? t) * 6 * 9e-6, lon: 12, speed: standing ? 0 : 6, course: 180, accuracy: 4)), e)
            }
        }
        heard.take(e.finish(), e)
        return (heard, e)
    }
    private func agrees(_ r: (heard: Heard, engine: SessionEngine), _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNotNil(r.heard.run, name, file: file, line: line)
        XCTAssertGreaterThan(r.heard.kept.count, 5, name, file: file, line: line)
        XCTAssertEqual(r.heard.kept.map(\.end), r.heard.run?.turns.map(\.end), name, file: file, line: line)
        XCTAssertEqual(r.engine.live.turnsTotal, r.heard.kept.count, name, file: file, line: line)
        XCTAssertFalse(r.heard.contradiction, name, file: file, line: line)
    }

    func testTurnsOfAFallAndOfAStopAreTakenBack() {
        var withdrawn = 0
        for knock in [true, false] {
            // every phase of a turn, also that the gate closes in the very sample in which a turn ends
            for step in 0..<16 {
                let r = ride(stop: 25 + Double(step) * 0.05, knock: knock)
                agrees(r, "knock \(knock) \(step)")
                withdrawn += r.heard.withdrawals.count
            }
        }
        XCTAssertGreaterThan(withdrawn, 0, "the case has to occur")
    }

    func testAnOrdinaryRunTakesNothingBack() {
        let r = ride(stop: nil)
        agrees(r, "ride")
        XCTAssertEqual(r.heard.withdrawals, [])
        XCTAssertEqual(r.heard.told, r.heard.kept.count)
    }

    func testTurnsOnTheLiftAreTakenBackBeforeTheRunIsFinished() {
        for phone in [false, true] { agrees(ride(stop: nil, phone: phone, lift: 45, end: 120), "phone \(phone)") }
    }
}
