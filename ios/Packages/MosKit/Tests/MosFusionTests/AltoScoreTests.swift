import XCTest
@testable import MosBLE
@testable import MosFusion

/// Which 8 turns make the Alto:IQ (audit A32) and what the turn model may decide and learn (A05 to A07).
final class AltoScoreTests: XCTestCase {
    private func prediction(_ kind: SwingKind = .medium, sure: Int = 85, uneven: Bool? = false) -> SwingPrediction {
        SwingPrediction(kind: kind, confidence: sure, highBand: 0.1, chopped: uneven)
    }
    /// Turns of 1 s that follow each other, `level` for all four parts. The time of the edge change fits to a rhythm of 60 or more.
    private func row(_ levels: [Double], from start: Double = 100, right: Bool = true,
                     _ change: (Int, inout TurnMetrics) -> Void = { _, _ in }) -> [TurnMetrics] {
        levels.indices.map { i in
            var m = TurnMetrics()
            m.start = start + Double(i); m.duration = 1; m.isRight = (i % 2 == 0) == right
            m.maxEdge = 40; m.speed = 10; m.reliable = true
            m.quality = TurnQuality(balance: levels[i], edging: levels[i], rotary: levels[i], rhythm: levels[i])
            m.transitionMS = 550 - 10 * Int(max(0, levels[i] - 60).rounded())
            m.prediction = prediction()
            change(i, &m)
            return m
        }
    }
    private func same(_ n: Int, _ level: Double) -> [Double] { Array(repeating: level, count: n) }
    /// Forty different levels. In typed steps, because Xcode gives up on type-checking the sum as a single expression.
    private func unevenLevels() -> [Double] {
        (0..<40).map { (i: Int) -> Double in
            let wave: Double = 30 * sin(Double(i) * 0.7)
            let step = Double(i % 5)
            return 50 + wave + step
        }
    }

    // MARK: selection

    func testSevenTurnsGiveNoScore() throws {
        let seven = RunSummary(turns: row(same(7, 70)))
        XCTAssertNil(seven.altoIQ)
        XCTAssertNil(seven.scoredQuality)
        XCTAssertNotNil(seven.quality)                              // still there as an average, not as the score
        XCTAssertEqual(AltoScore.warmUp(row(same(7, 70))), 7)
        let eight = RunSummary(turns: row(same(8, 70)))
        XCTAssertEqual(eight.altoIQ, 112)
        XCTAssertEqual(eight.score?.turnRange, 0..<8)
        XCTAssertEqual(eight.scoreVersion, AltoScore.currentVersion)
    }

    func testTheBestEightCountAndNotTheLongestRow() throws {
        var turns = row(same(9, 40))
        turns += row(same(8, 80), from: 120)
        let s = try XCTUnwrap(AltoScore.best(turns))
        XCTAssertEqual(s.value, 128)
        XCTAssertEqual(s.turnRange, 9..<17)
        XCTAssertEqual(s.start, 120)
        XCTAssertEqual(s.end, 128)
        // inside one long row too, by comparison with every window
        let levels = unevenLevels()
        let all = (0...32).map { TurnQuality.window(row(levels)[$0..<($0 + 8)])!.iq }
        XCTAssertEqual(AltoScore.best(row(levels))?.value, all.max())
        XCTAssertEqual(AltoScore.best(row(levels))?.firstTurn, all.firstIndex(of: all.max()!))
    }

    func testEqualWindowsKeepTheFirst() {
        XCTAssertEqual(AltoScore.best(row(same(30, 60)))?.firstTurn, 0)
    }

