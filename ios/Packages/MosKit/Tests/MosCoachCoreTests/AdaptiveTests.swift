import XCTest
import Foundation
@testable import MosFusion
@testable import MosCoachCore

final class AdaptiveTests: XCTestCase {
    private func sample(_ i: Int, steep: Bool, rear: Bool) -> TurnMetrics {
        var m = TurnMetrics()
        m.start = Double(i) * 1.4
        m.isRight = i.isMultiple(of: 2)
        m.maxEdge = steep && m.isRight ? 25 : 45
        m.duration = 1.4
        m.parallelism = 95
        m.edgeSimilarity = 95
        m.engagementMS = -80
        m.backseat = rear
        m.reliable = true
        m.wedge = false; m.drift = false
        m.quality = TurnQuality(balance: rear ? 60 : 90, edging: 80, rotary: 80, rhythm: 80)
        m.prediction = SwingPrediction(kind: .medium,confidence: 81,grade: steep ? 24 : 10,highBand: 0.1)
        return m
    }
    private let day = Date(timeIntervalSince1970: 1_790_000_000)
    private func mark(_ n: Int, id: UUID? = UUID()) -> RunMark {
        RunMark(id: id, start: day.addingTimeInterval(Double(n) * 600), end: day.addingTimeInterval(Double(n) * 600 + 60))
    }
    private func summary(_ turns: [TurnMetrics]) -> RunSummary {
        var s = RunSummary(turns: turns)
        s.start = turns.map(\.start).min() ?? 0; s.end = turns.map(\.end).max() ?? 0
        return s
    }
    private func profile(_ turns: [TurnMetrics]) -> RiderProfile {
        var p = RiderProfile()
        p.learn(turns, of: summary(turns), mark: mark(0), afternoon: false)
        return p
    }
    private func good(_ n: Int = 8) -> [TurnMetrics] { (0..<n).map { sample($0,steep: false,rear: false) } }

    func testContextLearningAndReload() throws {
        var a = AdaptiveCoachAgent()
        let steep = (0..<32).map { sample($0,steep: true,rear: false) }, flat = (0..<32).map { sample($0,steep: false,rear: true) }
        a.learn(steep,of: summary(steep),mark: mark(0),afternoon: false)
        a.learn(flat,of: summary(flat),mark: mark(1),afternoon: true)
        let data = try a.profile.encoded()
        XCTAssertTrue(data.starts(with: Data("bplist".utf8)))
        let profile = try RiderProfile.decode(data)
        XCTAssertEqual(profile.runs,2)
        var b = AdaptiveCoachAgent(profile: profile)
        XCTAssertEqual(b.start(steep: true,afternoon: false,challenge: false,focus: .automatic).drill,.symmetry)
        XCTAssertEqual(b.start(steep: false,afternoon: true,challenge: false,focus: .automatic).drill,.center)
        XCTAssertThrowsError(try RiderProfile.decode(Data([0])))
    }
    func testLateEngagementAndImmediateDrillResult() throws {
        var a = AdaptiveCoachAgent()
        let late = (0..<16).map { i -> TurnMetrics in
            var m = sample(i,steep: false,rear: false)
            m.engagementMS = 150
            return m
        }
        a.learn(late,of: summary(late),mark: mark(0),afternoon: false)
        let d = a.start(steep: false,afternoon: false,challenge: false,focus: .automatic)
        XCTAssertEqual(d.drill,.early)
        for i in 0..<9 {
            let p = try XCTUnwrap(a.observe(sample(i,steep: false,rear: false)))
            XCTAssertEqual(p.complete,i >= 7)
            XCTAssertEqual(p.hits,min(8,i+1))
        }
    }

    // MARK: what may be learned (N11)

    func testNothingIsComparedAcrossARejectedTurnOrAGap() {
        XCTAssertEqual(profile(good()).count(.rhythm), 7)
        XCTAssertEqual(profile(good()).count(.symmetry), 7)
        var turns = good(9)
        turns[4].reliable = false
        XCTAssertEqual(profile(turns).count(.center), 8)
        XCTAssertEqual(profile(turns).count(.rhythm), 6, "neither the rejected turn nor the one after it")
        XCTAssertEqual(profile(turns).count(.symmetry), 6)
        var gap = good()
        for i in 4..<8 { gap[i].start += 3 }
        XCTAssertEqual(profile(gap).count(.rhythm), 6)
        var sameSide = good()
        sameSide[4].isRight.toggle()
        XCTAssertEqual(profile(sameSide).count(.symmetry), 5, "the other side is only the turn right before")
    }

