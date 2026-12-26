import Foundation
import XCTest
@testable import MosCoachCore
@testable import MosFusion

final class CoachTests: XCTestCase {
    func testManualSelectionAndLiftSummary() throws {
        var c = Coach()
        c.selection = .transition
        _ = c.runStarted(t: 0)
        var m = turn { $0.maxEdge = 52 }
        m.transitionMS = 245
        let book = PhraseBook.empty
        let first = try XCTUnwrap(c.turn(m,t: 20))
        XCTAssertTrue(book.text(for: first).contains("245"))
        c.selection = .parallel
        m.aFrame = true
        XCTAssertNil(c.turn(m,t: 30))
        XCTAssertEqual(c.turn(m,t: 40)?.id,"parallel_fix")
        c.selection = .angle
        XCTAssertEqual(c.turn(m,t: 60)?.numbers,[52])
        m.quality = TurnQuality(balance: 65,edging: 95,rotary: 80,rhythm: 90)
        c.selection = .rhythm
        XCTAssertEqual(c.turn(m,t: 80)?.id,"rhythm_ok")
        var other = m
        other.isRight = false
        other.maxEdge = 42
        other.backseat = true
        let cue = try XCTUnwrap(Coach.liftCue(run([m,other])))
        let text = book.text(for: cue)
        XCTAssertTrue(text.contains("links 52 Grad"))
        XCTAssertTrue(text.contains("Rücklage bei Linksschwüngen"))
        XCTAssertTrue(text.contains(ScoreName.title))
        XCTAssertNil(Coach.liftCue(run([])))
    }

    func testIcePriorityAndSpacing() {
        var motion = MotionAnalyzer()
        for i in 0...60 { motion.sample(Double(i)/100, 25, 0x9835, 0x9835) }
        var c = Coach()
        _ = c.runStarted(t: 0)
        let clean = turn { $0.edgeReversal = 2 }
        XCTAssertNil(c.turn(clean, t: 19, motion: motion))
        XCTAssertEqual(c.turn(clean, t: 20, motion: motion)?.id, "ice_clean")
        XCTAssertNil(c.turn(clean, t: 35, motion: motion))
        let chatter = turn { $0.edgeReversal = 12 }
        XCTAssertEqual(c.turn(chatter, t: 40, motion: motion)?.id, "ice_hold")
    }

    private func turn(_ i: Int = 0, _ change: (inout TurnMetrics) -> Void = { _ in }) -> TurnMetrics {
        var m = TurnMetrics()
        m.start = Double(i); m.duration = 1; m.isRight = i % 2 == 0
        m.maxEdge = 40; m.earlyEdging = 75; m.edgeSimilarity = 95; m.parallelism = 95
        m.rollRate = 130; m.gPeak = 1.8; m.forwardMove = true
        change(&m)
        return m
    }
    private func run(_ turns: [TurnMetrics]) -> FinishedRun {
        FinishedRun(summary: RunSummary(turns: turns), turns: turns, jumps: [], track: [])
    }
    /// Coach whose focus was chosen by a first run with the given weakness.
    private func coach(_ weakness: (inout TurnMetrics) -> Void) -> Coach {
        var c = Coach()
        _ = c.runFinished(run((0..<12).map { turn($0, weakness) }))
        _ = c.runStarted(t: 0)
        return c
    }
    private func play(_ c: inout Coach, from t0: Int, count: Int, _ change: (inout TurnMetrics) -> Void) -> [(Int, Cue)] {
        (t0..<(t0 + count)).compactMap { t in c.turn(turn(t, change), t: Double(t)).map { (t, $0) } }
    }

