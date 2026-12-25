import Foundation
@testable import MosFusion
import XCTest
@testable import MosCoachCore

/// Streaks, targets, levels and comparisons: findings A16, A19, A26, A27, A29 to A31.
final class PracticeTests: XCTestCase {
    // MARK: a new target starts a new streak (A26)

    func testRaisedTargetStartsANewStreak() {
        var c = ActiveCoach()
        for _ in 1...10 { _ = c.turn([65, 45, 75, 85]) }
        for i in 1...10 { XCTAssertEqual(c.turn([75, 60, 78, 86]).raised, i == 10) }
        XCTAssertEqual(c.target, 48)
        _ = c.turn([75, 60, 78, 86])
        XCTAssertEqual(c.streak, 1, "the ten hits belonged to the old target")
    }

    func testRecalibratedTargetStartsANewStreak() {
        var t = FocusTarget()
        for _ in 1...10 { _ = t.record(39, fixed: nil, limit: 90) }
        for _ in 1...10 { XCTAssertTrue(t.record(50, fixed: nil, limit: 90)) }
        XCTAssertEqual(t.target, 51)
        XCTAssertTrue(t.record(52, fixed: nil, limit: 90))
        XCTAssertEqual(t.streak, 1)
    }

    // MARK: levels (A27)

    func testTheLastLevelIsCompletedOnlyOnce() {
        var t = SkillTraining(level: 30)
        XCTAssertEqual((0..<20).compactMap { _ in t.record(true) }, [30])
        XCTAssertEqual((0..<40).compactMap { _ in t.record(true) }, [])
        XCTAssertEqual(t.level, 30)
    }

    // MARK: comparisons (A29)

    func testNoTrendWithoutTheSameContext() {
        let old = LiftReview(iq: 150, previous: nil, left: nil, right: nil, scores: [90, 90, 90, 90])
        var new = LiftReview(iq: 120, previous: old.iq, left: nil, right: nil, scores: [80, 60, 80, 80])
        new.analyze((0..<6).map { _ in TurnMetrics() }, prior: old)
        XCTAssertFalse(new.parts[0].contains("down"), new.parts[0])
        XCTAssertNil(new.reason)
    }

    // MARK: the chosen skill stays (A19)

    func testTheChosenSkillSurvivesAnotherMode() {
        var s = CoachSettings()
        s.mode = .flow; s.card = .card(.grip, .carving); s.skillLevel = 7
        let back = CoachSettings(stored: s.stored)
        XCTAssertEqual(back.skill, .grip)
        XCTAssertEqual(back.skillLevel, 7)
    }

    func testChangingTheModeKeepsFocusCardLevelAndTheChoiceOfSound() {
        var s = CoachSettings()
        s.card = .card(.grip, .carving); s.skillLevel = 7; s.axis = .rotary; s.metric = .parallel; s.exercise = .tracks
        s.enter(.active)
        XCTAssertTrue(s.liveAudio, "the default of this mode")
        s.liveChoice[.active] = false
        s.enter(.track)
        XCTAssertFalse(s.liveAudio)
        s.enter(.pro)
        XCTAssertTrue(s.liveAudio)
        s.enter(.active)
        XCTAssertFalse(s.liveAudio, "switched off by hand in this mode")
        XCTAssertEqual(s.card?.skill, .grip)
        XCTAssertEqual(s.skillLevel, 7)
        XCTAssertEqual(s.axis, .rotary)
        XCTAssertEqual(s.metric, .parallel)
        XCTAssertEqual(s.exercise, .tracks)
        s.liveChoice[.track] = true
        s.enter(.track)
        XCTAssertFalse(s.liveAudio, "this mode never speaks during a run")
    }

    // MARK: streaks of 5 and 10 (A16)

    private func turn(_ i: Int, start: Double? = nil) -> TurnMetrics {
        var m = TurnMetrics()
        m.start = start ?? Double(i) * 1.8; m.duration = 1.8; m.reliable = true
        return m
    }
    private func scope(run: Int = 1, _ d: Discipline = .carving, _ goal: String = "a", _ version: Int = 0) -> StreakScope {
        StreakScope(run: run, context: d.rawValue, goal: goal, version: version)
    }

    func testExactlyOneRewardAtFiveAndTen() {
        var s = TurnStreak()
        let tones = (0..<12).map { TurnReward.after(streak: s.record(turn($0), hit: true, scope: scope()), sounds: true, speech: true) }
        XCTAssertEqual(tones, (1...12).map { .tone($0 == 5 ? .five : $0 == 10 ? .ten : .hit) })
    }

    func testEveryRewardHasItsOwnToneAndFallsBackToTheHit() {
        let url = URL(fileURLWithPath: "/x")
        let all = Dictionary(uniqueKeysWithValues: RewardTone.allCases.map { ($0.rawValue, url) })
        for tone in RewardTone.allCases {
            XCTAssertEqual(tone.clip(in: all), tone.rawValue)
            XCTAssertEqual(tone.clip(in: ["reward_hit": url]), "reward_hit")
            XCTAssertNil(tone.clip(in: [:]))
        }
    }

    func testRewardsFollowTheSwitches() {
        XCTAssertNil(TurnReward.after(streak: 0, sounds: true, speech: true), "no sound for a miss")
        XCTAssertNil(TurnReward.after(streak: nil, sounds: true, speech: true))
        XCTAssertNil(TurnReward.after(streak: 5, sounds: false, speech: true))
        XCTAssertEqual(TurnReward.after(streak: 10, sounds: true, speech: true), .tone(.ten))
        XCTAssertEqual(TurnReward.after(streak: 20, sounds: true, speech: true), .spoken(20))
        XCTAssertEqual(TurnReward.after(streak: 20, sounds: true, speech: false), .tone(.hit))
    }

    /// Every order of hit, miss and unclear over nine turns, compared with a plain count.
    func testAllSequencesOfNineTurns() {
        for code in 0..<19683 {
            var s = TurnStreak(), rest = code, count = 0
            for i in 0..<9 {
                let hit: Bool? = [true, false, nil][rest % 3]
                rest /= 3
                count = hit == true ? count + 1 : 0
                guard s.record(turn(i), hit: hit, scope: scope()) == count else { return XCTFail("sequence \(code), turn \(i)") }
            }
        }
    }

    func testAnyOtherScopeStartsANewStreak() {
        for other in [scope(run: 2), scope(.short), scope(.carving, "b"), scope(.carving, "a", 1)] {
            var s = TurnStreak()
            for i in 0..<4 { _ = s.record(turn(i), hit: true, scope: scope()) }
            XCTAssertEqual(s.record(turn(4), hit: true, scope: other), 1)
        }
    }

    func testGapInterruptionAndNewClock() {
        func four() -> TurnStreak {
            var s = TurnStreak()
            for i in 0..<4 { _ = s.record(turn(i), hit: true, scope: scope()) }
            return s
        }
        var s = four()
        XCTAssertEqual(s.record(turn(0, start: 7.2 + 0.2), hit: true, scope: scope()), 5, "still connected")
        s = four()
        XCTAssertEqual(s.record(turn(0, start: 7.2 + 1.6), hit: true, scope: scope()), 1, "two short turns were not measured")
        s = four(); s.interrupt()
        XCTAssertEqual(s.record(turn(4), hit: true, scope: scope()), 1)
        s = four(); s.newClock()
        XCTAssertEqual(s.record(turn(0), hit: true, scope: scope()), 1, "the new clock starts earlier")
        var bad = turn(4); bad.reliable = false
        s = four()
        XCTAssertEqual(s.record(bad, hit: true, scope: scope()), 0)
        bad = turn(4); bad.start = .nan
        s = four()
        XCTAssertEqual(s.record(bad, hit: true, scope: scope()), 0)
    }

