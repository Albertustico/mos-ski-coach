import XCTest
@testable import MosFusion

/// The weights of the Alto:IQ in each style (docs/ALTO_SCORE.md).
final class ScoreContractTests: XCTestCase {
    private let kinds: [TurnStyle: SwingKind] = [.short: .short, .long: .gs, .skidded: .drift]
    /// 1 s turns that follow each other. nil: the style is unknown.
    private func row(_ n: Int, _ style: TurnStyle?, _ q: TurnQuality, from start: Double = 100, uneven: Bool? = false) -> [TurnMetrics] {
        (0..<n).map { i in
            var m = TurnMetrics()
            m.start = start + Double(i); m.duration = 1; m.isRight = i % 2 == 0
            m.maxEdge = 40; m.reliable = true; m.quality = q; m.transitionMS = 550       // a rhythm of 60
            var p = SwingPrediction(kind: style.flatMap { kinds[$0] } ?? .short, confidence: 90, highBand: 0.1, chopped: uneven)
            if style == .medium { p.confidence = 50; p.cleanConfidence = 90 }
            if style == nil { p.confidence = 50 }
            m.prediction = p
            return m
        }
    }
    private let turning = TurnQuality(balance: 70, edging: 40, rotary: 90, rhythm: 60)
    private let edging = TurnQuality(balance: 70, edging: 90, rotary: 40, rhythm: 60)

    func testEveryContractIsAFullScaleAndRaisesNoRisk() {
        for style in TurnStyle.allCases {
            let c = ScoreContract.of(style)
            XCTAssertEqual(c.balance + c.edging + c.rotary + c.rhythm, 1, accuracy: 1e-12)
            XCTAssertLessThanOrEqual(c.edging, 0.30, "edge angle and load")
            XCTAssertLessThanOrEqual(c.rhythm, 0.15, "time of the edge change")
            XCTAssertEqual(c.value(TurnQuality(balance: 100, edging: 100, rotary: 100, rhythm: 100)), 160)
            XCTAssertEqual(c.value(TurnQuality(balance: 0, edging: 0, rotary: 0, rhythm: 0)), 0)
        }
        XCTAssertEqual(Set(TurnStyle.allCases.filter { ScoreContract.of($0) != .standard }), [.short])
        XCTAssertEqual(ScoreContract.of(nil), .standard)
    }

    func testTheSameTurnsInOtherStyles() throws {
        for (q, old, short) in [(turning, 103, 107), (edging, 107, 103)] {
            for style in TurnStyle.allCases {
                let s = try XCTUnwrap(AltoScore.best(row(8, style, q)))
                XCTAssertEqual(s.style, style)
                XCTAssertEqual(s.value, style == .short ? short : old, style.rawValue)
                XCTAssertEqual(s.contract, style == .short ? "short.1" : "standard.1")
                XCTAssertEqual(s.quality.iq, old, "single turns and means keep the standard weights")
            }
        }
    }

    func testAnUnknownStyleIsNeverGuessed() {
        XCTAssertNil(AltoScore.best(row(12, nil, turning)))
        var turns = row(15, .short, turning)
        turns[7].prediction?.confidence = 50
        XCTAssertNil(AltoScore.best(turns))
        // between the styles: the standard weights, also with five short turns in it
        turns = row(8, .short, turning)
        let medium = row(8, .medium, turning)
        for i in [1, 4, 6] { turns[i].prediction = medium[i].prediction }
        XCTAssertEqual(AltoScore.best(turns)?.style, .medium)
        XCTAssertEqual(AltoScore.best(turns)?.contract, "standard.1")
    }

    /// Weights of a style must not decide which style a run is scored in.
    func testAChangeOfStyleIsNoWayToAHigherScore() throws {
        let better = TurnQuality(balance: 70, edging: 42, rotary: 90, rhythm: 60)      // 104 against 103 and 107
        let s = try XCTUnwrap(AltoScore.best(row(10, .short, turning) + row(10, .long, better, from: 120)))
        XCTAssertEqual(s.style, .long)
        XCTAssertEqual(s.value, 104)
        XCTAssertEqual(AltoScore.windows(row(10, .short, turning) + row(10, .long, better, from: 120)).map(\.value).max(), 107)
        XCTAssertNil(AltoScore.best(row(6, .short, turning) + row(6, .long, better, from: 106)), "no window over the change")
    }