    func testNothingIsBridged() {
        let changes: [(String, (inout TurnMetrics) -> Void)] = [
            ("rejected", { $0.reliable = false }),
            ("not checked", { $0.reliable = nil }),
            ("no quality", { $0.quality = nil }),
            ("broken quality", { $0.quality?.balance = .nan }),
            ("no style", { $0.prediction = nil }),
            ("unsure style", { $0.prediction?.confidence = 60 }),
            ("other style", { $0.prediction = SwingPrediction(kind: .short, confidence: 90, highBand: 0.1) }),
            ("same side", { $0.isRight.toggle() }),
            ("repeated", { $0.start -= 1 }),
            ("clock set back", { $0.start -= 50 })]
        for (name, change) in changes {
            let turns = row(same(15, 70)) { i, m in if i == 7 { change(&m) } }
            XCTAssertNil(AltoScore.best(turns), name)
        }
        // a pause in which one turn was not recognised
        XCTAssertNil(AltoScore.best(row(same(7, 70)) + row(same(7, 70), from: 108.2, right: false)))
        // the old index does not bridge a rejected turn either
        XCTAssertNil(RunSummary(turns: row(same(15, 70)) { i, m in if i == 7 { m.reliable = false } }).msi)
    }

    func testMediumAndLongTurnsAreOneStyleButUnevenSnowIsAnother() {
        let mixed = row(same(8, 70)) { i, m in m.prediction = self.prediction(i % 3 == 0 ? .gs : .medium) }
        XCTAssertEqual(AltoScore.best(mixed)?.style, .long)
        XCTAssertNil(AltoScore.best(row(same(8, 70)) { i, m in m.prediction = self.prediction(uneven: i > 3) }))
        let unknown = row(same(8, 70)) { i, m in m.prediction = self.prediction(uneven: i > 3 ? nil : true) }
        XCTAssertNotNil(AltoScore.best(unknown))
        XCTAssertNil(AltoScore.best(unknown)?.uneven)
    }

    private func styled(_ styles: [TurnStyle]) -> [TurnMetrics] {
        row(same(styles.count, 70)) { i, m in
            switch styles[i] {
            case .short: m.prediction = self.prediction(.short)
            case .long: m.prediction = self.prediction(.medium)
            case .skidded: m.prediction = self.prediction(.drift)
            case .medium: m.prediction = self.prediction(.short, sure: 50); m.prediction?.cleanConfidence = 90
            }
        }
    }

    func testMediumTurnsAreAStyleAndARoofForTheirNeighbours() {
        let s = TurnStyle.short, m = TurnStyle.medium, l = TurnStyle.long, d = TurnStyle.skidded
        func style(_ a: [TurnStyle]) -> TurnStyle? { AltoScore.best(styled(a))?.style }
        XCTAssertEqual(style([m, m, m, m, m, m, m, m]), .medium)
        XCTAssertEqual(style([s, m, s, m, m, s, m, s]), .medium)
        XCTAssertEqual(style([l, m, m, l, m, l, m, l]), .medium)
        XCTAssertEqual(style([s, s, m, s, s, m, s, s]), .short)         // two turns at the border do not change the style
        XCTAssertEqual(style([l, l, l, l, m, l, l, l]), .long)
        XCTAssertNil(style([s, s, s, s, l, l, l, l]))
        XCTAssertNil(style([s, s, s, m, m, l, l, l]))
        XCTAssertNil(style([m, m, m, m, d, m, m, m]))
        XCTAssertEqual(style([d, d, d, d, d, d, d, d]), .skidded)
    }

    // MARK: median

    func testTheMedianNeedsTwoWindowsWithoutACommonTurn() throws {
        XCTAssertNil(AltoMedian(row(same(15, 70))))
        let m = try XCTUnwrap(AltoMedian(row(same(16, 70))))
        XCTAssertEqual([m.value, m.windows], [112, 9])
        XCTAssertEqual(m.version, AltoScore.currentVersion)
        // two rows with a rejected turn between them
        let two = AltoMedian(row(same(17, 70)) { i, m in if i == 8 { m.reliable = false } })
        XCTAssertEqual(two?.windows, 2)
        // eight good turns do not make a usual level out of seven more
        XCTAssertNil(AltoMedian(row(same(16, 70)) { i, m in if i == 8 { m.reliable = false } }))
    }