    func testEveryTurnCountsOnce() {
        var s = TurnStreak()
        for i in 0..<4 { _ = s.record(turn(i), hit: true, scope: scope()) }
        XCTAssertNil(s.record(turn(3), hit: true, scope: scope()))
        XCTAssertNil(s.record(turn(1), hit: false, scope: scope()), "late")
        XCTAssertNil(s.record(turn(3), hit: true, scope: scope(run: 2)), "also not for the next run")
        XCTAssertEqual(s.count, 4)
        s.interrupt()
        XCTAssertNil(s.record(turn(3), hit: true, scope: scope()))
        XCTAssertEqual(s.count, 0)
    }

    // MARK: context of a target (A26)

    func testOneTurnOfAnotherStyleKeepsTheTargetThreeDoNot() {
        var c = TrainingContext()
        func seen(_ s: TurnStyle?...) -> [TrainingContext.Change] { s.map { c.observe($0) } }
        XCTAssertEqual(seen(nil, .long, .short, .long), [.unclear, .same, .unclear, .same])
        XCTAssertEqual(seen(.short, .skidded, .skidded), [.unclear, .unclear, .unclear])
        XCTAssertEqual(c.version, 0)
        XCTAssertEqual(seen(.skidded, .skidded), [.changed, .same])
        XCTAssertEqual(c.version, 1)
        XCTAssertEqual(c.style, .skidded)
    }

    func testMediumTurnsFitTheirNeighbours() {
        var c = TrainingContext()
        XCTAssertEqual([TurnStyle.medium, .long, .medium, .long].map { c.observe($0) }, [.same, .same, .same, .same])
        XCTAssertEqual(c.style, .long)
        XCTAssertEqual([TurnStyle.short, .short, .short].map { c.observe($0) }, [.unclear, .unclear, .changed])
    }

    func testVersionsOfTheTargets() {
        var c = ActiveCoach()
        for _ in 1...10 { _ = c.turn([65, 45, 75, 85]) }
        let first = c.version
        for i in 1...10 { XCTAssertEqual(c.turn([75, 60, 78, 86]).streak, i) }
        XCTAssertNotEqual(c.version, first)
        let second = c.version
        c.restart()
        XCTAssertNil(c.target)
        XCTAssertNotEqual(c.version, second)

        var t = FocusTarget()
        for _ in 1...10 { _ = t.record(39, fixed: nil, limit: 90) }
        let v = t.version
        for _ in 1...9 { _ = t.record(40, fixed: nil, limit: 90) }
        _ = t.record(90, fixed: nil, limit: 90)
        XCTAssertEqual(t.version, v, "one outlier moves nothing")
        XCTAssertEqual(t.streak, 10)
        _ = t.record(60, fixed: 50, limit: 90)
        XCTAssertNotEqual(t.version, v)
        let fixed = t.version
        for _ in 1...30 { _ = t.record(60, fixed: 50, limit: 90) }
        XCTAssertEqual(t.version, fixed, "a fixed target stays")
    }

    func testTheBestPossibleTargetIsNotRaisedAgain() {
        var c = ActiveCoach()
        for _ in 1...10 { _ = c.turn([99, 99, 99, 99]) }
        XCTAssertEqual(c.target, 97)
        for _ in 1...10 { XCTAssertTrue(c.turn([99, 99, 99, 99]).ping) }
        let v = c.version
        for i in 11...25 { let r = c.turn([99, 99, 99, 99]); XCTAssertEqual(r.streak, i); XCTAssertFalse(r.raised) }
        XCTAssertEqual(c.version, v)
    }

    func testLowerIsBetterInTheMonitor() {
        var t = FocusTarget()
        for _ in 1...10 { _ = t.record(8, fixed: nil, limit: 100, lowerIsBetter: true) }
        XCTAssertEqual(t.target, 7)
        XCTAssertTrue(t.record(5, fixed: nil, limit: 100, lowerIsBetter: true))
        XCTAssertFalse(t.record(9, fixed: nil, limit: 100, lowerIsBetter: true))
    }

    func testNoRewardForAngleForceOrPace() {
        for m in [Metric.angle, .pressure, .separation, .duration, .transition, .rotation] { XCTAssertFalse(m.rewardable, m.rawValue) }
        for m in Metric.focusable { XCTAssertTrue(m.rewardable) }
        XCTAssertFalse(PathSkill.card(.angle, .carving).rewardable)
        XCTAssertFalse(PathSkill.card(.force, .carving).rewardable)
        XCTAssertTrue(PathSkill.card(.grip, .carving).rewardable)
        XCTAssertTrue(PathSkill.all.filter { !$0.measured }.allSatisfy { !$0.rewardable })
        XCTAssertTrue(Metric.targets.allSatisfy { $0.rewardable && $0.unit == "%" })
    }

    func testEdgeAngleAndForceAreShownWithoutALevel() {
        for skill in [SkiSkill.angle, .force] {
            let card = PathSkill.card(skill, .carving)
            let report = SkillReport(newestFirst: (0..<5).map { _ in SkillSegment(discipline: .carving, iq: 100, metrics: [skill: 40]) }, discipline: .carving)
            XCTAssertEqual(report.average(card), 40, "the reading stays visible")
            XCTAssertNil(card.level(40)); XCTAssertNil(card.target(1)); XCTAssertFalse(card.reaches(1000, level: 1))
            XCTAssertNil(report.recommendedCard); XCTAssertNil(report.recommended)
            var levels = SkillLevels([card.key: 12])
            XCTAssertNil(levels.earned(card)); XCTAssertNil(levels.estimate(card, report)); XCTAssertNil(levels.next(card, report))
            XCTAssertNil(levels.level(card, average: 40))
            levels.earn(20, card)
            XCTAssertEqual(levels.saved, [card.key: 12], "an old level is kept, not shown")
        }
    }

    func testEvenEdgesDoNotDependOnTheAngle() {
        for angle in [15.0, 65] {
            var t = turn(0); t.maxEdge = angle; t.edgeSimilarity = 90
            XCTAssertTrue(t.evenEdges)
            t.edgeSimilarity = 89.9; XCTAssertFalse(t.evenEdges)
            t.edgeSimilarity = 95; t.reliable = false; XCTAssertFalse(t.evenEdges)
        }
        var c = Consistency(); c.begin(0)
        XCTAssertNil(c.edgeMatch)
        for i in 4...9 { _ = c.tick(Double(i), duration: 1, similarity: i.isMultiple(of: 2) ? 80 : 100) }
        XCTAssertEqual(c.edgeMatch, 90)
        c.begin(50); XCTAssertNil(c.edgeMatch)
    }

    // MARK: earned and estimated levels (A27)

    func testEstimateNeedsSupportAndIsNeverEarned() {
        let grip = PathSkill.card(.grip, .carving)
        func report(_ n: Int) -> SkillReport {
            SkillReport(newestFirst: (0..<5).map { SkillSegment(discipline: .carving, iq: 100, metrics: $0 < n ? [.grip: 60] : [:]) }, discipline: .carving)
        }
        var levels = SkillLevels()
        XCTAssertEqual(report(1).support(grip), 1)
        XCTAssertEqual(report(1).included, 5)
        XCTAssertNil(levels.estimate(grip, report(1)))
        XCTAssertEqual(levels.next(grip, report(1)), 1)
        XCTAssertEqual(levels.estimate(grip, report(3)), grip.level(60))
        XCTAssertNil(levels.earned(grip), "an estimate is not earned")
        levels.earn(4, grip)
        XCTAssertEqual(levels.earned(grip), 4)
        XCTAssertFalse(levels.completed(grip))
        levels.earn(30, grip)
        XCTAssertTrue(levels.completed(grip))
        XCTAssertEqual(levels.next(grip, report(5)), 30)
        var t = SkillTraining(level: 30, finished: levels.completed(grip))
        XCTAssertTrue((0..<40).allSatisfy { _ in t.record(true) == nil })
        XCTAssertEqual(t.hitCount, 20)
        XCTAssertFalse(SkillTraining(level: 5, finished: true).finished)
    }

    func testKeysOfAllCardsAreUnique() {
        XCTAssertEqual(Set(PathSkill.all.map(\.key)).count, PathSkill.all.count)
        for card in PathSkill.all { XCTAssertEqual(PathSkill(key: card.key), card) }
    }