    func testRejectedTurnsAreNeitherJudgedNorLearned() {
        let bad = run((0..<12).map { turn($0) { $0.reliable = false } })
        XCTAssertFalse(bad.summary.measured)
        XCTAssertEqual(bad.summary.turnCount, 12)
        var c = Coach()
        let targets = c.memory.targets, plan = c.memory.plan
        XCTAssertEqual(c.runFinished(bad, battery: [.left: 10]), [Cue("battery", side: .left)])
        XCTAssertEqual(c.findings(bad), [])
        XCTAssertEqual(c.memory.targets, targets)
        XCTAssertEqual(c.memory.plan, plan)
        XCTAssertNil(Coach.liftCue(bad))
        XCTAssertFalse(CoachChat.answer("Wie war mein Kantenwinkel?", runs: [bad.summary], memory: c.memory).contains("0 degrees"))
        for q in ["How good are my edges?", "Am I in the backseat?", "Are my skis parallel?"] {
            XCTAssertTrue(CoachChat.answer(q, runs: [bad.summary], memory: c.memory).contains("isn't good enough"), q)
        }
        _ = c.runStarted(t: 0)
        for t in 20..<60 { XCTAssertNil(c.turn(turn(t) { $0.reliable = false }, t: Double(t))) }

        // one rejected turn does not hide the others
        let mixed = run((0..<12).map { i in turn(i) { if i == 3 { $0.reliable = false; $0.maxEdge = 89 } } })
        XCTAssertTrue(mixed.summary.measured)
        XCTAssertEqual(mixed.summary.maxEdge, 40)

        // both numbers of the summary count the same turns
        var fresh = Coach()
        let steep = run((0..<12).map { i in turn(i) { $0.maxEdge = 50; if i == 3 { $0.reliable = false } } })
        let numbers = fresh.runFinished(steep).first { $0.id.hasPrefix("run_summary") }?.numbers
        XCTAssertEqual(numbers?[1], 11)
        XCTAssertEqual(numbers?[2], 11)

        // a few good turns, or a run with a gap, do not decide focus, targets or findings
        let wedge: (inout TurnMetrics) -> Void = { $0.parallelism = 40; $0.maxEdge = 12; $0.reliable = true; $0.wedge = true; $0.bootTurn = 60 }
        let few = run((0..<12).map { i in turn(i) { wedge(&$0); $0.reliable = i < 3 } })
        var gap = run((0..<12).map { turn($0, wedge) })
        XCTAssertFalse(c.findings(gap).isEmpty)
        gap.summary.hasGap = true
        // one reliable turn is no basis for an answer about the whole run; the session marks such a run with a gap
        var one = run((0..<12).map { i in turn(i) { $0.backseat = true; $0.reliable = i == 0 } })
        one.summary.hasGap = true
        XCTAssertTrue(one.summary.measured)
        for q in ["How good are my edges?", "Am I in the backseat?", "Are my skis parallel?"] {
            XCTAssertTrue(CoachChat.answer(q, runs: [one.summary], memory: c.memory).contains("isn't good enough"), q)
            XCTAssertFalse(CoachChat.answer(q, runs: [mixed.summary], memory: c.memory).contains("isn't good enough"), q)
        }
        for r in [few, gap] {
            XCTAssertTrue(r.summary.measured)
            XCTAssertEqual(c.findings(r), [])
            _ = c.runFinished(r)
            XCTAssertEqual(c.memory.plan, plan)
            XCTAssertEqual(c.memory.targets, targets)
        }

        // the first rated run still sets the targets
        let good = run((0..<12).map { turn($0) })
        let msi = try! XCTUnwrap(good.summary.msi)
        var expected = CoachTargets(msi: msi)
        expected.record(good.turns)
        _ = c.runFinished(good)
        XCTAssertEqual(c.memory.targets, expected)
    }

    func testRecordsAndDrillsSkipRejectedData() {
        var ok = RunSummary(turns: (0..<12).map { turn($0) }), gap = ok
        ok.scoreVersion = nil; ok.moIQ = 101        // a run of an older version
        gap.maxEdge = 80; gap.hasGap = true
        let best = PersonalRecords([ok, gap])
        XCTAssertEqual(best.edge, 40)
        XCTAssertEqual(best.iq, 101)

        func known(_ i: Int, _ change: (inout TurnMetrics) -> Void = { _ in }) -> TurnMetrics {
            turn(i) { $0.reliable = true; $0.quality = TurnQuality(balance: 90, edging: 80, rotary: 80, rhythm: 80); change(&$0) }
        }
        var a = AdaptiveCoachAgent()
        _ = a.start(steep: false, afternoon: false, challenge: false, focus: .rhythm)
        _ = a.observe(known(0))
        XCTAssertEqual(a.observe(known(1) { $0.reliable = false; $0.duration = 5 })?.attempts, 0)
        XCTAssertEqual(a.observe(known(2) { $0.duration = 3 })?.attempts, 0, "nothing to compare with")
        XCTAssertEqual(a.observe(known(5) { $0.duration = 3 })?.hits, 1)
    }