    func testInsideAStyleItsOwnWeightsFindTheBestEight() throws {
        let a = row(8, .short, edging), b = row(8, .short, turning, from: 120)
        let s = try XCTUnwrap(AltoScore.best(a + b))
        XCTAssertEqual(s.value, 107)
        XCTAssertEqual(s.firstTurn, 8)
        XCTAssertEqual(AltoScore.best(row(8, .long, edging) + row(8, .long, turning, from: 120))?.firstTurn, 0)
    }

    func testTheMedianHasTheWeightsOfTheScore() throws {
        let m = try XCTUnwrap(AltoMedian(row(20, .short, turning)))
        XCTAssertEqual(m.value, 107)
        XCTAssertEqual(m.version, AltoScore.currentVersion)
        XCTAssertEqual(m.style, .short)
    }

    // MARK: no reward for angle, load and speed

    /// A clean 1 s turn. `gap`: how much flatter the inside boot is, in degrees.
    private func turn(edge: Double = 40, load: Double = 0.4, gap: Double = 5, speed: Double = 8) throws -> TurnQuality {
        let rows = (-30...100).map { i -> PairedSample in
            let t = Double(i) / 100, wave = sin(.pi * t)
            let left = BodySample(roll: edge * wave, pitch: 1, yawRate: -40, g: 1 + load * abs(wave))
            var right = left
            right.roll = (edge - gap) * wave
            return PairedSample(t: t, left: left, right: right)
        }
        var m = try XCTUnwrap(TurnAnalyzer.analyze(rows, span: TurnSpan(start: 0, end: 1, sign: 1)))
        m.speed = speed
        return try XCTUnwrap(m.quality)
    }
    private func exact(_ c: ScoreContract, _ q: TurnQuality) -> Double {
        1.6 * (c.balance * q.balance + c.edging * q.edging + c.rotary * q.rotary + c.rhythm * q.rhythm)
    }

    func testNoStyleGivesMoreForAngleOrLoadThanBefore() throws {
        for gap in [0.0, 5] {
            for (low, high) in [(20.0, 30.0), (30, 40), (40, 50), (20, 50)] {
                let a = try turn(edge: low, gap: gap), b = try turn(edge: high, gap: gap)
                let old = exact(.standard, b) - exact(.standard, a), new = exact(.short, b) - exact(.short, a)
                XCTAssertLessThanOrEqual(new, old + 1e-9, "\(low) to \(high) degrees, gap \(gap)")
            }
        }
        // above the cap nothing is left to win, apart from the same gap being a smaller part of the angle
        let cap = try turn(edge: 50, gap: 0), steep = try turn(edge: 70, gap: 0)
        XCTAssertEqual(exact(.short, steep), exact(.short, cap), accuracy: 0.5)
        for (low, high) in [(0.1, 0.4), (0.4, 0.8), (0.8, 2)] {
            let a = try turn(load: low), b = try turn(load: high)
            XCTAssertLessThanOrEqual(exact(.short, b) - exact(.short, a), exact(.standard, b) - exact(.standard, a) + 1e-9, "\(low) to \(high) g")
        }
    }

    func testSpeedChangesNothing() throws {
        XCTAssertEqual(try turn(speed: 3), try turn(speed: 25))
        for style in TurnStyle.allCases {
            var slow = row(8, style, turning), fast = slow
            for i in slow.indices { slow[i].speed = 3; fast[i].speed = 25 }
            XCTAssertEqual(AltoScore.best(slow), AltoScore.best(fast))
        }
    }

    /// Better technique never lowers the value, in every style and for every part.
    func testEveryPartCountsUpwards() {
        for style in TurnStyle.allCases {
            let c = ScoreContract.of(style)
            for part in [\TurnQuality.balance, \.edging, \.rotary, \.rhythm] {
                var last = -1
                for level in stride(from: 0.0, through: 100, by: 10) {
                    var q = turning
                    q[keyPath: part] = level
                    XCTAssertGreaterThan(c.value(q), last)
                    last = c.value(q)
                }
            }
        }
    }