    // MARK: comparable reviews (A29)

    private func review(_ iq: Int, _ scores: [Double], _ context: ScoreContext?) -> LiftReview {
        var r = LiftReview(iq: iq, previous: nil, left: nil, right: nil, scores: scores)
        r.context = context
        return r
    }
    private let valid = (0..<6).map { _ in TurnMetrics() }

    func testTrendOnlyForTheSameStyleVersionAndConditions() {
        let here = ScoreContext(version: "2", discipline: .carving, conditions: "x")
        let others: [ScoreContext?] = [nil, .init(version: "1", discipline: .carving, conditions: "x"),
                                       .init(version: "2", discipline: .moguls, conditions: "x"), .init(version: "2", discipline: .carving, conditions: "y")]
        for other in others {
            var r = review(120, [80, 60, 80, 80], here)
            r.analyze(valid, prior: review(150, [90, 90, 90, 90], other))
            XCTAssertNil(r.previous)
            XCTAssertNil(r.reason)
            XCTAssertTrue(LiftReview.answer("Why was it lower?", review: r, temperatures: [])!.contains("no comparable"))
        }
        var r = review(120, [80, 60, 80, 80], here)
        r.analyze(valid, prior: review(150, [90, 90, 90, 90], here))
        XCTAssertTrue(r.parts[0].contains("30 points down"))
        XCTAssertEqual(r.reason, "The biggest measured change was edging, from 90 to 60.")
        let vague = ScoreContext(version: "2", discipline: .carving, conditions: nil)
        XCTAssertFalse(vague.comparable(to: vague))
    }

    /// The points of the areas come from the weights of the score, up and down.
    func testTheReasonNamesWhatGaveAndTookPoints() {
        func reason(_ iq: Int, _ now: [Double], from before: Int, _ old: [Double], _ contract: String? = "standard.1") -> LiftReview {
            let here = ScoreContext(version: "2", discipline: .carving, conditions: "x", contract: contract)
            var r = review(iq, now, here)
            r.analyze(valid, prior: review(before, old, here))
            return r
        }
        func score(_ q: [Double]) -> Int { ScoreContract.standard.value(TurnQuality(balance: q[0], edging: q[1], rotary: q[2], rhythm: q[3])) }
        let a = [70.0, 70, 70, 70], b = [70.0, 65, 70, 95]
        XCTAssertEqual(reason(score(b), b, from: score(a), a).reason, "Rhythm added 6 points. Edging cost 2 points.")
        XCTAssertEqual(reason(score(a), a, from: score(b), b).reason, "Rhythm cost 6 points. Edging added 2 points.")
        XCTAssertEqual(reason(score(b), b, from: score(a), a).parts[0], "Alto:IQ 116. 4 points up. Rhythm added 6 points. Edging cost 2 points.")
        let c = [71.0, 71, 71, 71]
        XCTAssertEqual(reason(score(c), c, from: score(a), a).reason, "No area changed by more than a point.")
        XCTAssertNil(reason(score(a), a, from: score(a), a).reason)
        XCTAssertEqual(reason(score(a), a, from: score(a), a).parts[0], "Alto:IQ 112. Unchanged.")
        // unknown weights: the largest change, but no points
        XCTAssertEqual(reason(score(b), b, from: score(a), a, nil).reason, "The biggest measured change was rhythm, from 70 to 95.")
        XCTAssertNil(review(100, a, nil).reason)
        // what the reasons say adds up: each part is worth 1.6 times its weight
        let answer = LiftReview.answer("Why was it lower?", review: reason(score(a), a, from: score(b), b), temperatures: [])!
        XCTAssertTrue(answer.contains("Rhythm cost 6 points.") && answer.contains("Railroad Tracks"), "all areas are equal, so the focus stays on edging: \(answer)")
    }

    /// Words, recording, exercise and the idea for the next run are about one thing.
    func testOneRunGetsOneTheme() {
        func run(_ scores: [Double], lag: Int? = nil, gap: Double = 0) -> LiftReview {
            let turns = (0..<8).map { _ -> TurnMetrics in
                var m = TurnMetrics()
                m.duration = 1.8; m.syncMS = lag; m.edgeDifference = gap
                return m
            }
            var r = review(100, scores, nil)
            r.analyze(turns, prior: nil)
            return r
        }
        func clips(_ r: LiftReview) -> [String] {
            var builder = LiftBuilder()
            return builder.build(r, runID: "a", stopped: true, enabled: true).filter { $0.spoken == nil }.map(\.id)
        }
        // the skis change their edges apart and stand apart, but balance is the weakest area
        let balance = run([50, 80, 70, 80], lag: 200, gap: 12)
        XCTAssertEqual(balance.drill, .javelin)
        XCTAssertEqual(LiftBuilder.next(balance), .nextBalance)
        XCTAssertEqual(clips(balance), [])
        let apart = run([80, 80, 60, 80], gap: 12)
        XCTAssertEqual(apart.drill, .outside)
        XCTAssertEqual(LiftBuilder.next(apart), .nextRotary)
        XCTAssertEqual(clips(apart), ["sum_037"])
        XCTAssertTrue(apart.advice!.hasPrefix("Median boot angle difference was 12 degrees."))
        let late = run([80, 80, 60, 80], lag: 200, gap: 12)
        XCTAssertEqual(late.drill, .leapers)
        XCTAssertEqual(LiftBuilder.next(late), .nextSwitch)
        XCTAssertEqual(clips(late), ["sum_034"])
        XCTAssertTrue(late.advice!.hasPrefix("One ski changed its edge 200 milliseconds after the other."))
    }

    private func timed(_ scores: [Double], _ durations: [Double], prior: LiftReview? = nil) -> LiftReview {
        var r = review(140, scores, nil)
        r.analyze(durations.map { var m = TurnMetrics(); m.duration = $0; return m }, prior: prior)
        return r
    }

    /// A day of similar runs: what was just said is not said again.
    func testTheReviewDoesNotRepeatItself() {
        let uneven = (0..<20).map { $0 % 2 == 0 ? 1.8 : 2.6 }
        func spoken(_ r: LiftReview, _ id: String, hiding: Bool = false) -> [Cue] {
            var builder = LiftBuilder()
            return builder.build(r, runID: id, stopped: true, enabled: true, hidingScore: hiding)
        }
        var first = timed([95, 90, 88, 60], uneven)
        XCTAssertFalse(first.strengthRepeats, "nothing to compare with")
        XCTAssertEqual(spoken(first, "a").count, 4)
        XCTAssertEqual(spoken(first, "a").last?.id, "sum_059")
        first.previousScores = [94, 90, 92, 70]
        XCTAssertTrue(first.strengthRepeats)
        for hiding in [false, true] {
            let cues = spoken(first, "a", hiding: hiding)
            XCTAssertFalse(cues.contains { $0.spoken?.contains("strongest") == true })
            XCTAssertEqual(cues[LiftBuilder.tipIndex(first, hidingScore: hiding)].spoken, first.advice)
        }
        XCTAssertTrue(first.parts[1].contains("strongest"), "the screen still shows it")
        first.previousScores = [80, 90, 92, 70]
        XCTAssertFalse(first.strengthRepeats)

        let again = timed([95, 90, 88, 60], uneven, prior: first)
        XCTAssertNotEqual(again.advice, first.advice)
        XCTAssertTrue(spoken(again, "b").allSatisfy { $0.spoken != nil }, "the recording was heard after the run before")
        XCTAssertTrue(spoken(timed([95, 90, 88, 60], uneven, prior: again), "c").contains { $0.id == "sum_059" })

        let good = timed([95, 96, 94, 92], uneven), next = timed([95, 96, 94, 92], uneven, prior: good)
        XCTAssertEqual(good.advice, "All four areas were good. Ski the next run the same way.")
        XCTAssertEqual(next.advice, "All four areas were good. Nothing to change.")
        XCTAssertEqual(timed([95, 96, 94, 92], uneven, prior: next).advice, good.advice)
        XCTAssertNil(timed([95, 96, 94, 92], uneven, prior: again).variant, "the run before had something to correct")
    }