    func testTheMedianIsTheMiddleOfTheSameWindows() throws {
        let levels = unevenLevels()
        let turns = row(levels)
        let all = (0...32).map { TurnQuality.window(turns[$0..<($0 + 8)])!.iq }.sorted()
        XCTAssertEqual(AltoScore.windows(turns).map(\.value).sorted(), all)
        XCTAssertEqual(AltoMedian(turns)?.value, all[16])
        XCTAssertLessThan(try XCTUnwrap(AltoMedian(turns)).value, try XCTUnwrap(AltoScore.best(turns)).value)
    }

    func testTheMedianStaysInTheStyleOfTheBestWindow() throws {
        let long = row(same(16, 80)), short = row(same(20, 40), from: 200) { _, m in m.prediction = self.prediction(.short) }
        let m = try XCTUnwrap(AltoMedian(long + short))
        XCTAssertEqual(m.style, .long)
        XCTAssertEqual([m.value, m.windows], [128, 9])
        // one good window of a style is no usual level, also not with help from another style
        XCTAssertNil(AltoMedian(Array(long.prefix(8)) + short))
    }

    func testNoMedianWithoutAnAltoIQ() {
        let turns = row(same(20, 70))
        var run = FinishedRun(summary: RunSummary(turns: turns), turns: turns, jumps: [], track: [])
        XCTAssertEqual(run.altoMedian?.value, 112)
        run.summary.hasGap = true
        XCTAssertNil(run.altoMedian)
        run.summary.hasGap = nil
        run.summary.scoreVersion = "alto-iq.best8.1"
        XCTAssertNil(run.altoMedian)
    }

    /// The first of several equal windows, also when the equal one comes from another part of the run.
    func testTheSameTurnsAlwaysGiveTheSameWindow() {
        let turns = row(same(8, 60)) + row(same(8, 75), from: 120) + row(same(8, 75), from: 140) + row(same(8, 60), from: 160)
        for _ in 0..<5 { XCTAssertEqual(AltoScore.best(turns)?.turnRange, 8..<16) }
        XCTAssertEqual(AltoScore.windows(turns).map(\.firstTurn), [0, 8, 16, 24])
    }

    func testOldRunsKeepTheirScore() throws {
        var old = RunSummary(turns: row(same(6, 70)))
        old.score = nil; old.scoreVersion = nil; old.moIQ = 97
        let stored = try JSONDecoder().decode(RunSummary.self, from: JSONEncoder().encode(old))
        XCTAssertEqual(stored.altoIQ, 97)
        XCTAssertEqual(stored.scoredQuality, old.quality)
        old.moIQ = nil
        XCTAssertEqual(old.altoIQ, 112)
        // a new run without 8 turns does not fall back to another number
        var new = RunSummary(turns: row(same(7, 70)))
        new.moIQ = 97
        XCTAssertNil(new.altoIQ)
        let full = RunSummary(turns: row(same(9, 70)))
        XCTAssertEqual(try JSONDecoder().decode(RunSummary.self, from: JSONEncoder().encode(full)), full)
        var gap = full
        gap.hasGap = true
        XCTAssertNil(gap.altoIQ)
    }

    func testBrakingOfTheBootsIsNoBalance() {
        let with = RunSummary(turns: row(same(10, 70)) { _, m in m.forwardMove = true })
        let without = RunSummary(turns: row(same(10, 70)))
        XCTAssertEqual(with.sub.balance, 100)
        XCTAssertEqual(with.sub, without.sub)
        XCTAssertEqual(with.msi, without.msi)
        XCTAssertEqual(with.score, without.score)
    }

    // MARK: model

    private func features(_ x: [Double]) -> AISwingClassifier.Features { .init(swing: x, snow: [2.8, 2.8, 1.1], band: 0.6) }

    func testATurnBetweenTheStylesIsUndecided() {
        let model = AISwingClassifier()
        // the example of the audit: 4 s, 3 m/s, 60 degrees, jerk 18, parallelism 65, band 0.6
        let odd = model.classify(features([5, 0.6, 60.0 / 23, 1 + 0.7 + 0.39]))
        XCTAssertLessThan(odd.confidence, SwingPrediction.decisive)
        XCTAssertNil(odd.style)
        // between medium and long the kind is open, but both are long turns
        let between = model.classify(features([3.4, 2.7, 2.05, 0.15]))
        XCTAssertLessThan(between.confidence, SwingPrediction.decisive)
        XCTAssertEqual(between.style, .long)
    }

