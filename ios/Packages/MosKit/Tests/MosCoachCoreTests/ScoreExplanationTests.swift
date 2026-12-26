import XCTest
@testable import MosFusion
@testable import MosCoachCore

final class ScoreExplanationTests: XCTestCase {
    /// Weak turns first, then 8 good ones: the score and the run have different values.
    private func turns(_ kind: SwingKind = .short, weak: Int = 8, similarity: Double = 80, surface: Surface? = .hard) -> [TurnMetrics] {
        (0..<(weak + 8)).map { i in
            var t = TurnMetrics()
            t.start = 2 * Double(i); t.duration = 2; t.isRight = i % 2 == 0; t.reliable = true; t.maxEdge = 40
            t.edgeSimilarity = i < weak ? 20 : similarity
            t.parallelism = 90; t.transitionMS = i < weak ? 550 : 250       // a rhythm of 60 and 90
            t.quality = i < weak ? TurnQuality(balance: 20, edging: 20, rotary: 20, rhythm: 20) : TurnQuality(balance: 80, edging: 70, rotary: 60, rhythm: 90)
            t.prediction = SwingPrediction(kind: kind, confidence: 90, styleConfidence: 90, cleanConfidence: 90, surface: surface,
                                           surfaceConfidence: surface == nil ? nil : 90, grade: nil, highBand: 0, chopped: false)
            return t
        }
    }

    func testTheDetailsUseTheTurnsOfTheScore() throws {
        let all = turns(), run = RunSummary(turns: all)
        let e = ScoreExplanation(run, turns: all)
        XCTAssertEqual(e.scope, .scored(8..<16))
        XCTAssertEqual(e.turns, Array(all[8..<16]))
        XCTAssertEqual(Metric.similarity.meanValue(e.turns), 80)
        XCTAssertEqual(Metric.similarity.meanValue(all), 50)
        XCTAssertEqual(e.discipline, .short)
        XCTAssertEqual(e.scopeText, "Turns 9 to 16 of the run, the 8 behind the score. Short turns, score version best8.8.")
    }

    func testTurnsThatDoNotFitTheScoreAreNotCalledItsTurns() {
        let all = turns(), run = RunSummary(turns: all)
        var changed = all
        changed[10].quality?.edging = 10
        for other in [Array(all.dropFirst(9)), Array(all.dropLast()), Array(all[..<10] + all[11...]), changed, []] {
            let e = ScoreExplanation(run, turns: other)
            XCTAssertEqual(e.scope, .scoredTurnsMissing)
            XCTAssertEqual(e.turns, other)
        }
    }

    /// A turn before the 8 can be lost or unreadable. The 8 are still the same, only their places are others.
    func testDetailsAndExportFindTheSameTurnsAfterOneBeforeThemIsLost() throws {
        let all = turns(), run = RunSummary(turns: all), left = Array(all.dropFirst())
        XCTAssertEqual(ScoreExplanation(run, turns: left).scope, .scored(7..<15))
        XCTAssertEqual(ScoreExplanation(run, turns: left).turns, Array(all[8...]))
        func range(_ e: RunExport) throws -> JSONValue? {
            let file = try JSONDecoder().decode(JSONValue.self, from: e.data("json"))
            return file["summary"]?["score"]?["turnRange"]
        }
        func export(_ rows: [TurnMetrics]) -> RunExport { RunExport(start: Date(timeIntervalSince1970: 0), summary: run, track: [], turns: rows) }
        XCTAssertEqual(try range(export(all)), .array([.int(8), .int(16)]))
        XCTAssertEqual(try range(export(left)), .array([.int(7), .int(15)]))
        XCTAssertEqual(try range(export(Array(all[..<10] + all[11...]))), .null)
        // cut on purpose: `scope` says so, and the places stay those of the whole run
        XCTAssertEqual(try range(export(all).section(4...40)), .array([.int(8), .int(16)]))
    }

    func testRunsWithoutAScoreOfEightTurnsSaySo() {
        let few = Array(turns(weak: 0).prefix(5))
        let none = ScoreExplanation(RunSummary(turns: few), turns: few)
        XCTAssertEqual(none.scope, .wholeRun)
        XCTAssertEqual(none.scopeText, "All turns of the run. There is no score.")
        XCTAssertNil(none.points(0))
        XCTAssertEqual(none.note(.metric(.parallel)), "5 of 5 turns")

        var old = RunSummary(turns: turns())
        old.score = nil; old.scoreVersion = nil
        let e = ScoreExplanation(old, turns: turns())
        XCTAssertEqual(e.scope, .wholeRun)
        XCTAssertTrue(e.scopeText.contains("mean of the whole run"))
        XCTAssertNil(e.points(0))
    }

    func testPointsComeFromTheContractAndAddUpToTheScore() throws {
        for kind in [SwingKind.short, .gs] {
            let all = turns(kind), run = RunSummary(turns: all)
            let e = ScoreExplanation(run, turns: all)
            let points = try (0..<4).map { try XCTUnwrap(e.points($0)) }
            XCTAssertEqual(points.map(\.points).reduce(0, +), Double(try XCTUnwrap(run.altoIQ)), accuracy: 0.51)
            XCTAssertEqual(points.map(\.most).reduce(0, +), 160, accuracy: 1e-9)
        }
        let short = turns()
        XCTAssertEqual(ScoreExplanation(RunSummary(turns: short), turns: short).pointsText(1), "Counts 25%: 28.0 of 40 points")
        let one = ScoreExplanation(turn: short[8], version: AltoScore.currentVersion)
        XCTAssertEqual(one.pointsText(1), "Counts 30%: 33.6 of 48 points")
        XCTAssertNil(ScoreExplanation(turn: short[8], version: "alto-iq.best8.2").points(1))
    }