    /// Good areas say nothing about one side that is skied differently.
    func testTwoSidesThatDifferAreNamed() {
        func run(_ left: Double, _ right: Double, _ scores: [Double] = [95, 90, 95, 92], rights: Int = 10, prior: LiftReview? = nil) -> LiftReview {
            var r = review(150, scores, nil)
            let turns = (0..<20).map { i -> TurnMetrics in
                var m = TurnMetrics(); m.isRight = i % 2 == 0 && i/2 < rights; m.maxEdge = m.isRight ? right : left; m.duration = 1.4; return m
            }
            r.analyze(turns, prior: prior)
            return r
        }
        let r = run(29, 48)
        XCTAssertEqual(r.advice, "Your left turns had 29 degrees of edge, your right turns 48. If the slope was even, make both sides feel the same.")
        XCTAssertNil(r.drill)
        XCTAssertEqual(r.tasks(in: .flow), [], "no recording says that nothing has to change")
        XCTAssertEqual(run(29, 48, prior: r).advice, "Your left turns had 29 degrees of edge, your right turns 48. On an even slope, finish both turns the same way.")
        for alike in [run(40, 48), run(8, 12), run(29, 48, rights: 3)] {
            XCTAssertNil(alike.sides)
            XCTAssertEqual(alike.advice, "All four areas were good. Ski the next run the same way.")
        }
        XCTAssertEqual(run(29, 48, [50, 90, 95, 92]).focus, .balance, "an area that is not good comes first")
        XCTAssertFalse(run(29, 48, [50, 90, 95, 92]).advice!.contains("left turns"))
        XCTAssertNil(run(40, 48, prior: r).variant, "the run before had another theme")
    }

    func testAPointNeedsNoReason() {
        func text(_ iq: Int, _ now: [Double]) -> LiftReview {
            var r = LiftReview(iq: iq, previous: 120, left: nil, right: nil, scores: now)
            r.previousScores = [80, 80, 80, 80]
            r.context = ScoreContext(version: AltoScore.currentVersion, discipline: .carving, conditions: "", contract: ScoreContract.standard.id)
            return r
        }
        XCTAssertEqual(text(121, [82, 80, 80, 80]).change, "1 point up.")
        XCTAssertEqual(text(120, [90, 70, 80, 80]).change, "Unchanged. Balance added 5 points. Edging cost 5 points.")
        XCTAssertEqual(text(118, [80, 80, 80, 73]).change, "2 points down. Rhythm cost 2 points.")
        let why = LiftReview.answer("Why was it lower?", review: text(119, [78, 80, 80, 80]), temperatures: [])
        XCTAssertTrue(why?.contains("1 point down. Balance cost 1 point.") == true, "asked for, it is said: \(why ?? "-")")
    }

    func testOnePointIsSingular() {
        var r = LiftReview(iq: 121, previous: nil, left: nil, right: nil, scores: [80, 80, 80, 80])
        r.context = ScoreContext(version: AltoScore.currentVersion, discipline: .carving, conditions: "", contract: ScoreContract.standard.id)
        r.recordBefore = 122
        XCTAssertEqual(r.recordLines().last, "1 point to your best for carving.")
        r.recordBefore = 120
        XCTAssertEqual(r.recordLines().last, "New best for carving, up 1 point.")
    }

    /// 40 of the 100 parts of rhythm are the time of the edge change. Long turns take longer there, and nobody is asked to hurry.
    func testEvenTurnsAreNotAskedForRhythm() {
        let long = timed([95, 96, 94, 70], Array(repeating: 2.4, count: 20))
        XCTAssertNil(long.focus)
        XCTAssertNil(long.drill)
        XCTAssertEqual(long.advice, "Your turns were even and the other areas were good. Ski the next run the same way.")
        XCTAssertEqual(LiftBuilder.next(long), .nextKeep)
        XCTAssertEqual(timed([95, 80, 94, 70], Array(repeating: 2.4, count: 20)).focus, .edging, "the next area that needs work")
        // every second pair of turns is half as long again. The middle distance from the middle turn is 0
        let uneven = timed([95, 96, 94, 70], (0..<33).map { $0 / 2 % 2 == 0 ? 1.3 : 1.95 })
        XCTAssertEqual(uneven.focus, .rhythm)
        XCTAssertEqual(uneven.shortRhythm, false)
        XCTAssertEqual(uneven.advice, "Your turns differed in length by 24 percent. Aim for evenly spaced edge changes.")
        // Active picks its area by the same rule
        func axis(_ durations: [Double], selected: SkillAxis? = nil) -> SkillAxis? {
            var coach = ActiveCoach()
            for d in durations { _ = coach.turn([95, 90, 94, 70], duration: d, selected: selected) }
            return coach.axis
        }
        let even = Array(repeating: 2.4, count: 10)
        XCTAssertEqual(axis(even), .edging)
        XCTAssertEqual(axis(even, selected: .rhythm), .rhythm, "the choice of the rider counts")
        XCTAssertEqual(axis((0..<10).map { $0 % 2 == 0 ? 1.3 : 1.95 }), .rhythm)
    }

    /// Two areas about as low as each other are no reason to change the subject.
    func testAnUnclearOrderKeepsTheFocus() {
        let before = review(140, [70, 80, 90, 90], nil)
        func focus(_ scores: [Double], chosen: SkillAxis? = nil) -> SkillAxis? {
            var r = review(140, scores, nil)
            r.analyze([], prior: before, chosen: chosen)
            return r.focus
        }
        XCTAssertEqual(focus([71, 70, 90, 90]), .balance)
        XCTAssertEqual(focus([73, 70, 90, 90]), .edging, "clearly lower")
        XCTAssertEqual(focus([71, 70, 71, 90], chosen: .rotary), .rotary)
        XCTAssertEqual(focus([71, 70, 80, 90], chosen: .rotary), .edging)
        XCTAssertEqual(focus([85.5, 84, 90, 90]), .edging, "an area that is good needs no work")
        // Active, also after a change of style
        var coach = ActiveCoach()
        for _ in 0..<10 { _ = coach.turn([71, 70, 90, 90], usual: .balance) }
        XCTAssertEqual(coach.axis, .balance)
        coach.restart()
        for _ in 0..<10 { _ = coach.turn([71, 70, 90, 90]) }
        XCTAssertEqual(coach.axis, .balance)
        coach.restart()
        for _ in 0..<10 { _ = coach.turn([75, 70, 90, 90], usual: .balance) }
        XCTAssertEqual(coach.axis, .edging)
    }

    /// The drill promises the length of the turns only. A slow edge change is no miss.
    func testThousandStepsScoresTheLengthOfTheTurnsOnly() throws {
        var m = TurnMetrics()
        m.reliable = true; m.consistency = 100; m.transitionMS = 900
        m.quality = TurnQuality(balance: 80, edging: 80, rotary: 80, rhythm: 60)
        XCTAssertEqual(Exercise.steps.check(m, level: 20), true)
        m.consistency = 50
        XCTAssertEqual(Exercise.steps.check(m, level: 1), false)
        m.consistency = nil
        XCTAssertNil(Exercise.steps.check(m, level: 1))
    }

    func testTheNextRunGetsOneTask() {
        let durations = (0..<20).map { $0 % 2 == 0 ? 1.3 : 1.95 }
        let first = timed([95, 96, 94, 70], durations), again = timed([95, 96, 94, 70], durations, prior: first)
        for mode in [SkiMode.flow, .active, .monitor, .challenge, .beat] {
            XCTAssertEqual(first.tasks(in: mode), [.offer(.steps)])
            XCTAssertEqual(again.tasks(in: mode), [.idea(.nextRhythm), .offer(.steps)], "the exercise only if the recording cannot be played")
        }
        XCTAssertEqual(first.tasks(in: .pro), [.idea(.nextDrill)], "no other exercise in the middle of one")
        XCTAssertEqual(first.tasks(in: .restart), [.idea(.nextRhythm)])
        let good = timed([95, 96, 94, 90], durations)
        XCTAssertEqual(good.tasks(in: .flow), [.idea(.nextKeep)])
        XCTAssertEqual(good.tasks(in: .beat), [.idea(.nextWithoutBeat)])
        XCTAssertEqual(review(100, [], nil).tasks(in: .flow), [])
    }