    func testAnUnknownValueIsNoSuccessAndNoFailure() {
        func without(_ change: (inout TurnMetrics) -> Void) -> RiderProfile {
            profile(good().map { var m = $0; change(&m); return m })
        }
        let legacy = without { $0.reliable = nil }
        XCTAssertEqual(legacy.runs, 0)
        for d in Drill.allCases { XCTAssertEqual(legacy.risk(d,steep: false,afternoon: false), 0.4, accuracy: 1e-9) }
        XCTAssertEqual(without { $0.quality = nil }.runs, 0)
        let wedge = without { $0.wedge = nil }
        XCTAssertEqual(wedge.count(.parallel), 0)
        XCTAssertEqual(wedge.count(.center), 8, "another drill has its own evidence")
        let engagement = without { $0.engagementMS = nil; $0.earlyEdging = 100 }
        XCTAssertEqual(engagement.count(.early), 0, "early edging is another measurement")
        XCTAssertEqual(without { $0.quality?.balance = .nan }.count(.center), 0)
        XCTAssertEqual(without { $0.start = .nan }.runs, 0)

        var a = AdaptiveCoachAgent()
        _ = a.start(steep: false,afternoon: false,challenge: true,focus: .automatic)
        for var m in good() { m.drift = nil; _ = a.observe(m) }
        XCTAssertEqual(a.progress?.attempts, 0)
    }

    func testEveryTurnAndEveryRunIsLearnedOnce() throws {
        let turns = good(), doubled = turns.flatMap { [$0,$0] }
        XCTAssertEqual(profile(doubled).count(.center), 8)
        XCTAssertEqual(profile(turns + turns).count(.center), 8, "the same run twice in a row")
        var late = good(9)
        late[8].start = 101.5
        var p = RiderProfile()
        var s = summary(turns)
        p.learn(late, of: s, mark: mark(0), afternoon: false)
        XCTAssertEqual(p.count(.center), 8, "a turn after the end of its run has a wrong clock")

        s = summary(turns)
        let m = mark(1)
        XCTAssertTrue(p.learn(turns, of: s, mark: m, afternoon: false))
        XCTAssertFalse(p.learn(turns, of: s, mark: m, afternoon: false))
        var again = try RiderProfile.decode(p.encoded())
        XCTAssertFalse(again.learn(turns, of: s, mark: m, afternoon: false), "also after a restart")
        XCTAssertEqual(again.runs, 2)
        XCTAssertEqual(again.count(.center), 16)
        XCTAssertEqual(again.learned.pending([mark(0, id: UUID()), m]).count, 1)
    }

    func testOnlyCompleteRunsTeach() {
        func learns(_ turns: [TurnMetrics], _ change: (inout RunSummary) -> Void = { _ in }) -> Bool {
            var s = summary(turns), p = RiderProfile()
            change(&s)
            return p.learn(turns, of: s, mark: mark(0), afternoon: false)
        }
        XCTAssertTrue(learns(good()))
        XCTAssertFalse(learns(good()) { $0.hasGap = true })
        XCTAssertFalse(learns(good()) { $0.interrupted = true })
        XCTAssertFalse(learns(good()) { $0.confirmed = false })
        XCTAssertFalse(learns(good()) { $0.phone = PhoneSummary() })
        XCTAssertFalse(learns(good(5)))
    }

    func testPractisingAloneTeachesNothing() {
        var a = AdaptiveCoachAgent()
        for m in good() { _ = a.observe(m) }
        a.end()
        XCTAssertEqual(a.profile.runs, 0, "the run was not saved")
        XCTAssertEqual(a.profile.count(.center), 0)
    }

    func testAPauseSeparatesTheTurnsOfADrill() {
        var a = AdaptiveCoachAgent()
        _ = a.start(steep: false,afternoon: false,challenge: false,focus: .rhythm)
        let turns = good()
        _ = a.observe(turns[0]); _ = a.observe(turns[1])
        XCTAssertEqual(a.progress?.attempts, 1)
        a.interrupt()
        _ = a.observe(turns[2])
        XCTAssertEqual(a.progress?.attempts, 1)
        _ = a.observe(turns[2]); _ = a.observe(turns[1])
        XCTAssertEqual(a.progress?.attempts, 1, "counted before")
        _ = a.observe(turns[3])
        XCTAssertEqual(a.progress?.attempts, 2)
    }

    func testAResetStaysAReset() throws {
        var a = AdaptiveCoachAgent()
        let turns = good(), s = summary(good())
        a.learn(turns, of: s, mark: mark(0), afternoon: false)
        a.reset(now: mark(1).start.addingTimeInterval(1))
        XCTAssertEqual(a.profile.runs, 0)
        var next = AdaptiveCoachAgent(profile: try RiderProfile.decode(a.profile.encoded()))
        XCTAssertTrue(next.profile.learned.pending([mark(0)]).isEmpty)
        let open = mark(1)
        XCTAssertFalse(next.learn(turns, of: s, mark: open, afternoon: false), "the run was open during the reset")
        XCTAssertTrue(next.profile.learned.pending([open]).isEmpty)
        XCTAssertEqual(next.profile.runs, 0)
        XCTAssertTrue(next.learn(turns, of: s, mark: mark(2), afternoon: false))
        // a deleted run: learn again from the rest, but nothing from before the reset
        next.forget()
        XCTAssertEqual(next.profile.runs, 0)
        XCTAssertFalse(next.learn(turns, of: s, mark: mark(0), afternoon: false))
        XCTAssertTrue(next.learn(turns, of: s, mark: mark(3), afternoon: false))
    }

