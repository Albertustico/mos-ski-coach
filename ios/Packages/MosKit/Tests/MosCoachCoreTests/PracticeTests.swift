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
        XCTAssertEqual(s.record(turn(0, start: 7.2 + 1.9), hit: true, scope: scope()), 5, "still connected")
        s = four()
        XCTAssertEqual(s.record(turn(0, start: 7.2 + 2.1), hit: true, scope: scope()), 1)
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
}