    func testAGoodRunGetsNoCorrection() {
        let good = review(142, [90, 85, 92, 88], nil)
        XCTAssertNil(good.focus)
        XCTAssertNil(good.drill)
        XCTAssertEqual(good.parts, ["Alto:IQ 142.", "Your strongest area was rotary.", "All four areas were good. Ski the next run the same way."])
        XCTAssertEqual(good.partsWithoutScore, Array(good.parts.dropFirst()))
        XCTAssertEqual(good.advice, good.parts[2])
        XCTAssertEqual(LiftBuilder.next(good), .nextKeep)
        var builder = LiftBuilder()
        XCTAssertEqual(builder.build(good, runID: "a", stopped: true, enabled: true).count, 3)
        XCTAssertFalse(LiftReview.answer("Next drill", review: good, temperatures: [])!.contains("Try"))
        XCTAssertNotNil(review(142, [90, 84.9, 92, 88], nil).drill)
    }

    func testRecordsPerStyleAndVersionAndOnlyOnce() {
        var bests = RunBests()
        func run(_ iq: Int, _ d: Discipline, _ v: String = "1") -> LiftReview {
            var r = review(iq, [], .init(version: v, discipline: d, conditions: nil))
            r.compare(with: &bests)
            return r
        }
        XCTAssertEqual(run(150, .carving).personalBest, false, "the first one is no improvement")
        let moguls = run(120, .moguls)
        XCTAssertNil(moguls.recordBefore)
        XCTAssertEqual(moguls.recordLines(), [])
        XCTAssertEqual(run(125, .moguls).personalBest, true)
        XCTAssertEqual(run(125, .moguls).personalBest, false)
        XCTAssertNil(run(90, .carving, "2").recordBefore)
        XCTAssertTrue(run(130, .carving).recordLines().allSatisfy { $0.contains("carving") })
        var none = review(200, [], nil)
        none.compare(with: &bests)
        XCTAssertNil(none.personalBest)
    }

    func testAnOldSavedReviewStillLoads() throws {
        let old = #"{"iq":120,"previous":110,"scores":[70,80,60,50]}"#
        let r = try JSONDecoder().decode(LiftReview.self, from: Data(old.utf8))
        XCTAssertNil(r.context)
    }

    // MARK: milestones