    func testBackseatCueAndCooldown() {
        let back: (inout TurnMetrics) -> Void = { $0.lean = -6; $0.backseat = true; $0.forwardMove = false }
        var c = coach(back)
        XCTAssertEqual(c.focus, .balance)
        let cues = play(&c, from: 1, count: 60, back)
        XCTAssertEqual(cues.map(\.1.id), ["backseat_run", "backseat_run", "backseat_run"])
        XCTAssertEqual(cues.map(\.0), [20, 40, 60])
    }

    /// `forwardMove` only says that the boots slowed down against the skis early in the turn. Without it nobody leans back.
    func testNoBrakingBootIsNoBackseat() {
        let calm: (inout TurnMetrics) -> Void = { $0.lean = 3; $0.forwardMove = false }
        let r = run((0..<12).map { turn($0, calm) })
        XCTAssertEqual(r.summary.backseatShare, 0)
        XCTAssertFalse(Coach().findings(r).contains(Cue("backseat")))

        // the focus of the next runs does not depend on it either
        let moving = run((0..<12).map { turn($0) { $0.lean = 3 } })
        var a = Coach(), b = Coach()
        _ = a.runFinished(r)
        _ = b.runFinished(moving)
        XCTAssertEqual(a.focus, b.focus)

        // while skiing, with balance as the focus
        var c = coach { $0.lean = -6; $0.backseat = true }
        XCTAssertEqual(c.focus, .balance)
        XCTAssertFalse(play(&c, from: 1, count: 60, calm).map(\.1.id).contains("backseat_run"))

        let text = CoachChat.answer("Am I in the backseat?", runs: [r.summary], memory: CoachMemory())
        XCTAssertFalse(text.lowercased().contains("moving forward"), text)
        XCTAssertTrue(text.contains("0%"), text)
    }

    func testRealBackseatIsStillFound() {
        let r = run((0..<12).map { i in turn(i) { if i < 6 { $0.lean = -6; $0.backseat = true } } })
        XCTAssertTrue(Coach().findings(r).contains(Cue("backseat")))
    }

    func testAFrameWaitsForStraightSection() {
        let frame: (inout TurnMetrics) -> Void = { $0.aFrame = true; $0.edgeDifference = 14; $0.edgeSimilarity = 30; $0.parallelism = 50 }
        var c = coach(frame)
        XCTAssertEqual(c.focus, .parallel)
        XCTAssertTrue(play(&c, from: 1, count: 21, frame).isEmpty)
        XCTAssertNil(c.roll(2, t: 22))
        XCTAssertNil(c.roll(20, t: 22.2))
        XCTAssertNil(c.roll(2, t: 22.4))
        XCTAssertEqual(c.roll(1, t: 23)?.id, "aframe_run")
        XCTAssertNil(c.roll(1, t: 24))
    }

    /// The turn after a delay is old, and so is the reason for the hint that waits for a straight section.
    func testALateTurnEndsTheWaitingHint() {
        let frame: (inout TurnMetrics) -> Void = { $0.aFrame = true; $0.edgeDifference = 14; $0.edgeSimilarity = 30; $0.parallelism = 50 }
        for delay in [0.1, 1.5] {
            var c = coach(frame)
            _ = play(&c, from: 1, count: 21, frame)
            let last = turn(21, frame)
            XCTAssertNil(c.turn(last, t: 22, now: last.end + delay))
            XCTAssertNil(c.roll(1, t: 22.1))
            XCTAssertEqual(c.roll(1, t: 23)?.id, delay < 1 ? "aframe_run" : nil)
        }
    }

    func testSlowEdgeFollowsFocus() {
        let slow: (inout TurnMetrics) -> Void = { $0.maxEdge = 16; $0.earlyEdging = 10; $0.rollRate = 40 }
        var c = coach(slow)
        XCTAssertEqual(c.focus, .edges)
        XCTAssertEqual(play(&c, from: 1, count: 25, slow).map(\.1.id), ["slow_edge_run"])
        // the same weakness stays silent when the focus is another one
        var b = coach { $0.lean = -6; $0.backseat = true; $0.forwardMove = false }
        XCTAssertFalse(play(&b, from: 1, count: 40, slow).map(\.1.id).contains("slow_edge_run"))
    }

