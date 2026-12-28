import MosFusion
import XCTest
@testable import MosCoachCore

/// Levels, path, single-metric focus and segments. All values are made up.
final class SkillPathTests: XCTestCase {
    private func quality(_ b: Double, _ e: Double, _ r: Double, _ t: Double) -> TurnQuality {
        let json = #"{"balance":\#(b),"edging":\#(e),"rotary":\#(r),"rhythm":\#(t)}"#
        return try! JSONDecoder().decode(TurnQuality.self, from: Data(json.utf8))
    }
    /// A turn of 1.8 s, medium by default.
    private func turn(_ i: Int, _ score: Double = 70, kind: SwingKind = .medium, start: Double? = nil,
                      _ change: (inout TurnMetrics) -> Void = { _ in }) -> TurnMetrics {
        var m = TurnMetrics()
        m.start = start ?? Double(i) * 1.8; m.duration = 1.8; m.isRight = i % 2 == 0; m.reliable = true
        m.maxEdge = 40; m.edgeSimilarity = 80; m.earlyEdging = 60; m.parallelism = 90; m.syncRMS = 8; m.edgeReversal = 5
        m.quality = quality(score, score, score, score)
        m.prediction = try! JSONDecoder().decode(SwingPrediction.self, from: Data(#"{"kind":"\#(kind.rawValue)","confidence":80,"highBand":0}"#.utf8))
        change(&m)
        return m
    }

    // MARK: 16 of 20

    func testSixteenOfTwentyRaisesTheLevelOnce() {
        var t = SkillTraining(level: 4)
        for _ in 1...4 { XCTAssertNil(t.record(false)) }
        for _ in 1...15 { XCTAssertNil(t.record(true)) }
        XCTAssertEqual(t.hitCount, 15)
        XCTAssertEqual(t.level, 4)
        XCTAssertEqual(t.record(true), 4)
        XCTAssertEqual(t.level, 5)
        XCTAssertEqual(t.hits, [])
    }

    func testFifteenOfTwentyIsNotEnoughAndTheWindowMoves() {
        var t = SkillTraining()
        for i in 0..<20 { XCTAssertNil(t.record(i >= 5)) }      // 15 hits
        XCTAssertEqual(t.hits.count, 20)
        XCTAssertEqual(t.record(true), 1, "the oldest miss dropped out")
        // sixteen hits in fewer than twenty turns are not enough yet
        var u = SkillTraining()
        for _ in 0..<19 { XCTAssertNil(u.record(true)) }
        XCTAssertEqual(u.record(true), 1)
    }

    func testTheLastLevelStaysAndLimitsHold() {
        XCTAssertEqual(SkillTraining(level: 0).level, 1)
        var t = SkillTraining(level: 99)
        XCTAssertEqual(t.level, 30)
        for _ in 0..<19 { XCTAssertNil(t.record(true)) }
        XCTAssertEqual(t.record(true), 30)
        XCTAssertEqual(t.level, 30)
    }

    func testOnlyMeasuredTurnsOfTheStyleCount() throws {
        let skill = try XCTUnwrap(Discipline.carving.path.first { $0.skill == .grip })
        var t = SkillTraining(level: 1)
        XCTAssertNil(t.record(turn(0, kind: .short), skill: skill), "another style")
        XCTAssertNil(t.record(turn(0) { $0.reliable = false }, skill: skill))
        XCTAssertNil(t.record(turn(0) { $0.earlyEdging = .nan }, skill: skill))
        XCTAssertEqual(t.hits, [])
        XCTAssertEqual(t.record(turn(0), skill: skill)?.hit, true)
        XCTAssertEqual(t.record(turn(1) { $0.earlyEdging = 5 }, skill: skill)?.hit, false)
        XCTAssertEqual(t.hits, [true, false])
        let copy = try JSONDecoder().decode(SkillTraining.self, from: JSONEncoder().encode(t))
        XCTAssertEqual(copy, t)
    }

    func testEarnedLevelsSurviveAndNeverFall() throws {
        let short = Discipline.short.path
        let grip = try XCTUnwrap(short.first { $0.title == "Creating more grip" })
        // earned with the older app under the older name
        var levels = SkillLevels(["Short Turns.Starting turns with grip": 12])
        XCTAssertEqual(levels.level(grip, average: nil), 12)
        XCTAssertEqual(levels.level(grip, average: 95), 30)
        levels.earn(7, grip)
        XCTAssertEqual(levels.saved, ["Short Turns.Starting turns with grip": 12])
        levels.earn(13, grip)
        XCTAssertEqual(levels.level(grip, average: 25), 13)
        XCTAssertNil(levels.level(short[0], average: 90))
        levels.earn(5, short[0])
        XCTAssertEqual(levels.saved.count, 1, "a drill has no level")
    }

    // MARK: path

    func testThePathFollowsTheCatalog() {
        XCTAssertEqual(Discipline.parallel.path.map(\.title), ["Making your snowplow smaller", "Bringing your skis parallel",
                                                               "Making smoother turns", "Refining your parallel turns"])
        XCTAssertEqual(Discipline.carving.path.map(\.title), Discipline.carving.skills.map(\.rawValue))
        XCTAssertEqual(Discipline.short.path.map(\.title), ["Tightening your turns", "Steering with your legs", "Creating more grip",
                                                            "Keeping your skis in sync", "Rebounding between turns", "Taking on steeper terrain"])
        XCTAssertEqual(Discipline.moguls.path.map(\.title), ["Linking moguls together", "Staying in control", "Absorbing moguls", "Picking a narrow line"])
        XCTAssertEqual(Discipline.powder.path.map(\.title), ["Creating stability", "Floating in deep snow", "Taking the right line"])
        for d in Discipline.allCases {
            let all = d.path + d.extras
            XCTAssertEqual(Set(all.map(\.key)).count, all.count)
            XCTAssertEqual(Set(all.compactMap(\.skill)), Set(d.skills), "no skill gets lost")
        }
    }

    func testACardWithoutAMeasurementHasNoLevel() {
        for card in Discipline.allCases.flatMap(\.path) {
            XCTAssertFalse(card.basis.isEmpty)
            guard !card.measured else { continue }
            XCTAssertNil(card.level(100), card.title)
            XCTAssertNil(card.target(1), card.title)
            XCTAssertNil(card.measurement(turn(0)), card.title)
            XCTAssertNil(card.chart, card.title)
            XCTAssertTrue(card.basis.hasPrefix("Drill without a level."), card.title)
        }
    }

    func testTargetsGetHarderAndLevelsMatchThem() {
        for card in Discipline.allCases.flatMap(\.path) where card.leveled {
            for level in 1...30 {
                let target = card.target(level)!
                XCTAssertTrue(card.reaches(target, level: level))
                XCTAssertEqual(card.level(target), level, card.title)
                if level < 30 { XCTAssertFalse(card.reaches(target, level: level + 1), card.title) }
            }
        }
        let sync = Discipline.short.path[3]
        XCTAssertTrue(sync.lowerIsBetter)
        XCTAssertEqual(sync.level(40), 0)
        XCTAssertNil(sync.level(nil))
        XCTAssertNil(sync.level(.nan))
    }

    func testReportCarriesTheNewReadings() {
        let turns = (0..<4).map { turn($0, kind: .short) { $0.edgeSimilarity = 40 } }
        let segments = SkillSegment.split(turns)
        XCTAssertEqual(segments.count, 1)
        let report = SkillReport(newestFirst: segments, discipline: .short)
        XCTAssertEqual(report.average(Discipline.short.path[3]), 8)
        XCTAssertNil(report.average(Discipline.short.path[0]))
        XCTAssertEqual(report.recommendedCard?.title, "Creating more grip")
        XCTAssertNil(SkillReport(newestFirst: [], discipline: .short).recommendedCard)
    }

    func testTypicalValuesStayWithinOneStyle() {
        let segments = [80, 90, 100, 110, 120].map { SkillSegment(discipline: .carving, iq: $0, metrics: [:]) }
            + [SkillSegment(discipline: .short, iq: 150, metrics: [:])]
        let report = SkillReport(newestFirst: segments, discipline: .carving)
        XCTAssertEqual(report.typical, 100)
        XCTAssertEqual(report.usual, 90...110)
        XCTAssertEqual(report.count, 5)
        let few = SkillReport(newestFirst: segments, discipline: .short)
        XCTAssertNil(few.usual)
        XCTAssertNil(SkillReport(newestFirst: segments, discipline: .powder).typical)
    }

    // MARK: segments

    func testSegmentsNeedThreeTurnsOfOneStyle() {
        XCTAssertEqual(SkillSegment.split([]).count, 0)
        XCTAssertEqual(SkillSegment.split((0..<2).map { turn($0) }).count, 0)
        XCTAssertEqual(SkillSegment.split((0..<3).map { turn($0) }).map(\.turnRange), [0..<3])
        // two short turns in between are too few, but still separate the carved ones
        let mixed = (0..<9).map { turn($0, kind: $0 == 4 || $0 == 5 ? .short : .medium) }
        XCTAssertEqual(SkillSegment.split(mixed).map(\.turnRange), [0..<4, 6..<9])
        let styles = (0..<7).map { turn($0, kind: $0 < 4 ? .medium : .short) }
        XCTAssertEqual(SkillSegment.split(styles).map(\.discipline), [.carving, .short])
        XCTAssertEqual(SkillSegment.split(styles).map(\.turnRange), [0..<4, 4..<7])
    }

    func testAGapOrAnUnreliableTurnEndsASegment() {
        let gap = (0..<6).map { turn($0, start: Double($0) * 1.8 + ($0 < 3 ? 0 : 2.1)) }
        XCTAssertEqual(SkillSegment.split(gap).map(\.turnRange), [0..<3, 3..<6])
        let close = (0..<6).map { turn($0, start: Double($0) * 1.8 + ($0 < 3 ? 0 : 1.9)) }
        XCTAssertEqual(SkillSegment.split(close).map(\.turnRange), [0..<6])
        let bad = (0..<7).map { i in turn(i) { $0.reliable = i != 3 } }
        XCTAssertEqual(SkillSegment.split(bad).map(\.turnRange), [0..<3, 4..<7])
    }

    func testSegmentValues() throws {
        let s = try XCTUnwrap(SkillSegment.split([60, 70, 80].enumerated().map { i, v in turn(i, v) { $0.maxEdge = v / 2 } }).first)
        XCTAssertEqual(s.iq, 112)       // 70 in every part, times 1.6
        XCTAssertEqual(try XCTUnwrap(s.metrics[.angle]), 35, accuracy: 1e-9)
        XCTAssertNil(s.metrics[.absorption], "not measured is not 0")
        XCTAssertNil(s.average(Discipline.moguls.path[2]))
    }

    /// Edging 100, everything else 50: the old carving weights gave 116, the contract gives 104.
    private func edgy(_ kind: SwingKind) -> [TurnMetrics] {
        (0..<3).map { i in turn(i, 50, kind: kind) { $0.quality?.edging = 100 } }
    }

    func testSegmentsUseTheContractOfTheAltoIQ() throws {
        for (kind, contract) in [(SwingKind.medium, ScoreContract.standard), (.gs, .standard), (.drift, .standard), (.short, .short)] {
            let turns = edgy(kind), s = try XCTUnwrap(SkillSegment.split(turns).first)
            XCTAssertEqual(s.iq, contract.value(try XCTUnwrap(turns[0].quality)), kind.rawValue)
            XCTAssertEqual(s.scale, AltoScore.currentVersion + "|" + contract.id)
        }
        for d in Discipline.allCases { XCTAssertLessThanOrEqual(d.contract.edging, 0.30, d.rawValue) }
    }

    func testSegmentsOfOlderRunsKeepTheirValue() throws {
        for version in [nil, "alto-iq.best8.1", "alto-iq.best8.2"] {
            let carving = try XCTUnwrap(SkillSegment.split(edgy(.medium), scoreVersion: version).first)
            XCTAssertEqual(carving.iq, 116)
            XCTAssertEqual(carving.scale, SkillSegment.earlier)
            XCTAssertEqual(SkillSegment.split(edgy(.short), scoreVersion: version).first?.iq, 96)
        }
        XCTAssertEqual(SkillSegment.split(edgy(.medium)).first?.iq, 104)
    }

    /// Same weights in best8.3 and best8.4, but edging and rotary were made differently.
    func testSegmentsOfTheVersionWithTheSlopeBonusStayApart() throws {
        let old = try XCTUnwrap(SkillSegment.split(edgy(.medium), scoreVersion: "alto-iq.best8.3").first)
        let new = try XCTUnwrap(SkillSegment.split(edgy(.medium)).first)
        XCTAssertEqual(old.iq, new.iq, "a stored run keeps its value")
        XCTAssertNotEqual(old.scale, new.scale)
        XCTAssertEqual([new, old].comparable { $0 }.count, 1)
    }

    func testSegmentsOfTwoScalesAreNeverCompared() {
        func part(_ iq: Int, _ d: Discipline = .carving, old: Bool = false) -> SkillSegment {
            SkillSegment(discipline: d, iq: iq, metrics: [.grip: Double(iq)], scale: old ? SkillSegment.earlier : nil)
        }
        let newestFirst = [part(100), part(90), part(150, old: true), part(120, .short, old: true)]
        let report = SkillReport(newestFirst: newestFirst, discipline: .carving)
        XCTAssertEqual(report.best, [.carving: 100, .short: 120], "a style without a new segment keeps its older best")
        XCTAssertEqual(report.leaders, [100, 90])
        XCTAssertEqual(report.averages[.grip], 95)
        XCTAssertEqual(SkillReport(newestFirst: [part(150, old: true)], discipline: .carving).leaders, [150])
        XCTAssertEqual(newestFirst.bestLikeNewest { $0 }?.iq, 100)
    }

    func testTheBestSegmentIsOneOfTheStyleSkiedLast() {
        let list = [80, 95, 95].map { SkillSegment(discipline: .short, iq: $0, metrics: [:]) } + [SkillSegment(discipline: .carving, iq: 140, metrics: [:])]
        XCTAssertEqual(Array(list.enumerated()).bestLikeNewest(\.element)?.offset, 1, "of equal ones the newest")
        XCTAssertNil([SkillSegment]().bestLikeNewest { $0 })
    }

    // MARK: Active Coach with one metric

    func testOneMetricAsFocus() {
        var c = ActiveCoach()
        for i in 1...10 {
            XCTAssertNil(c.target)
            XCTAssertFalse(c.turn(turn(i), focus: .similarity).ping)
        }
        XCTAssertEqual(c.target, 82)
        XCTAssertNil(c.axis)
        XCTAssertEqual(c.focusName, "Edge Similarity")
        XCTAssertEqual(c.targetText, "at least 82 %")
        XCTAssertEqual(c.announcement, "Edge Similarity target, 82 percent.")
        XCTAssertFalse(c.turn(turn(11), focus: .similarity).ping)
        XCTAssertNil(c.announcement)
        for i in 1...10 {
            let r = c.turn(turn(i) { $0.edgeSimilarity = 82 }, focus: .similarity)
            XCTAssertTrue(r.ping)
            XCTAssertEqual(r.raised, i == 10)
        }
        XCTAssertEqual(c.target, 83)
    }

    func testLowerIsBetterForSync() {
        var c = ActiveCoach()
        for i in 1...10 { _ = c.turn(turn(i), focus: .sync) }
        XCTAssertEqual(c.target, 7.5)
        XCTAssertEqual(c.announcement, "Edge Sync target, 7.5 degrees or less.")
        XCTAssertEqual(c.targetText, "at most 7.5°")
        XCTAssertFalse(c.turn(turn(1) { $0.syncRMS = 8 }, focus: .sync).ping)
        for i in 1...10 { XCTAssertEqual(c.turn(turn(i) { $0.syncRMS = 5 }, focus: .sync).raised, i == 10) }
        XCTAssertEqual(c.target, 7.25)
        var easy = ActiveCoach()
        for i in 1...10 { _ = easy.turn(turn(i) { $0.syncRMS = 1 }, focus: .sync) }
        XCTAssertEqual(easy.target, 3, "never asks for more than this")
    }

    /// Level, ski and boots move the target by parts of a point. Whoever reaches what is shown and said has a hit.
    func testTheTargetThatIsShownIsAHit() throws {
        func number(_ text: String?) throws -> Double {
            try XCTUnwrap(XCTUnwrap(text).split(whereSeparator: { !"0123456789.".contains($0) }).compactMap { Double($0) }.last)
        }
        for i in 0...60 {
            let adjustment = -1.5 + Double(i) / 20
            var c = ActiveCoach()
            for _ in 0..<10 { _ = c.turn([60, 75, 82, 88], selected: .balance, adjustment: adjustment) }
            let shown = try number(c.targetText)
            XCTAssertEqual(shown, try number(c.announcement))
            XCTAssertLessThan(shown - (c.target ?? 0), 1)
            XCTAssertTrue(c.turn([shown, 75, 82, 88]).ping, "\(adjustment): \(shown) for \(c.target ?? 0)")
            var d = ActiveCoach()
            for k in 1...10 { _ = d.turn(turn(k) { $0.syncRMS = 5.48 }, focus: .sync, adjustment: adjustment) }
            let degrees = try number(d.targetText)
            XCTAssertLessThan((d.target ?? 0) - degrees, 0.1)
            XCTAssertTrue(d.turn(turn(1) { $0.syncRMS = degrees }, focus: .sync).ping, "\(adjustment): \(degrees) for \(d.target ?? 0)")
        }
    }

    func testAMissingReadingBreaksTheStreakOnly() {
        var c = ActiveCoach()
        for i in 1...4 { _ = c.turn(turn(i), focus: .parallel) }
        _ = c.turn(turn(5) { $0.reliable = false }, focus: .parallel)
        XCTAssertEqual(c.count, 0, "the baseline starts again")
        for i in 1...10 { _ = c.turn(turn(i), focus: .parallel) }
        _ = c.turn(turn(1) { $0.parallelism = 95 }, focus: .parallel)
        XCTAssertEqual(c.streak, 1)
        _ = c.turn(turn(2) { $0.reliable = false }, focus: .parallel)
        XCTAssertEqual(c.streak, 0)
        XCTAssertEqual(c.target, 92)
    }

    func testChangingTheFocusStartsANewBaseline() {
        var c = ActiveCoach()
        for i in 1...10 { _ = c.turn(turn(i), focus: .parallel) }
        _ = c.turn(turn(1), focus: .early)
        XCTAssertNil(c.target)
        XCTAssertEqual(c.count, 1)
        _ = c.turn([70, 60, 70, 70])
        XCTAssertNil(c.metric)
        XCTAssertEqual(c.count, 1)
    }

    /// No incentive for more angle, force, speed or shorter turns.
    func testRiskyMetricsAreNoFocus() {
        for metric in [Metric.angle, .pressure, .duration, .transition, .rotation] {
            XCTAssertFalse(Metric.focusable.contains(metric))
            var c = ActiveCoach()
            for i in 1...12 { XCTAssertFalse(c.turn(turn(i), focus: metric).ping) }
            XCTAssertNil(c.target)
        }
        XCTAssertEqual(Metric.focusGroups.map(\.axis), SkillAxis.allCases)
    }

    // MARK: voice control

    func testQuestionsInEnglishAndStillInGerman() {
        let cases: [(String, Ask?)] = [
            ("How was my symmetry?", .symmetry), ("Did I improve since yesterday?", .improvement), ("How far to my goal?", .remaining),
            ("Active Coach", .edging), ("Music off", .musicOff), ("Stop the music", .musicOff), ("Change the music", .beat),
            ("How much vertical did I ski?", .vertical), ("How many turns today?", .turns), ("How many runs today?", .runs),
            ("How many turns in a row?", .streak), ("How many turns per minute?", .tempo), ("What's my best score?", .best),
            ("How fast was I?", .speed), ("Top speed", .speed), ("How long was my last run?", .duration), ("What was my max edge angle?", .angle),
            // these belong to the other answers
            ("Can you measure my edge angle?", nil), ("How was my last run?", nil), ("Why are you quiet?", nil), ("Next drill", nil), ("How accurate are you?", nil),
            ("Wie viele Schwünge?", .turns), ("Wie viele Abfahrten?", .runs), ("Wie schnell war ich?", .speed), ("Musik aus", .musicOff),
            ("Maximaler Kantenwinkel", .angle), ("Mein Rekord", .best), ("Wie viele Höhenmeter?", .vertical), ("Schwünge pro Minute", .tempo),
        ]
        for (phrase, expected) in cases { XCTAssertEqual(Ask.parse(phrase), expected, phrase) }
    }

    /// Off comes before on, and only whole words count.
    func testOffSwitchesOffAndAQuestionChangesNothing() {
        for phrase in ["Beat aus!", "Stop the beat please", "mach die Musik aus", "Musik ausschalten", "Kannst du bitte die Musik ausmachen", "turn off the music now",
                       "can you stop the music", "mach den Beat aus", "Beat ausmachen", "stop beat now", "no beat", "kein Beat", "stop music", "Stoppe die Musik", "turn the beat off"] {
            XCTAssertEqual(Ask.parse(phrase), .musicOff, phrase)
        }
        for phrase in ["another beat", "start the beat", "play the beat", "give me a beat", "mach einen Beat an", "Beat", "Musik wechseln", "No, change the music"] {
            XCTAssertEqual(Ask.parse(phrase), .beat, phrase)
        }
        for phrase in ["Active Coach off", "stop active coach", "Active Coach beenden", "turn off active coach", "stop training", "Training beenden", "Übung abbrechen", "stop the exercise", "Challenge off"] {
            XCTAssertEqual(Ask.parse(phrase), .trainingOff, phrase)
        }
        for phrase in ["turn on active coach", "start active coach", "Aktiv Edging"] { XCTAssertEqual(Ask.parse(phrase), .edging, phrase) }
        for phrase in ["Heartbeat", "What is Active Coach?", "Why is the music off?", "Don't stop the music", "Mach die Musik nicht aus", "Stop recording", "start off-piste training", "Off piste training", "Coach", "Next drill",
                       "Warum fehlen Daten?", "Does recording work offline?", "Kannst du Tempo und Rhythmus messen?"] {
            XCTAssertNil(Ask.parse(phrase), phrase)
        }
        XCTAssertEqual(CoachQuestion.parse("Warum fehlen Daten?"), .askDataGap)
        XCTAssertEqual(CoachQuestion.parse("Does recording work offline?"), .askOffline)
        XCTAssertEqual(CoachQuestion.parse("Kannst du Tempo und Rhythmus messen?"), .askSpeedVsRhythm)
        XCTAssertEqual(Ask.parse("Wie viele Höhenmeter fehlen mir zum Ziel?"), .remaining)
        // the last answer in line must not switch a mode on either
        for phrase in ["What is the challenge mode?", "Don't start skills training", "Flow mode off", "What does edging mean?"] { XCTAssertEqual(CoachCommand(phrase), .unknown, phrase) }
        XCTAssertEqual(CoachCommand("How was my rhythm?"), .lastRun)
    }

    func testCommandsInEnglish() {
        XCTAssertEqual(CoachCommand("Focus on edge angle"), .focus(.angle))
        XCTAssertEqual(CoachCommand("Focus on symmetry"), .focus(.symmetry))
        XCTAssertEqual(CoachCommand("Focus on transitions"), .focus(.transition))
        XCTAssertEqual(CoachCommand("Flow mode"), .mode(.flow))
        XCTAssertEqual(CoachCommand("Skills training"), .mode(.pro))
        XCTAssertEqual(CoachCommand("How did I do?"), .lastRun)
        XCTAssertEqual(Wake.tail("Hey Coach, how fast was I?"), "how fast was i")
        for yes in ["Yes", "yes, please!", "Okay.", "Ja"] { XCTAssertTrue(Agreement.given(yes), yes) }
        for other in ["No", "yesterday", "okay how fast was I", ""] { XCTAssertFalse(Agreement.given(other), other) }
    }
}