    func testSnowIsOnlyNamedAsFarAsItIsKnown() {
        var p = prediction()
        p.surface = .soft; p.surfaceConfidence = 60
        XCTAssertNil(p.terrainLabel)
        p.surfaceConfidence = 80
        XCTAssertEqual(p.terrainLabel, "Soft snow")
        p.chopped = true
        XCTAssertEqual(p.terrainLabel, "Uneven snow")
        p.surface = nil
        XCTAssertNil(p.snow)
    }

    /// A descent with 1 s turns. `wrong`: the sides are swapped, so every turn is rejected.
    private func ride(wrong: Bool = false, uncertain: Range<Double>? = nil) -> (engine: SessionEngine, turns: [TurnMetrics], run: FinishedRun?) {
        var config = FusionConfig()
        config.minTurn = 0.4
        let e = SessionEngine(config: config)
        e.enforceQuality = true
        e.wrongSide = wrong
        var turns: [TurnMetrics] = [], run: FinishedRun?
        func take(_ events: [SessionEngine.Event]) {
            for case .turn(let m) in events { turns.append(m) }
            for case .runFinished(let r) in events { run = r }
        }
        for i in 0..<4000 {
            let t = Double(i) / 100
            var b = BodySample(roll: 34 * sin(.pi * t / 0.8))
            if uncertain?.contains(t) == true { b.quality = .doubtful }
            for side in Side.allCases {
                e.health.add([SensorSample(t: t, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3())], side: side, arrival: t + 0.02)
            }
            take(e.process(t: t, b, b))
            if i % 100 == 0 {
                take(e.barometer(altitude: 2000 - 3 * t, t: t))
                take(e.location(LocationFix(t: t, lat: 47 - t * 6 * 9e-6, lon: 12, speed: 6, course: 180, accuracy: 4)))
            }
        }
        take(e.finish())
        return (e, turns, run)
    }

    func testRejectedTurnsNeitherTeachNorShow() {
        let bad = ride(wrong: true)
        XCTAssertGreaterThan(bad.turns.count, 20)
        XCTAssertTrue(bad.turns.allSatisfy { $0.reliable == false && $0.prediction == nil })
        XCTAssertNil(bad.engine.live.prediction)
        XCTAssertEqual(bad.engine.classifier.swing.centers, AISwingClassifier().swing.centers)
        XCTAssertEqual(bad.engine.classifier.snow.centers, AISwingClassifier().snow.centers)
        XCTAssertNil(bad.run?.summary.altoIQ)
        let good = ride()
        XCTAssertTrue(good.turns.contains { $0.prediction?.style == .short })
        XCTAssertNotEqual(good.engine.classifier.swing.centers, AISwingClassifier().swing.centers)
    }

    func testARunThroughTheEngineIsScored() throws {
        let s = try XCTUnwrap(ride().run)
        let score = try XCTUnwrap(s.summary.score)
        XCTAssertEqual(s.summary.altoIQ, score.value)
        XCTAssertEqual(score.style, .short)
        XCTAssertEqual(TurnQuality.average(s.turns[score.turnRange].compactMap(\.quality)).map(ScoreContract.short.value), score.value)
        XCTAssertEqual(score.start, s.turns[score.firstTurn].start)
    }

    func testATurnWithAnUncertainClockIsRejected() {
        let turns = ride(uncertain: 20.0..<20.3).turns
        let hit = turns.filter { $0.start < 20.3 && $0.end > 20 }
        XCTAssertFalse(hit.isEmpty)
        XCTAssertTrue(hit.allSatisfy { $0.reliable == false })
        XCTAssertTrue(turns.contains { $0.start > 25 && $0.reliable == true })
    }

