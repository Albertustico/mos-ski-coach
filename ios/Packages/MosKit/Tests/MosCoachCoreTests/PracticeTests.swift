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
        XCTAssertNil(new.decline)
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
            XCTAssertNil(r.decline)
            XCTAssertTrue(LiftReview.answer("Why was it lower?", review: r, temperatures: [])!.contains("no comparable"))
        }
        var r = review(120, [80, 60, 80, 80], here)
        r.analyze(valid, prior: review(150, [90, 90, 90, 90], here))
        XCTAssertTrue(r.parts[0].contains("30 points down"))
        XCTAssertEqual(r.decline, "The biggest measured change was edging, from 90 to 60.")
        let vague = ScoreContext(version: "2", discipline: .carving, conditions: nil)
        XCTAssertFalse(vague.comparable(to: vague))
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
            m.isRight = i % 2 == 0; m.maxEdge = 40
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
        XCTAssertEqual(DayComparison(today: [short, new], before: [new])?.discipline, .carving)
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
        log.begin(SpokenTip(text: long, time: now, run: 3, focus: "Early Edging"))
        XCTAssertEqual(log.tips[0].playback, .started)
        XCTAssertFalse(log.tips[0].heard)
        XCTAssertEqual(TipLog(log.tips).tips[0].playback, .interrupted, "the app ended in the middle")
        log.end(completed: true); log.end(completed: false)
        XCTAssertTrue(log.tips[0].heard)
        log.begin(SpokenTip(text: long, time: now))
        XCTAssertEqual(log.tips.count, 1)
        log.end(completed: false)
        XCTAssertTrue(log.tips[0].heard, "it was heard the first time")
        log.begin(SpokenTip(text: "Another sentence for today.", time: now))
        log.begin(SpokenTip(text: "Twenty in a row, very good.", time: now))
        XCTAssertEqual(log.tips.map(\.playback), [.started, .interrupted, .completed])
        log.begin(SpokenTip(text: "Start", time: now))
        XCTAssertEqual(log.tips[0].playback, .interrupted)
        log.end(completed: true)
        XCTAssertEqual(log.tips[0].playback, .interrupted, "the short word was no tip")
        log.begin(SpokenTip(text: "A sentence on the next day.", time: now.addingTimeInterval(172_800)))
        XCTAssertEqual(log.tips.count, 1)
    }

    func testAFailedRecordingStaysOneTip() {
        var log = TipLog()
        for _ in 1...2 { log.begin(SpokenTip(text: "Keep both skis together.", time: Date())) }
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
        log.begin(SpokenTip(text: "Another sentence before it.", time: now))
        log.begin(SpokenTip(text: "The words of a recording for it.", time: now))
        XCTAssertEqual(log.tips.map(\.playback), [.interrupted, .started])
        log.begin(SpokenTip(text: "The words of a recording for it.", time: now))       // the system voice takes over
        log.end(completed: false)
        XCTAssertEqual(log.tips[1].playback, .interrupted)

        // repeated by hand
        log.expect(tip.text, as: tip.id)
        log.begin(SpokenTip(text: tip.text, time: now)); log.end(completed: true)
        XCTAssertTrue(log.tips[1].heard)
        log.expect(tip.text, as: tip.id)
        log.begin(SpokenTip(text: tip.text, time: now)); log.end(completed: false)
        XCTAssertTrue(log.tips[1].heard, "it was heard the first time")
        XCTAssertEqual(log.tips.count, 2)

        log.exclude("GPS accuracy is low.")
        log.begin(SpokenTip(text: "GPS accuracy is low.", time: now))
        log.begin(SpokenTip(text: "Ninety four degrees.", time: now), adds: false)
        XCTAssertEqual(log.tips.count, 2, "a status and the numbers of the monitor are no tips")
    }

    func testTheTipOfAnEarlierRunIsNotTheCurrentOne() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000), good = try summary(9)
        var log = TipLog()
        log.write(try XCTUnwrap(recommendation(good, number: 1, time: start.addingTimeInterval(60))))
        XCTAssertNotNil(log.current(run: 1, since: start))
        XCTAssertNil(log.current(run: 2, since: start), "the next run has begun")
        XCTAssertNil(log.current(run: 1, since: start.addingTimeInterval(600)), "another recording")
        log.begin(SpokenTip(text: "Run two, but only a sentence.", time: start.addingTimeInterval(90), run: 2))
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