    /// The app learns a season beside the screen and then goes on with the result.
    func testAProfileLearnedElsewhereIsAdoptedDuringADescent() throws {
        let turns = good(), s = summary(good()), marks = (0..<5).map { mark($0) }
        var a = AdaptiveCoachAgent(), whole = AdaptiveCoachAgent()
        for n in 0..<4 { a.learn(turns, of: s, mark: marks[n], afternoon: false) }
        for n in 1..<5 { whole.learn(turns, of: s, mark: marks[n], afternoon: false) }
        _ = a.start(steep: false, afternoon: false, challenge: false, focus: .automatic)
        let drill = a.observe(turns[0])
        // run 0 was deleted, run 4 is saved while the others are being learned
        var beside = RiderProfile(since: a.profile.learned.since)
        for n in 1..<4 { beside.learn(turns, of: s, mark: marks[n], afternoon: false) }
        a.learn(turns, of: s, mark: marks[4], afternoon: false)
        a.adopt(beside)
        XCTAssertEqual(a.progress?.attempts, drill?.attempts, "the drill of the descent goes on")
        XCTAssertEqual(a.profile.learned.pending(Array(marks[1...])), [marks[4]])
        XCTAssertTrue(a.learn(turns, of: s, mark: marks[4], afternoon: false))
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys
        XCTAssertEqual(try e.encode(a.profile), try e.encode(whole.profile))
    }

    func testTheProfileOfAnOlderVersionIsLearnedAgain() throws {
        let saved = (0..<5).map { mark($0) }, now = mark(9).start
        func pending(_ runs: Int?) -> Int { RiderProfile.successor(oldRuns: runs, saved: saved, now: now).learned.pending(saved).count }
        XCTAssertEqual(pending(nil), 5, "never had a profile")
        XCTAssertEqual(pending(2), 2, "three runs were forgotten by a reset")
        XCTAssertEqual(pending(0), 0)
        XCTAssertEqual(pending(7), 5)
        struct Old: Encodable { var data = [String: Int](); var runs = 3 }
        XCTAssertEqual(RiderProfile.oldRuns(try PropertyListEncoder().encode(Old())), 3)
        XCTAssertNil(RiderProfile.oldRuns(Data([0])))
    }

    func testChallengeAndRecords() throws {
        var a = AdaptiveCoachAgent()
        _ = a.start(steep: false,afternoon: false,challenge: true,focus: .rhythm)
        for i in 0..<8 {
            var m = sample(i,steep: false,rear: false)
            m.drift = i < 2
            _ = a.observe(m)
        }
        let p = try XCTUnwrap(a.progress)
        XCTAssertEqual(p.hits,6)
        XCTAssertLessThan(p.hits,p.target)
        var one = RunSummary(), two = RunSummary()
        one.turnCount = 10; two.turnCount = 10       // a run without turns waits for the confirmation
        one.topSpeed = 14; one.descent = 500
        two.maxEdge = 55; two.topSpeed = 9
        let records = PersonalRecords([one,two])
        XCTAssertEqual(records.speed,14)
        XCTAssertEqual(records.edge,55)
        XCTAssertEqual(records.descent,500)
        XCTAssertNil(records.iq)
    }
    func testGermanCommands() {
        XCTAssertEqual(CoachCommand("Wie war mein letzter Run?"),.lastRun)
        XCTAssertEqual(CoachCommand("Fokus auf Symmetrie"),.focus(.symmetry))
        XCTAssertEqual(CoachCommand("Fokus auf Kantenwinkel"),.focus(.angle))
        XCTAssertEqual(CoachCommand("Fokus auf Rhythmus"),.focus(.rhythm))
        XCTAssertEqual(CoachCommand("Flow-Modus"),.mode(.flow))
        XCTAssertEqual(CoachCommand(""),.unknown)
        var s = RunSummary()
        s.quality = TurnQuality(balance: 40,edging: 94,rotary: 88,rhythm: 90)
        s.maxEdge = 52; s.topSpeed = 10
        let answer = CoachCommand.report(s)
        XCTAssertTrue(answer.contains("52 degrees") && answer.contains("36 kilometers per hour"))
        XCTAssertTrue(answer.contains("centered"))
    }
}