    /// 36 ordinary synthetic descents around the borders: 5.5 to 9 m/s, turns of 1.0 to 1.7 s on average that differ by
    /// up to 15 %. `strict` is the rule of version 1, which needs 8 clearly short or clearly long turns.
    func testOrdinaryRunsAroundTheBordersGetAScore() throws {
        var random = Seeded(s: 88_172_645_463_325_252)
        var before = 0, after = 0, runs = 0, styles: [TurnStyle: Int] = [:]
        var shifts: [(style: TurnStyle, old: Int, new: Int)] = []
        for speed in [5.5, 6.5, 8, 9] {
            for length in [1.0, 1.1, 1.2, 1.3, 1.4, 1.5, 1.6, 1.7, 1.35] {
                var config = FusionConfig()
                config.minTurn = 0.4
                let e = SessionEngine(config: config)
                e.enforceQuality = true
                var run: FinishedRun?, begin = 0.0, duration = length, sign = 1.0, lean = 34.0
                func take(_ events: [SessionEngine.Event]) { for case .runFinished(let r) in events { run = r } }
                for i in 0..<4500 {
                    let t = Double(i) / 100
                    if t >= begin + duration {
                        begin += duration
                        sign = -sign
                        duration = length * Double.random(in: 0.85...1.15, using: &random)
                        lean = Double.random(in: 28...40, using: &random)
                    }
                    let b = BodySample(roll: sign * lean * sin(.pi * (t - begin) / duration))
                    for side in Side.allCases {
                        e.health.add([SensorSample(t: t, q: Quat(), acc: Vec3(0, 0, 9.81), gyro: Vec3())], side: side, arrival: t + 0.02)
                    }
                    take(e.process(t: t, b, b))
                    if i % 100 == 0 {
                        take(e.barometer(altitude: 2000 - 2 * t, t: t))
                        take(e.location(LocationFix(t: t, lat: 47 - t * speed * 9e-6, lon: 12, speed: speed, course: 180, accuracy: 4)))
                    }
                }
                take(e.finish())
                let r = try XCTUnwrap(run)
                XCTAssertNotEqual(r.summary.hasGap, true)
                runs += 1
                let clear = r.turns.map { t in t.reliable == true ? t.prediction?.style.flatMap { $0 == .medium ? nil : $0 } : nil }
                if clear.count >= 8, (0...(clear.count - 8)).contains(where: { i in
                    clear[i] != nil && clear[i..<(i + 8)].allSatisfy { $0 == clear[i] }
                }) { before += 1 }
                if let s = r.summary.score {
                    after += 1; styles[s.style, default: 0] += 1
                    // version 2: the same windows, all with the standard weights
                    let old = try XCTUnwrap(AltoScore.windows(r.turns).map(\.quality.iq).max())
                    XCTAssertEqual(AltoScore.windows(r.turns).first { $0.quality.iq == old }?.style, s.style)
                    shifts.append((s.style, old, s.value))
                }
            }
        }
        print("synthetic ordinary runs with an Alto:IQ: \(before) -> \(after) of \(runs),",
              styles.map { "\($0.key.rawValue) \($0.value)" }.sorted().joined(separator: ", "))
        XCTAssertLessThan(before, runs)
        XCTAssertEqual(after, runs)
        let shift = shifts.map { $0.new - $0.old }.sorted()
        print("Alto:IQ, standard weights -> weights of the style: median \(median(shifts.map { Double($0.old) })) ->",
              "\(median(shifts.map { Double($0.new) })), change \(shift.first ?? 0)...\(shift.last ?? 0), changed \(shift.filter { $0 != 0 }.count) of \(runs)")
        XCTAssertTrue(shifts.allSatisfy { $0.style == .short || $0.old == $0.new })
        XCTAssertTrue(shift.allSatisfy { abs($0) <= 8 })     // 5 of 100 points of weight move: 0.05 * 100 * 1.6
    }
}

/// Repeatable numbers for the simulated runs.
private struct Seeded: RandomNumberGenerator {
    var s: UInt64
    mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s }
}