    private func evidence(_ iq: Int, _ d: Discipline = .carving, day: Int = 0, version: String = "1") -> ScoreEvidence {
        ScoreEvidence(run: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(day)")!, discipline: d, iq: iq, version: version)
    }

    func testOnlyTheReachedMarkOfThatStyle() {
        var m = MilestoneLedger()
        m.record(evidence(119, day: 1))
        _ = m.announce(in: .lift)
        XCTAssertEqual(m.record(evidence(121, day: 2)).map(\.id), ["Carving.120"])
        XCTAssertEqual(m.announce(in: .lift)?.goal, 120)
        XCTAssertEqual(m.record(evidence(85, .moguls, day: 3)).map(\.goal), [80])
    }

    func testAHighFirstScoreIsAnnouncedOnce() {
        var m = MilestoneLedger()
        XCTAssertEqual(m.record(evidence(145)).map(\.goal), [80, 100, 120, 140])
        XCTAssertNil(m.announce(in: .ride))
        XCTAssertNil(m.announce(in: .uncertain))
        XCTAssertEqual(m.announce(in: .stopped)?.goal, 140)
        XCTAssertNil(m.announce(in: .stopped))
    }

    func testNoSecondAwardAfterRestartReplayOrNewVersion() throws {
        var m = MilestoneLedger()
        m.record(evidence(125, day: 1))
        m = try PropertyListDecoder().decode(MilestoneLedger.self, from: PropertyListEncoder().encode(m))
        XCTAssertNil(m.pending, "no old news after a restart")
        XCTAssertEqual(m.unlocked.count, 3)
        XCTAssertEqual(m.record(evidence(150, day: 1)), [], "the same run, scored again")
        XCTAssertEqual(m.record(evidence(126, day: 2, version: "2")), [])
        XCTAssertNil(m.pending)
        m.record(evidence(141, day: 3))
        m.expire()
        XCTAssertNil(m.announce(in: .lift))
        XCTAssertEqual(m.unlocked.last?.goal, 140)
    }

    /// A run of `n` turns through the real scoring of MosFusion.
    private func summary(_ n: Int, _ change: (inout TurnMetrics) -> Void = { _ in }) throws -> RunSummary {
        let turns = try (0..<n).map { i -> TurnMetrics in
            var m = turn(i)
            m.isRight = i % 2 == 0; m.maxEdge = 40; m.transitionMS = 350        // a rhythm of 80
            m.quality = try JSONDecoder().decode(TurnQuality.self, from: Data(#"{"balance":80,"edging":80,"rotary":80,"rhythm":80}"#.utf8))
            m.prediction = try JSONDecoder().decode(SwingPrediction.self, from: Data(#"{"kind":"\#(SwingKind.medium.rawValue)","confidence":90,"highBand":0}"#.utf8))
            change(&m)
            return m
        }
        return RunSummary(turns: turns, config: FusionConfig())
    }

    func testEvidenceComesFromTheBestEightTurns() throws {
        let run = try summary(9)
        let e = try XCTUnwrap(ScoreEvidence(run, id: UUID()))
        XCTAssertEqual(e.iq, 128)
        XCTAssertEqual(e.version, AltoScore.currentVersion)
        XCTAssertEqual(e.discipline, .carving)
        XCTAssertEqual(ScoreContext(run, conditions: "x")?.discipline, .carving)

        XCTAssertNil(ScoreEvidence(try summary(7), id: UUID()), "too few turns")
        XCTAssertNil(ScoreEvidence(try summary(9) { $0.reliable = nil }, id: UUID()))
        XCTAssertNil(ScoreEvidence(try summary(9) { $0.prediction = nil }, id: UUID()), "unknown style")
        XCTAssertNil(ScoreEvidence(try summary(9) { $0.prediction?.chopped = true }, id: UUID()), "moguls or just ruts, nobody knows")
        let bumps = try summary(9) { $0.prediction?.chopped = true }
        XCTAssertEqual(ScoreEvidence(bumps, id: UUID(), chosen: .moguls)?.discipline, .moguls)
        XCTAssertEqual(ScoreEvidence(run, id: UUID(), chosen: .moguls)?.discipline, .carving, "chosen, but an even slope")
        var other = run; other.hasGap = true
        XCTAssertNil(ScoreEvidence(other, id: UUID()))
        other = run; other.interrupted = true
        XCTAssertNil(ScoreEvidence(other, id: UUID()))
        other = run; other.confirmed = false
        XCTAssertNil(ScoreEvidence(other, id: UUID()), "the rider said that it was no ski run")
        other = run; other.score = nil; other.moIQ = 150
        XCTAssertNil(ScoreEvidence(other, id: UUID()), "a mean of the whole run is no evidence")
        other.scoreVersion = nil
        XCTAssertNil(ScoreEvidence(other, id: UUID()), "no award for runs of an older version")
        XCTAssertNil(ScoreContext(other, conditions: "x"))
    }

    // MARK: style of a turn (A05, A07)

    func testStylesTheSensorsCannotTellApartNeedTheRidersChoice() throws {
        var t = TurnMetrics()
        t.reliable = true
        t.quality = try JSONDecoder().decode(TurnQuality.self, from: Data(#"{"balance":80,"edging":80,"rotary":80,"rhythm":80}"#.utf8))
        t.prediction = SwingPrediction(kind: .short, confidence: 90, surface: .soft, surfaceConfidence: 90, grade: 10, highBand: 0)
        t.prediction?.chopped = true
        XCTAssertEqual(Discipline(t), .short)
        XCTAssertEqual(Discipline(t, chosen: .carving), .short)
        XCTAssertEqual(Discipline(t, chosen: .moguls), .moguls)
        XCTAssertEqual(Discipline(t, chosen: .powder), .powder)
        t.prediction?.chopped = false; t.prediction?.surface = .grip
        XCTAssertEqual(Discipline(t, chosen: .moguls), .short)
        XCTAssertEqual(Discipline(t, chosen: .powder), .short)
        t.prediction?.kind = .medium; t.prediction?.styleConfidence = nil
        if t.prediction?.style == .medium {
            XCTAssertNil(Discipline(t))
            XCTAssertNil(Discipline(t, chosen: .parallel))
            XCTAssertEqual(Discipline(t, chosen: .carving), .carving)
            XCTAssertEqual(Discipline(t, chosen: .short), .short)
        }
        t.prediction?.confidence = 60
        XCTAssertNil(Discipline(t))
        XCTAssertNil(Discipline(t, chosen: .moguls))
    }

    func testOnlyScoresOfOneVersionAreCompared() throws {
        let new = try summary(9)
        var old = new; old.scoreVersion = nil; old.score = nil; old.moIQ = 150
        XCTAssertEqual([old, new].comparableScores, [128])
        XCTAssertEqual([old].comparableScores, [150])
        XCTAssertEqual(PersonalRecords([old, new]).iq, 128)
        XCTAssertEqual(DayComparison(today: [new], before: [new, old]), DayComparison(today: [new], before: [new]))
        XCTAssertEqual(DayComparison(today: [new], before: [new])?.now, 128)
        XCTAssertNil(DayComparison(today: [new], before: [old]))
        let short = try summary(9) { $0.prediction?.kind = .short }
        XCTAssertNil(DayComparison(today: [new], before: [short]))
        XCTAssertEqual(DayComparison(today: [short, new], before: [new])?.style, "Carving")
    }

    /// Runs of the version before the weights by style: same terrain, same turns, another scale.
    func testScoresBeforeTheWeightsByStyleStayApart() throws {
        let new = try summary(9) { $0.prediction?.kind = .short; $0.quality?.rotary = 100 }
        XCTAssertEqual(new.altoIQ, 138)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(new)) as? [String: Any])
        var score = try XCTUnwrap(json["score"] as? [String: Any])
        score["version"] = "alto-iq.best8.2"; score["value"] = 150; score["contract"] = nil
        json["score"] = score; json["scoreVersion"] = "alto-iq.best8.2"
        let old = try JSONDecoder().decode(RunSummary.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.altoIQ, 150)
        XCTAssertNotEqual(old.scoreGroup, new.scoreGroup)
        XCTAssertEqual([old, new].comparableScores, [138])
        XCTAssertEqual([old].comparableScores, [150], "nothing disappears before the first new score")
        XCTAssertNil(DayComparison(today: [new], before: [old]))
        XCTAssertNil(ScoreEvidence(old, id: UUID()), "no new milestone from an old scale")
        let a = try XCTUnwrap(ScoreContext(old, conditions: "x")), b = try XCTUnwrap(ScoreContext(new, conditions: "x"))
        XCTAssertFalse(b.comparable(to: a))
        var bests = RunBests()
        bests.record(150, a)
        XCTAssertNil(bests.record(138, b))
        XCTAssertTrue(try XCTUnwrap(old.scoreWeighting).contains("earlier version"))
    }

    func testTheRidersChoiceChangesNoScore() throws {
        let bumps = try summary(9) { $0.prediction?.kind = .short; $0.prediction?.chopped = true; $0.quality?.rotary = 100 }
        XCTAssertNil(ScoreContext(bumps, conditions: "x"))
        let chosen = try XCTUnwrap(ScoreEvidence(bumps, id: UUID(), chosen: .moguls))
        XCTAssertEqual(chosen.discipline, .moguls)
        XCTAssertEqual(chosen.iq, bumps.altoIQ)
    }

    /// Free Ski: a run in turns that are neither clearly short nor clearly long is compared with other runs of that kind.
    func testMediumTurnsAreAStyleOfTheirOwn() throws {
        func medium(_ rotary: Double) throws -> RunSummary {
            try summary(9) { $0.prediction?.styleConfidence = 50; $0.prediction?.cleanConfidence = 90; $0.quality?.rotary = rotary }
        }
        let first = try medium(60), second = try medium(80)
        let a = try XCTUnwrap(ScoreContext(first, conditions: "x")), b = try XCTUnwrap(ScoreContext(second, conditions: "x"))
        XCTAssertNil(a.discipline)
        XCTAssertEqual(a.title, "Medium turns")
        XCTAssertTrue(b.comparable(to: a))
        XCTAssertFalse(b.comparable(to: ScoreContext(first, chosen: .carving, conditions: "x")))
        XCTAssertFalse(b.comparable(to: ScoreContext(try summary(9) { $0.quality?.rotary = 60 }, conditions: "x")), "long turns")
        var bests = RunBests()
        var review = LiftReview(iq: try XCTUnwrap(second.altoIQ), previous: nil, left: nil, right: nil, scores: [])
        review.context = b
        bests.record(try XCTUnwrap(first.altoIQ), a)
        review.compare(with: &bests)
        XCTAssertEqual(review.personalBest, true)
        XCTAssertTrue(review.recordLines().allSatisfy { $0.contains("medium turns") })
        // "20 points up" was said a moment ago
        review = LiftReview(iq: review.iq, previous: first.altoIQ, left: nil, right: nil, scores: [])
        review.context = b; review.recordBefore = first.altoIQ
        XCTAssertEqual(review.recordLines(), ["New best for medium turns."])
        XCTAssertEqual(DayComparison(today: [second], before: [first])?.style, "Medium turns")
        // what an earlier build has saved is still read
        let old = Data(#"{"version":"v","discipline":"Carving","conditions":"x"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(ScoreContext.self, from: old), ScoreContext(version: "v", discipline: .carving, conditions: "x"))
        XCTAssertEqual(try JSONDecoder().decode(ScoreContext.self, from: JSONEncoder().encode(a)), a)
    }

    func testADeletedRunIsNoRecordAnyMore() throws {
        func medium(_ rotary: Double) throws -> RunSummary {
            try summary(9) { $0.prediction?.styleConfidence = 50; $0.prediction?.cleanConfidence = 90; $0.quality?.rotary = rotary }
        }
        let low = try medium(60), high = try medium(80), other = try summary(9) { $0.quality?.rotary = 60 }
        let c = try XCTUnwrap(ScoreContext(low, conditions: nil)), long = try XCTUnwrap(ScoreContext(other, conditions: nil))
        var bests = RunBests()
        for (s, context) in [(low, c), (high, c), (other, long)] { bests.record(try XCTUnwrap(s.altoIQ), context) }
        var lower = bests
        lower.release(low, remaining: [high, other])
        XCTAssertEqual(lower, bests, "it held no record")
        bests.release(high, remaining: [low, other])
        XCTAssertEqual(bests[c], low.altoIQ)
        bests.release(low, remaining: [other])
        XCTAssertNil(bests[c])
        XCTAssertEqual(bests[long], other.altoIQ)
    }

    /// Medium turns count as short for a rider who trains short ones, but they are weighed like long ones.
    func testScoresWithOtherWeightsShareNoBestValue() throws {
        let short = try summary(9) { $0.prediction?.kind = .short; $0.quality?.rotary = 60 }
        let medium = try summary(9) { $0.prediction?.styleConfidence = 50; $0.prediction?.cleanConfidence = 90; $0.quality?.rotary = 60 }
        XCTAssertEqual(medium.score?.style, .medium)
        let a = try XCTUnwrap(ScoreContext(short, chosen: .short, conditions: "x")), b = try XCTUnwrap(ScoreContext(medium, chosen: .short, conditions: "x"))
        XCTAssertEqual([a.discipline, b.discipline], [.short, .short])
        XCTAssertNotEqual(short.altoIQ, medium.altoIQ, "the same turns, other weights")
        XCTAssertFalse(a.comparable(to: b))
        var bests = RunBests()
        XCTAssertNil(bests.record(120, b))
        XCTAssertNil(bests.record(118, a), "no 2 points below a value of another scale")
        XCTAssertEqual(bests.record(119, a), 118)
        // a best score that an earlier build saved under style and version is still found
        XCTAssertEqual(bests[ScoreContext(version: a.version, discipline: .short, conditions: nil)], 119)
    }

    func testTheWeightingIsExplained() throws {
        let long = try XCTUnwrap(try summary(9).scoreWeighting), short = try XCTUnwrap(try summary(9) { $0.prediction?.kind = .short }.scoreWeighting)
        XCTAssertTrue(long.hasPrefix("Long turns: Balance 30%, Edging 30%, Rotary 25%, Rhythm 15%. These are the standard weights."))
        XCTAssertTrue(short.hasPrefix("Short turns: Balance 30%, Edging 25%, Rotary 30%, Rhythm 15%. In short turns"))
        XCTAssertTrue(short.contains("not tested on snow"))
        XCTAssertNil(try summary(7).scoreWeighting)
    }

    func testTheSpokenBestIsOfTheStyleSkiedLast() throws {
        let long = try summary(9), short = try summary(9) { $0.prediction?.kind = .short; $0.quality?.rotary = 60 }
        XCTAssertEqual([long, short].bestScoreSentence, "Best Alto:IQ in short turns, 118.")
        XCTAssertEqual([short, long].bestScoreSentence, "Best Alto:IQ in long turns, 128.")
        XCTAssertEqual(PersonalRecords([long, short]).iq, 118)
        XCTAssertNil([try summary(7)].bestScoreSentence)
        var old = long; old.scoreVersion = nil; old.score = nil; old.moIQ = 150
        XCTAssertEqual([old].bestScoreSentence, "Best Alto:IQ, 150.")
        XCTAssertEqual([old, long].bestScoreSentence, "Best Alto:IQ in long turns, 128.")
    }

    func testTrophiesNeedAValidScoreAndStay() throws {
        func clubs(_ runs: [RunSummary], _ earned: Set<String> = []) -> [Int] {
            Trophy.wall(runs: runs, earned: earned, even: 0, chain: 0, vertical: 0, early: false, conditions: 0)
                .filter { $0.unlocked }.map(\.goal)
        }
        let long = try summary(9), short = try summary(9) { $0.prediction?.kind = .short; $0.quality?.rotary = 60 }
        XCTAssertEqual(clubs([long]), [100, 110, 120])
        XCTAssertEqual(clubs([long, short]), [100, 110, 120], "each run stands for itself, the last style takes nothing away")
        XCTAssertEqual(clubs([short]), [100, 110])
        // not from an older way of computing it, a run without eight turns, one with a gap or an interrupted one
        var old = long; old.scoreVersion = nil; old.score = nil; old.moIQ = 150
        var gap = long; gap.hasGap = true
        var cut = long; cut.interrupted = true
        for run in [old, gap, cut, try summary(7)] { XCTAssertEqual(clubs([run]), []) }
        // what was earned stays
        XCTAssertEqual(clubs([short], ["Ski:IQ 140 Club", "Peak Angle 60"]), [100, 110, 120, 130, 140])
        let open = try XCTUnwrap(Trophy.wall(runs: [long, short], earned: [], even: 0, chain: 0, vertical: 0, early: false, conditions: 0).first { $0.goal == 130 })
        XCTAssertEqual(open.value, 118, "progress is the best of the style skied last")
    }

    func testBestAndMostRecentAreOfOneStyle() throws {
        let long = try summary(9), short = try summary(9) { $0.prediction?.kind = .short; $0.quality?.rotary = 60 }
        XCTAssertEqual(short.altoIQ, 118)
        let text = CoachChat.answer("How did I ski today?", runs: [long, short], memory: CoachMemory())
        XCTAssertTrue(text.contains("Best Alto:IQ 118, most recent 118"), text)
    }

    func testTheExportCarriesTheNumberTheAppShows() throws {
        XCTAssertEqual(try summary(9).known()["altoIQ"], .int(128))
        XCTAssertEqual(try summary(7).known()["altoIQ"], .null)
    }

    // MARK: tips (A30)

    func testATipIsOnlyHeardWhenItWasPlayedToTheEnd() {
        let now = Date(timeIntervalSince1970: 1_700_000_000), long = "Roll both boots onto the edge."
        var log = TipLog()
        log.begin(SpokenTip(text: long, time: now, run: 3, focus: "Early Edging"), advice: true)
        XCTAssertEqual(log.tips[0].playback, .started)
        XCTAssertFalse(log.tips[0].heard)
        XCTAssertEqual(TipLog(log.tips).tips[0].playback, .interrupted, "the app ended in the middle")
        log.end(completed: true); log.end(completed: false)
        XCTAssertTrue(log.tips[0].heard)
        log.begin(SpokenTip(text: long, time: now), advice: true)
        XCTAssertEqual(log.tips.count, 1)
        log.end(completed: false)
        XCTAssertTrue(log.tips[0].heard, "it was heard the first time")
        log.begin(SpokenTip(text: "Another sentence for today.", time: now), advice: true)
        log.begin(SpokenTip(text: "Twenty in a row, very good.", time: now), advice: true)
        XCTAssertEqual(log.tips.map(\.playback), [.started, .interrupted, .completed])
        log.begin(SpokenTip(text: "Start", time: now), advice: false)
        XCTAssertEqual(log.tips[0].playback, .interrupted)
        log.end(completed: true)
        XCTAssertEqual(log.tips[0].playback, .interrupted, "the short word was no tip")
        log.begin(SpokenTip(text: "A sentence on the next day.", time: now.addingTimeInterval(172_800)), advice: true)
        XCTAssertEqual(log.tips.count, 1)
    }

    func testAFailedRecordingStaysOneTip() {
        var log = TipLog()
        for _ in 1...2 { log.begin(SpokenTip(text: "Keep both skis together.", time: Date()), advice: true) }
        log.end(completed: true)
        XCTAssertEqual(log.tips.map(\.playback), [.completed])
    }

    func testTipsOfAnOlderVersionClaimNothing() throws {
        let old = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","text":"Keep both skis together.","time":0}]"#
        XCTAssertNil(try JSONDecoder().decode([SpokenTip].self, from: Data(old.utf8))[0].playback)
    }

    // MARK: written recommendations (N02) and what the rider asks to hear (N01)

    private func recommendation(_ run: RunSummary, id: UUID = UUID(), number: Int = 1, time: Date) throws -> SpokenTip? {
        let q = try XCTUnwrap(run.scoredQuality ?? TurnQuality(balance: 60, edging: 80, rotary: 80, rhythm: 80))
        let review = LiftReview(iq: run.altoIQ ?? 100, previous: nil, left: 40, right: 40, scores: q.axes)
        return SpokenTip.recommendation(review, for: run, id: id, number: number, focus: nil, time: time)
    }

    func testARecommendationIsWrittenWithoutAnySound() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000), run = UUID(), good = try summary(9)
        var log = TipLog()
        let tip = try XCTUnwrap(recommendation(good, id: run, time: now))
        log.write(tip); log.write(try XCTUnwrap(recommendation(good, id: run, time: now.addingTimeInterval(5))))
        XCTAssertEqual(log.tips.count, 1, "one for each run")
        XCTAssertNil(log.tips[0].playback)
        XCTAssertFalse(log.tips[0].heard, "written is not heard")
        XCTAssertEqual(TipLog(try JSONDecoder().decode([SpokenTip].self, from: JSONEncoder().encode(log.tips))).tips, log.tips)

        for bad in [try summary(7), try summary(9) { $0.reliable = nil }] { XCTAssertNil(try recommendation(bad, time: now)) }
        for change: (inout RunSummary) -> Void in [{ $0.hasGap = true }, { $0.interrupted = true }, { $0.confirmed = false }] {
            var other = good; change(&other)
            XCTAssertNil(try recommendation(other, time: now))
        }
        log.write(try XCTUnwrap(recommendation(good, time: now.addingTimeInterval(172_800))))
        XCTAssertEqual(log.tips.count, 1, "only today")
    }

    func testPlayingARecommendationAddsNoSecondTip() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000), good = try summary(9)
        var log = TipLog()
        let tip = try XCTUnwrap(recommendation(good, time: now))
        log.write(tip)
        log.expect("The words of a recording for it.", as: tip.id)
        log.begin(SpokenTip(text: "Another sentence before it.", time: now), advice: true)
        log.begin(SpokenTip(text: "The words of a recording for it.", time: now), advice: true)
        XCTAssertEqual(log.tips.map(\.playback), [.interrupted, .started])
        log.begin(SpokenTip(text: "The words of a recording for it.", time: now), advice: true)       // the system voice takes over
        log.end(completed: false)
        XCTAssertEqual(log.tips[1].playback, .interrupted)

        // repeated by hand
        log.expect(tip.text, as: tip.id)
        log.begin(SpokenTip(text: tip.text, time: now), advice: true); log.end(completed: true)
        XCTAssertTrue(log.tips[1].heard)
        log.expect(tip.text, as: tip.id)
        log.begin(SpokenTip(text: tip.text, time: now), advice: true); log.end(completed: false)
        XCTAssertTrue(log.tips[1].heard, "it was heard the first time")
        XCTAssertEqual(log.tips.count, 2)

        log.begin(SpokenTip(text: "GPS accuracy is low, and other sentences that are no advice.", time: now), advice: false)
        XCTAssertEqual(log.tips.count, 2)
    }

    func testTheTipOfAnEarlierRunIsNotTheCurrentOne() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000), good = try summary(9)
        var log = TipLog()
        log.write(try XCTUnwrap(recommendation(good, number: 1, time: start.addingTimeInterval(60))))
        XCTAssertNotNil(log.current(run: 1, since: start))
        XCTAssertNil(log.current(run: 2, since: start), "the next run has begun")
        XCTAssertNil(log.current(run: 1, since: start.addingTimeInterval(600)), "another recording")
        log.begin(SpokenTip(text: "Run two, but only a sentence.", time: start.addingTimeInterval(90), run: 2), advice: true)
        XCTAssertNil(log.current(run: 2, since: start))
    }