    func testPraise() {
        var c = Coach()
        _ = c.runStarted(t: 0)
        let cues = play(&c, from: 1, count: 60) { _ in }
        XCTAssertFalse(cues.isEmpty)
        XCTAssertTrue(cues.allSatisfy { ["streak_run", "good_turn_run"].contains($0.1.id) })
        for (a, b) in zip(cues, cues.dropFirst()) { XCTAssertGreaterThanOrEqual(b.0 - a.0, 30) }
    }

    func testLiftAnalysis() {
        var c = Coach()
        let turns = (0..<12).map { i in turn(i) { $0.maxEdge = i % 2 == 0 ? 45 : 35; $0.earlyEdging = 30 } }
        let cues = c.runFinished(run(turns), battery: [.left: 10, .right: 80])
        XCTAssertEqual(cues.first?.id, "run_summary")
        XCTAssertEqual(cues.first?.numbers.prefix(2), [1, 12])
        XCTAssertTrue(cues.contains(Cue("late_edge")))
        XCTAssertTrue(cues.contains(Cue("asym", [10], side: .left)))
        XCTAssertTrue(cues.contains(Cue("battery", side: .left)))
        XCTAssertFalse(c.runFinished(run(turns), battery: [.left: 9]).contains(Cue("battery", side: .left)))

        var w = Coach()
        let wedge = (0..<12).map { i in turn(i) { $0.maxEdge = 15; $0.parallelism = 55; $0.reliable = true; $0.bootTurn = 60; $0.wedge = i % 2 == 0 } }
        XCTAssertTrue(w.runFinished(run(wedge)).contains(Cue("wedge")))
        // boots that turn at a different rate are no wedge, and too few turns are no habit
        for share in [100, 4] {
            let other = (0..<12).map { i in turn(i) { $0.maxEdge = 15; $0.parallelism = 55; $0.reliable = true; $0.bootTurn = 60; $0.wedge = i % share == 1 } }
            XCTAssertFalse(Coach().findings(run(other)).contains(Cue("wedge")))
        }
    }

    /// "Both skis on the same edge" would take the brake from somebody in a wedge, so it needs an A-frame that is sure to be one.
    func testNobodyWhoMayBeInAWedgeIsToldToLeaveIt() {
        let frame: (inout TurnMetrics) -> Void = { $0.aFrame = true; $0.edgeDifference = 14; $0.edgeSimilarity = 30; $0.parallelism = 50 }
        let unclear: (inout TurnMetrics) -> Void = { frame(&$0); $0.apartAtChange = true }
        XCTAssertTrue(Coach().findings(run((0..<12).map { turn($0, frame) })).contains { $0.id == "aframe" })
        XCTAssertFalse(Coach().findings(run((0..<12).map { turn($0, unclear) })).contains { $0.id == "aframe" })
        var c = coach(frame)
        XCTAssertEqual(c.focus, .parallel)
        XCTAssertFalse(play(&c, from: 1, count: 60, unclear).contains { $0.1.id == "aframe_run" })
        XCTAssertNil(c.roll(0, t: 61)); XCTAssertNil(c.roll(0, t: 62))
        // a clear one first, then the wedge: what was planned is dropped
        var d = coach(frame)
        _ = play(&d, from: 1, count: 21, frame)
        XCTAssertNil(d.roll(1, t: 21)); XCTAssertNil(d.roll(1, apart: 20, t: 22)); XCTAssertNil(d.roll(1, apart: 20, t: 23))
        var e = d
        _ = e.turn(turn(22, unclear), t: 23)
        XCTAssertNil(e.roll(1, t: 24)); XCTAssertNil(e.roll(1, t: 25))
        XCTAssertNil(d.roll(1, t: 24)); XCTAssertEqual(d.roll(1, t: 25)?.id, "aframe_run")
    }

    func testTargets() {
        var t = Target(40, step: 2, low: 15, high: 65)
        t.record(hitRate: 0.8); XCTAssertEqual(t.value, 40)
        t.record(hitRate: 0.7); XCTAssertEqual(t.value, 42)
        t.record(hitRate: 0.8); t.record(hitRate: 0.5); t.record(hitRate: 0.8)
        XCTAssertEqual(t.value, 42, "good runs must be consecutive")
        t.record(hitRate: 0.2); XCTAssertEqual(t.value, 41)
        var b = CoachTargets().backseat
        b.record(hitRate: 1); b.record(hitRate: 1)
        XCTAssertEqual(b.value, 2.5, "harder means less tolerance")
        XCTAssertEqual(CoachTargets(msi: 99).edge.value, 25)
        XCTAssertEqual(CoachTargets(msi: 100).edge.value, 35)
        XCTAssertEqual(CoachTargets(msi: 125).edge.value, 35)
        XCTAssertEqual(CoachTargets(msi: 126).edge.value, 45)
    }