    // MARK: slope

    /// The same turns, analysed and classified the way the engine does it, on flat and on steep slopes.
    func testTheSameTurnsScoreTheSameOnFlatAndSteepSlopes() throws {
        func score(_ grade: Double, snow: Double) throws -> AltoScore {
            let classifier = AISwingClassifier()
            let turns = try (0..<8).map { i -> TurnMetrics in
                let sign = i % 2 == 0 ? 1.0 : -1.0, start = 0.8 * Double(i)
                let rows = (-32...84).map { k -> PairedSample in
                    let x = Double(k) / 84
                    let foot = BodySample(roll: sign * 30 * sin(.pi * x), yawRate: sign * 40, g: 1.2)
                    return PairedSample(t: start + 0.8 * x, left: foot, right: foot, slopePitch: grade)
                }
                var m = try XCTUnwrap(TurnAnalyzer.analyze(rows, span: TurnSpan(start: start, end: start + 0.8, sign: Int(sign))))
                m.speed = 5; m.reliable = true
                m.prediction = classifier.classify(AISwingClassifier.features(m, rows: rows, rms: snow, zcr: snow))
                m.quality?.allow(for: m.prediction)
                return m
            }
            XCTAssertEqual(turns[0].prediction?.grade, grade > 0 ? grade : nil)
            return try XCTUnwrap(AltoScore.best(turns))
        }
        for snow in [190.0, 30] {
            let flat = try score(0, snow: snow)
            for grade in [5.0, 15, 16, 25, 35, 45] {
                let steep = try score(grade, snow: snow)
                XCTAssertEqual(steep.value, flat.value, "\(grade)")
                XCTAssertEqual(steep.quality, flat.quality, "\(grade)")
            }
        }
    }

    func testOnlyTheSnowGivesAnAllowance() {
        func edging(_ snow: Surface?, uneven: Bool? = false, grade: Double?) -> TurnQuality {
            var q = turning
            q.allow(for: SwingPrediction(kind: .short, confidence: 90, surface: snow, surfaceConfidence: snow == nil ? nil : 90,
                                         grade: grade, highBand: 0, chopped: uneven))
            return q
        }
        for grade in [nil, 0, 14, 20, 45] as [Double?] {
            XCTAssertEqual(edging(.hard, grade: grade), turning)
            XCTAssertEqual(edging(nil, uneven: true, grade: grade), turning, "unknown snow")
            for q in [edging(.ice, grade: grade), edging(.soft, grade: grade), edging(.hard, uneven: true, grade: grade)] {
                XCTAssertEqual(q.edging, 44.8, accuracy: 1e-9)
                XCTAssertEqual(q.rotary, 90.8, accuracy: 1e-9)
                XCTAssertEqual([q.balance, q.rhythm], [turning.balance, turning.rhythm])
            }
        }
    }

    // MARK: versions

    /// Stored by version 2, which knew no contract.
    func testAStoredScoreKeepsItsValueAndVersion() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(RunSummary(turns: row(9, .short, turning)))) as? [String: Any])
        var score = try XCTUnwrap(json["score"] as? [String: Any])
        score["version"] = "alto-iq.best8.2"; score["value"] = 103; score["contract"] = nil
        json["score"] = score; json["scoreVersion"] = "alto-iq.best8.2"
        let old = try JSONDecoder().decode(RunSummary.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.altoIQ, 103)
        XCTAssertEqual(old.score?.version, "alto-iq.best8.2")
        XCTAssertNil(old.score?.contract)
        let again = try JSONDecoder().decode(RunSummary.self, from: JSONEncoder().encode(old))
        XCTAssertEqual(again, old)
        XCTAssertEqual(RunSummary(turns: row(9, .short, turning)).altoIQ, 107)
        XCTAssertNil(FinishedRun(summary: old, turns: row(20, .short, turning), jumps: [], track: []).altoMedian)
    }
}