    func testARequestIsOnlyAnsweredWhenItIsSafeAndWanted() {
        let rest = SpokenRequest(recording: true, phase: .stopped, byTap: false, muted: false, silentMode: false, liftOnly: false, listening: false)
        func refusal(_ change: (inout SpokenRequest) -> Void) -> SpokenRequest.Refusal? { var r = rest; change(&r); return r.refusal }
        XCTAssertNil(rest.refusal)
        XCTAssertNil(refusal { $0.phase = .lift })
        for tap in [false, true] {
            XCTAssertEqual(refusal { $0.byTap = tap; $0.phase = .ride }, .moving)
            XCTAssertEqual(refusal { $0.byTap = tap; $0.phase = .uncertain }, .moving, "unknown movement")
            XCTAssertEqual(refusal { $0.byTap = tap; $0.muted = true }, .muted)
            XCTAssertEqual(refusal { $0.byTap = tap; $0.silentMode = true }, .silentMode)
            XCTAssertEqual(refusal { $0.byTap = tap; $0.listening = true }, .listening)
            XCTAssertEqual(refusal { $0.byTap = tap; $0.liftOnly = true }, .liftOnly)
        }
        XCTAssertNil(refusal { $0.liftOnly = true; $0.phase = .lift })
        XCTAssertEqual(refusal { $0.recording = false }, .notRecording, "Siri does not know whether the rider moves")
        XCTAssertNil(refusal { $0.recording = false; $0.byTap = true; $0.phase = .uncertain })
        XCTAssertEqual(refusal { $0.recording = false; $0.byTap = true; $0.muted = true }, .muted)
    }