    func testFocusPlan() {
        var s = SkiIndex.SubScores(edge: 90, early: 90, similarity: 90, parallel: 90, balance: 20, dynamics: 50, rhythm: 60)
        var p = FocusPlan()
        p.record(hitRate: 0, sub: s)
        XCTAssertEqual(p.focus, .balance)
        for _ in 0..<2 { p.record(hitRate: 0.75, sub: s) }
        XCTAssertEqual(p.focus, .balance)
        p.record(hitRate: 0.75, sub: s)
        XCTAssertNotEqual(p.focus, .balance, "learned after 3 good runs")
        s.edge = 0; s.early = 0
        p = FocusPlan()
        p.record(hitRate: 0, sub: s)
        XCTAssertEqual(p.focus, .edges)
        for _ in 0..<3 { p.record(hitRate: 0, sub: s) }
        XCTAssertEqual(p.focus, .edges)
        p.record(hitRate: 0, sub: s)
        XCTAssertEqual(p.focus, .balance, "stuck for 4 runs")
    }

    func testChatInFocusModeNamesNoScore() {
        var run = RunSummary(turns: (0..<12).map { turn($0) })
        run.scoreVersion = nil; run.moIQ = 104
        XCTAssertTrue(CoachChat.answer("How did I ski today?", runs: [run], memory: CoachMemory()).contains("104"))
        for question in CoachChat.suggestions {
            let text = CoachChat.answer(question, runs: [run], memory: CoachMemory(), hidingScore: true)
            XCTAssertFalse(text.contains("104") || text.contains(ScoreName.title), text)
        }
    }

    func testChatAndMemory() throws {
        XCTAssertTrue(CoachChat.answer("Wie war ich heute?", runs: [], memory: CoachMemory()).contains("No runs yet"))
        let s = RunSummary(turns: (0..<12).map { turn($0) })
        XCTAssertTrue(CoachChat.answer("Wie war ich heute?", runs: [s], memory: CoachMemory()).contains("12 turns"))
        XCTAssertTrue(CoachChat.answer("Wie gut sind meine Kanten?", runs: [s], memory: CoachMemory()).contains("40 degrees"))
        var scored = s
        scored.scoreVersion = nil; scored.moIQ = 104        // a run of an older version
        XCTAssertTrue(CoachChat.answer("How did I ski today?", runs: [scored], memory: CoachMemory()).contains("\(ScoreName.title) 104"))
        let answers = CoachChat.suggestions.map { CoachChat.answer($0, runs: [s], memory: CoachMemory()) }
        XCTAssertEqual(Set(answers).count, CoachChat.suggestions.count, "every suggested question has its own answer")
        XCTAssertEqual(CoachChat.answer("How good are my edges?", runs: [s], memory: CoachMemory()),
                       CoachChat.answer("Wie gut sind meine Kanten?", runs: [s], memory: CoachMemory()))
        var m = CoachMemory()
        m.profile.add(turn())
        XCTAssertEqual(try JSONDecoder().decode(CoachMemory.self, from: JSONEncoder().encode(m)), m)
        XCTAssertEqual(m.profile.short.count, 1)
    }

    func testAWithdrawnTurnLeavesNothingInTheProfile() {
        func turn(_ i: Int) -> TurnMetrics {
            var m = TurnMetrics()
            m.start = Double(i) * 1.5; m.duration = 1.4; m.isRight = i % 2 == 0; m.maxEdge = 40 + Double(i); m.maxEdgeInside = 35; m.reliable = true
            return m
        }
        var coach = Coach(), kept = Coach()
        for i in 0..<8 { _ = coach.turn(turn(i), t: turn(i).end); if i < 6 { _ = kept.turn(turn(i), t: turn(i).end) } }
        XCTAssertNotEqual(coach.memory, kept.memory)
        coach.withdraw(from: turn(6).end)
        XCTAssertEqual(coach.memory, kept.memory)
        coach.withdraw(from: 1000)
        XCTAssertEqual(coach.memory, kept.memory)
    }
}
