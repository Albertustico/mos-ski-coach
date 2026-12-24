import Foundation
import XCTest
@testable import MosFusion

/// Same numbers as tools/ref/test_fusion_ref.py (docs/SPEC.md 6.7).
final class FusionTests: XCTestCase {
    private let times = (0...1040).map { Double($0) / 104 }
    private func wave(_ a: Double, _ t: Double) -> Double { a * sin(2 * .pi * t / 2) }

    private func turns(_ roll: (Double) -> (Double, Double)) -> [TurnMetrics] {
        var seg = TurnSegmenter()
        var samples: [PairedSample] = [], spans: [TurnSpan] = []
        for t in times {
            let (l, r) = roll(t)
            let s = PairedSample(t: t, left: BodySample(roll: l), right: BodySample(roll: r))
            samples.append(s)
            if let x = seg.push(t: t, phi: s.meanRoll) { spans.append(x) }
        }
        if let x = seg.finish() { spans.append(x) }
        return spans.compactMap { TurnAnalyzer.analyze(samples, span: $0) }
    }

    func testIdealTurns() {
        let m = turns { (self.wave(40, $0), self.wave(40, $0)) }
        XCTAssertEqual(m.count, 10)
        XCTAssertEqual(median(m.map(\.maxEdge)), 40, accuracy: 1)
        XCTAssertEqual(median(m.map(\.timeTo80)), 0.295, accuracy: 0.011)
        XCTAssertEqual(median(m.map(\.earlyEdging)), 71, accuracy: 1)
        XCTAssertEqual(median(m.map(\.edgeSimilarity)), 100, accuracy: 1e-6)
        XCTAssertEqual(median(m.map(\.parallelism)), 100, accuracy: 1e-6)
        XCTAssertEqual(median(m.map(\.rollRate)), 125.7, accuracy: 2)
        XCTAssertFalse(m.contains { $0.aFrame })
        XCTAssertTrue(m[0].isRight)
        XCTAssertFalse(m[1].isRight)
    }

    func testAFrame() {
        let m = turns { t in
            let right = self.wave(1, t) > 0
            return (self.wave(right ? 40 : 25, t), self.wave(right ? 25 : 40, t))
        }
        XCTAssertEqual(m.count, 10)
        XCTAssertTrue(m.allSatisfy { $0.aFrame })
        XCTAssertEqual(m[0].edgeDifference, 15, accuracy: 0.5)
    }

    func testStaticG() {
        var c = Calibrator()
        c.restore(MountCalibration(rBS: .identity, theta0: 0))
        let b = c.body(SensorSample(t: 0, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3()))
        XCTAssertEqual(b?.g ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(b?.linX ?? 1, 0, accuracy: 1e-9)
    }

    func testJump() {
        XCTAssertEqual(Jump(t: 0, airTime: 0.4).height, 0.196, accuracy: 0.005)
        var d = JumpDetector(), one = JumpDetector()
        var found: [Jump] = []
        for i in 0..<208 {
            let t = Double(i) / 104
            let g = t >= 1 && t < 1.4 ? 0.05 : (t >= 1.4 && t < 1.5 ? 3 : 1)
            if let j = d.push(t: t, gLeft: g, gRight: g) { found.append(j) }
            XCTAssertNil(one.push(t: t, gLeft: g, gRight: 1))
        }
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.airTime ?? 0, 0.4, accuracy: 0.02)
    }

    func testIndex() {
        for (s, msi) in [(60.0, 100), (80, 130), (95, 153), (100, 160), (0, 0)] {
            XCTAssertEqual(SkiIndex.index(score: s), msi)
        }
        let full = SkiIndex.SubScores(edge: 100, early: 100, similarity: 100, parallel: 100, balance: 100, dynamics: 100, rhythm: 100)
        XCTAssertEqual(SkiIndex.score(full), 100, accuracy: 1e-9)
        var noEdge = full
        noEdge.edge = 0; noEdge.early = 0
        XCTAssertEqual(SkiIndex.score(noEdge), 73, accuracy: 1e-9)
        XCTAssertEqual(SkiIndex.score(noEdge, rough: true), 100, accuracy: 1e-9)
    }