    func testTheAnswerForSiriIsTheScoreOfTheLastRun() throws {
        let good = try summary(9), score = LastRunScore(run: 2, summary: good)
        XCTAssertEqual(LastRunScore.sentence(score, run: 2), "Alto:IQ 128 for your last run.")
        XCTAssertFalse(LastRunScore.sentence(score, run: 3).contains("128"), "a newer run has begun")
        XCTAssertFalse(LastRunScore.sentence(nil, run: 0).contains { $0.isNumber })
        XCTAssertEqual(LastRunScore.sentence(LastRunScore(run: 1, summary: try summary(7)), run: 1), "No Alto:IQ for your last run.")
        var gap = good; gap.hasGap = true
        XCTAssertNil(LastRunScore(run: 1, summary: gap).iq)
    }

    // MARK: one score for everything (A32), and streak and level are independent (A16)

    /// The mean of all turns and the older index differ from the best eight, so a wrong source would show.
    func testRecordMarkDebriefAndSiriReadTheSameScore() throws {
        var run = try summary(12) { m in
            if m.start < 6 { m.quality = TurnQuality(balance: 40, edging: 40, rotary: 40, rhythm: 40) }
        }
        run.msi = 33; run.moIQ = 44; run.maxEdge = 40
        let iq = try XCTUnwrap(run.altoIQ)
        XCTAssertEqual(iq, 128)
        XCTAssertNotEqual(run.quality?.iq, iq)
        XCTAssertEqual([run].comparableScores, [iq], "crew, trophies and history")
        XCTAssertEqual(PersonalRecords([run]).iq, iq)
        XCTAssertEqual(ScoreEvidence(run, id: UUID())?.iq, iq)
        XCTAssertEqual(DayComparison(today: [run], before: [run])?.now, iq)
        XCTAssertTrue(CoachCommand.report(run).contains("Alto:IQ \(iq),"))
        XCTAssertTrue(LastRunScore.sentence(LastRunScore(run: 1, summary: run), run: 1).contains("\(iq)"))
        XCTAssertEqual(try run.known()["altoIQ"], .int(iq))
    }

    func testAGapEndsTheStreakButNotTheWindowOfTheLevel() throws {
        var streak = TurnStreak(), training = SkillTraining(level: 1, finished: false)
        let card = PathSkill.card(.grip, .carving)
        var rewards = [TurnReward](), earned = 0, order = TurnOrder()
        let medium = try JSONDecoder().decode(SwingPrediction.self, from: Data(#"{"kind":"\#(SwingKind.medium.rawValue)","confidence":90,"highBand":0}"#.utf8))
        for i in 0..<20 {
            var m = turn(i, start: Double(i) * 1.8 + (i >= 8 ? 30 : 0))
            m.isRight = i % 2 == 0; m.maxEdge = 40; m.maxEdgeInside = 40; m.parallelism = 100; m.edgeSimilarity = 100; m.earlyEdging = 100
            m.quality = TurnQuality(balance: 100, edging: 100, rotary: 100, rhythm: 100)
            m.prediction = medium
            for _ in 0..<2 where order.admit(m) {       // delivered twice
                let result = try XCTUnwrap(training.record(m, skill: card))
                XCTAssertTrue(result.hit)
                if result.earned != nil { earned += 1 }
                if let reward = TurnReward.after(streak: streak.record(m, hit: true, scope: scope()), sounds: true, speech: true) { rewards.append(reward) }
            }
        }
        XCTAssertEqual(rewards.filter { $0 == .tone(.five) }.count, 2, "once before and once after the gap")
        XCTAssertEqual(rewards.filter { $0 == .tone(.ten) }.count, 1, "8 before the gap and 12 after it")
        XCTAssertEqual(rewards.count, 20)
        XCTAssertEqual(earned, 1, "the 20 turns of the level go on over the gap")
        var late = turn(3); late.isRight = false
        XCTAssertFalse(order.admit(late))
    }
}