    func testOlderVersionsShowNoPointsAndNoRole() throws {
        let all = turns()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(RunSummary(turns: all))) as? [String: Any])
        var score = try XCTUnwrap(json["score"] as? [String: Any])
        score["version"] = "alto-iq.best8.2"; score["contract"] = nil
        json["score"] = score; json["scoreVersion"] = "alto-iq.best8.2"
        let old = try JSONDecoder().decode(RunSummary.self, from: JSONSerialization.data(withJSONObject: json))
        let e = ScoreExplanation(old, turns: all)
        XCTAssertEqual(e.scope, .scored(8..<16))
        XCTAssertNil(e.points(0))
        XCTAssertEqual(e.note(.metric(.parallel)), "8 of 8 turns")
        XCTAssertTrue(e.scopeText.hasSuffix("score version best8.2."))
    }

    func testMissingValuesAreCountedAndNeverZero() {
        var all = turns()
        for i in all.indices { all[i].transitionMS = (8..<11).contains(i) ? 200 : nil }
        let e = ScoreExplanation(RunSummary(turns: all), turns: all)
        XCTAssertEqual(e.note(.metric(.transition)), "Counts in Rhythm · 3 of 8 turns")
        XCTAssertEqual(Metric.transition.meanValue(e.turns), 200)
        XCTAssertEqual(e.note(.metric(.sync)), "Shown only, not in the score · 0 of 8 turns")
        XCTAssertNil(Metric.sync.meanValue(e.turns))
        XCTAssertEqual(e.note(.notMeasured(name: "", reason: "")), "Not measurable")
    }

    /// Changes one input of the formula at a time. What moves no part of the score must not be called a part of it.
    func testTheRolesFollowTheFormula() throws {
        let rows = (0...100).map { i -> PairedSample in
            let foot = BodySample(roll: 40 * sin(.pi * Double(i) / 100), yawRate: 30, g: 1.2)
            return PairedSample(t: Double(i) * 0.02, left: foot, right: foot)
        }
        func quality(_ change: (inout TurnMetrics) -> Void) -> TurnQuality {
            var m = TurnMetrics()
            m.duration = 2; m.maxEdge = 40; m.parallelism = 50; m.edgeSimilarity = 50; m.earlyEdging = 50; m.edgeReversal = 10; m.wedge = false; m.transitionMS = 300
            change(&m)
            return TurnQuality.evaluate(&m, rows, apex: 50, config: FusionConfig())
        }
        let base = quality { _ in }
        let changes: [(Metric, (inout TurnMetrics) -> Void)] = [
            (.angle, { $0.maxEdge = 30 }), (.early, { $0.earlyEdging = 80 }), (.shape, { $0.edgeReversal = 0 }),
            (.parallel, { $0.parallelism = 90 }), (.similarity, { $0.edgeSimilarity = 90 }), (.transition, { $0.transitionMS = 200 }),
            (.stability, { $0.pitchScatter = 9 }), (.pressure, { $0.outsideLoadShare = 90 }), (.separation, { $0.separationChange = 40 }),
            (.sync, { $0.syncRMS = 20 }), (.rotation, { $0.rotationDPS = 80 })]
        for (metric, change) in changes {
            let q = quality(change)
            let moved = zip([q.balance, q.edging, q.rotary, q.rhythm], [base.balance, base.edging, base.rotary, base.rhythm]).map { abs($0 - $1) > 1e-9 }
            switch metric.role {
            case .counts(let part): XCTAssertEqual(moved, (0..<4).map { $0 == part }, metric.rawValue)
            default: XCTAssertFalse(moved.contains(true), metric.rawValue)
            }
        }
    }

    private func input(_ day: Int, id: String? = nil, _ turns: [TurnMetrics], snow: Set<SkiDayNote.Snow> = []) -> PisteRunInput {
        PisteRunInput(id: id ?? "run\(day)", start: Date(timeIntervalSince1970: 1_800_000_000 + Double(day) * 86_400), summary: RunSummary(turns: turns),
                      turns: turns.map { StoredRun.data($0) }, track: Data(), notedSnow: snow)
    }

    func testTheUsualValueNeedsFiveOtherRunsOfTheSameKind() throws {
        let shown = input(9, turns())
        let five = (1...5).map { input($0, turns(similarity: 60 + Double($0))) }
        let usual = try XCTUnwrap(PersonalReference(for: shown, others: five)?.usual(.similarity))
        XCTAssertEqual(usual.value, 63)
        XCTAssertEqual(usual.runs, 5)
        XCTAssertEqual(usual.from, five[0].start)
        XCTAssertEqual(usual.to, five[4].start)
        let four = Array(five.prefix(4))
        XCTAssertNil(PersonalReference(for: shown, others: four))
        // the same run twice, the shown run, another style, other snow, unknown snow
        for extra in [input(6, id: "run1", turns()), shown, input(6, turns(.gs)), input(6, turns(surface: .soft)), input(6, turns(surface: nil))] {
            XCTAssertNil(PersonalReference(for: shown, others: four + [extra]))
        }
        XCTAssertNil(PersonalReference(for: input(9, turns(surface: nil)), others: five))
    }

    func testTheUsualValueNeedsAllScoredTurnsAndNeverIsAnAngle() throws {
        var partly = turns()
        for i in partly.indices { partly[i].transitionMS = (8..<15).contains(i) ? 100 : nil }
        let runs = (1...5).map { input($0, partly) }
        let usual = try XCTUnwrap(PersonalReference(for: input(9, turns()), others: runs))
        XCTAssertNil(usual.usual(.transition))
        XCTAssertNil(usual.usual(.angle))
        XCTAssertNil(usual.usual(.duration))
        XCTAssertNotNil(usual.usual(.parallel))
    }
}