    func testIndexNeedsEightConsecutiveTurns() {
        let m = turns { (self.wave(40, $0), self.wave(40, $0)) }
        XCTAssertNotNil(RunSummary(turns: m).msi)
        XCTAssertNil(RunSummary(turns: Array(m.prefix(7))).msi)
        var gap = m
        for i in 5..<10 { gap[i].start += 20 }
        XCTAssertNil(RunSummary(turns: gap).msi)
    }

    func testLift() {
        var d = LiftDetector()
        for i in 0..<21 { _ = d.step(altitude: 1000 + Double(i)) }
        XCTAssertNotEqual(d.state, .lift)
        for i in 21...40 { _ = d.step(altitude: 1000 + Double(i)) }
        XCTAssertEqual(d.state, .lift)
        for i in 0..<30 { _ = d.step(altitude: 1040 - 3 * Double(i), speed: 10, rollVariance: 400, edgeChanges: 5) }
        XCTAssertEqual(d.state, .run)
    }

    /// N50: a second descent on the same piste does not use the altitudes of the first one, and an old barometer value says nothing.
    func testSlopeUsesOnlyThisDescent() throws {
        let json = #"{"runs":[[12.2,47.49,1200,12.2,47.5,1500]],"lifts":[]}"#
        var s = SlopeEstimator(index: try PisteIndex(json: Data(json.utf8)))
        func at(_ t: Double, _ station: Double, _ altitude: Double?) -> SlopeEstimator.Result {
            s.update(LocationFix(t: t, lat: 47.5 - station / 111_320, lon: 12.2, speed: 8, course: 180), altitude: altitude)
        }
        for i in 0..<10 { _ = at(Double(i), Double(i) * 8 + 100, 1500 - Double(i) * 2) }
        // half an hour later, the weather has moved the barometer by 40 m
        let again = at(1800, 230, 1420)
        XCTAssertEqual(again.pitch, 15.1, accuracy: 0.3)        // from the map
    }

    func testSlope() throws {
        XCTAssertEqual(SlopeEstimator.crossSlope(alpha: 20, psi: 90), 20, accuracy: 1e-9)
        XCTAssertEqual(SlopeEstimator.crossSlope(alpha: 20, psi: 0), 0, accuracy: 1e-9)
        // piste going south, stored bottom to top: 0.01 deg = 1113 m long, 300 m high
        let json = #"{"runs":[[12.2,47.49,1200,12.2,47.5,1500]],"lifts":[[12.25,47.49,1200,12.25,47.5,1500]]}"#
        let idx = try PisteIndex(json: Data(json.utf8))
        var s = SlopeEstimator(index: idx)
        // heading west across the fall line: terrain drops to the left, so beta is negative
        let west = s.update(LocationFix(t: 0, lat: 47.495, lon: 12.2001, speed: 8, course: 270), altitude: nil)
        XCTAssertEqual(west.beta, -15.1, accuracy: 0.3)
        let down = s.update(LocationFix(t: 1, lat: 47.495, lon: 12.2001, speed: 8, course: 180), altitude: nil)
        XCTAssertEqual(down.beta, 0, accuracy: 0.1)
        XCTAssertEqual(down.pitch, 15.1, accuracy: 0.3)
        XCTAssertEqual(s.update(LocationFix(t: 2, lat: 47.495, lon: 12.21, speed: 8, course: 270), altitude: nil).beta, 0)
        XCTAssertTrue(idx.isOnLift(LocationFix(t: 0, lat: 47.495, lon: 12.2502, speed: 5, course: 5), distance: 30, course: 25))
        XCTAssertFalse(idx.isOnLift(LocationFix(t: 0, lat: 47.495, lon: 12.2502, speed: 5, course: 90), distance: 30, course: 25))
    }
}
