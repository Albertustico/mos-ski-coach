import XCTest
import Foundation
@testable import MosFusion
@testable import MosCoachCore

final class ProgramTests: XCTestCase {
    func turn(_ i: Int) -> TurnMetrics {
        var t = TurnMetrics()
        t.start = Double(i); t.duration = 1; t.isRight = i%2 == 0
        t.reliable = true; t.maxEdge = 23; t.syncMS = 35; t.syncRMS = 5
        t.pitchScatter = 2; t.outsideLoadShare = 58; t.edgeSimilarity = 86; t.earlyEdging = 80
        t.transitionMS = 203; t.separationChange = 18; t.edgeReversal = 2; t.consistency = 90
        t.parallelism = 88; t.rotationDPS = 35
        t.quality = TurnQuality(balance:75,edging:75,rotary:75,rhythm:95)
        t.prediction = SwingPrediction(kind:.medium,confidence:85,surface:.grip,surfaceConfidence:80,grade:12,highBand:0.1)
        return t
    }
    func testPillarsAndFocus() {
        let q = TurnQuality(balance:90,edging:80,rotary:70,rhythm:60)
        XCTAssertEqual(q.iq,124)
        XCTAssertEqual(q.focusIndex,3)
        // the neutral 50 of a turn without a neighbour is no weakness
        var first = q; first.rhythm = 50; first.rhythmKnown = false
        XCTAssertEqual(first.focusIndex,2)
        XCTAssertFalse(first.focusAdvice.contains("same length"))
        var m = turn(0); m.quality = first
        let shown = ScoreExplanation(turn: m, version: AltoScore.currentVersion)
        XCTAssertEqual(shown.pointsText(3), "Not measured in this turn, counts as a neutral 50")
        XCTAssertNotNil(shown.points(2))
        XCTAssertEqual(Metric.groups.map(\.count),[3,3,3,3])
        XCTAssertEqual(Set(Metric.groups.flatMap { $0 }).count,12)
        XCTAssertEqual(Metric.pressure.meanValue([turn(0)]),58)
        var missing = turn(0)
        missing.separationChange = nil
        XCTAssertNil(Metric.separation.message(missing))
        missing.reliable = false
        XCTAssertNil(Metric.angle.meanValue([missing]))
    }
    func testUnrestrictedExercises() {
        XCTAssertEqual(Exercise.allCases.count,6)
        var w = LevelWindow()
        for level in (1...20).reversed() {
            w.select(level)
            XCTAssertEqual(w.level,level)
            for drill in Exercise.allCases { XCTAssertNotNil(drill.check(turn(level),level:level)) }
        }
        w.select(21)
        XCTAssertEqual(w.level,1)
    }
    func testTurnPinAndMissingFix() {
        let a = TrackPoint(t:0,lat:47,lon:12,speed:5,alt:800,edgeLeft:1,edgeRight:2,g:1)
        var b = a
        b.t=1; b.lat=48
        XCTAssertEqual(turn(0).position(on:[a,b])?.0,47.5)
        b.t=5
        XCTAssertNil(turn(0).position(on:[a,b]))
        XCTAssertNil(turn(0).position(on:[]))
    }
    func testFreeAndRestart() throws {
        let turns = (0..<10).map(turn)
        let first = try XCTUnwrap(RunReference(turns))
        XCTAssertTrue(first.brief(previous:nil).contains("Baseline"))
        XCTAssertTrue(first.brief(previous:first).contains("Last time"))
        let short = Array(turns.prefix(6))
        XCTAssertNil(RunReference(short))
        let restart = try XCTUnwrap(RunReference(short,restart:true))
        XCTAssertFalse(restart.brief(previous:first).contains("Last time"))
        var unknown = turns
        unknown[0].reliable = false
        XCTAssertNil(RunReference(unknown))
    }
    func testSingleMonitorAndUnknown() {
        var m = turn(0)
        XCTAssertEqual(Metric.sync.message(m),"5 degrees, 35 milliseconds")
        XCTAssertEqual(Metric.angle.message(m),"23 degrees")
        for metric in Metric.allCases { XCTAssertNotNil(metric.message(m)) }
        for item in Exercise.allCases { XCTAssertEqual(item.check(m,level:1),true) }
        m.reliable = false
        for metric in Metric.allCases { XCTAssertNil(metric.message(m)) }
        for item in Exercise.allCases { XCTAssertNil(item.check(m,level:1)) }
    }
    func testRollingPromotionAndPersistence() throws {
        var w = LevelWindow()
        for i in 0..<20 { w.record(nil); w.record(i>=5) }
        XCTAssertEqual(w.level,1)
        w = try PropertyListDecoder().decode(LevelWindow.self,from:PropertyListEncoder().encode(w))
        w.record(true)
        XCTAssertEqual(w.level,2)
        XCTAssertTrue(w.window.isEmpty)
        for _ in 0..<500 { w.record(true) }
        XCTAssertEqual(w.level,20)
    }
    func testExactlySixteenAndUnknown() {
        var w = LevelWindow()
        for i in 0..<19 { w.record(i<15); w.record(nil) }
        XCTAssertEqual(w.level,1)
        XCTAssertEqual(w.window.count,19)
        w.record(true)
        XCTAssertEqual(w.level,2)
        XCTAssertEqual(w.hits,0)
    }
    func testBeatTimingShiftResetsAcquisition() {
        var b = BeatSession()
        for _ in 0..<5 { b.turn(1.25) }
        b.turn(0.5)
        XCTAssertEqual(b.phase,.paused)
        XCTAssertNil(b.period)
        for _ in 0..<5 { b.turn(0.8) }
        XCTAssertEqual(b.period,0.8)
    }
    func testContextMismatchAndSurfaceConfidence() throws {
        var turns = (0..<12).map(turn)
        let grip = try XCTUnwrap(RunReference(turns))
        for i in turns.indices { turns[i].prediction?.surface = .ice }
        let ice = try XCTUnwrap(RunReference(turns))
        XCTAssertFalse(ice.brief(previous:grip).contains("Last time"))
        for i in turns.indices { turns[i].prediction?.surfaceConfidence = 10 }
        XCTAssertNil(RunReference(turns))
    }
    func testMonitorMissingTimingStaysSilent() {
        var t = turn(0)
        t.syncMS = nil
        XCTAssertNil(Metric.sync.message(t))
        XCTAssertNil(Exercise.leapers.check(t,level:5))
        XCTAssertNotNil(Metric.rotation.message(t))
    }
    func testChallengeRejectsSparseWindow() {
        var c = Consistency()
        c.begin(0)
        for i in 4...7 { _ = c.tick(Double(i),duration:1) }
        XCTAssertFalse(c.isOver)
        _ = c.tick(33)
        XCTAssertNil(c.score,"four turns are too few to judge, that is not zero percent")
        XCTAssertTrue(c.isOver)
        XCTAssertNil(c.tick(34,duration:1))
        XCTAssertEqual(c.turnCount,4)
    }
    func testBeat() throws {
        var b = BeatSession()
        XCTAssertEqual(b.phase,.idle)
        for d in [1.01,0.98,1,1] { b.turn(d) }
        XCTAssertEqual(b.phase,.acquiring)
        b.turn(1.02)
        XCTAssertEqual(b.period,1.01-0.01)
        XCTAssertEqual(b.phase,.locked)
        b.turn(1/0.91)
        XCTAssertEqual(try XCTUnwrap(b.deviation),-9,accuracy:0.01)
        b.turn(nil)
        XCTAssertEqual(b.phase,.paused)
        for d in [1.0,2,1,1,1] { b.turn(d) }
        XCTAssertNil(b.period)
        b.finish()
        XCTAssertEqual(b.phase,.summary)
    }
    func testChallenge() {
        var c = Consistency()
        c.begin(4)
        for n in 0..<3 { XCTAssertEqual(c.tick(4+Double(n)),3-n) }
        for n in 8...36 { XCTAssertEqual(c.tick(Double(n),duration:1),0) }
        XCTAssertNil(c.tick(37))
        XCTAssertEqual(c.score,100)
    }
    /// Turns reach the app up to a second after their end. They count by their own time, and the result waits for them.
    func testChallengeWaitsForTheLastTurn() {
        var c = Consistency()
        c.begin(0)
        for n in 4...32 { _ = c.tick(Double(n),duration:1,settle:1) }
        XCTAssertFalse(c.isSettling(32.9))
        XCTAssertNil(c.tick(33.2,settle:1))
        XCTAssertTrue(c.isSettling(33.2) && !c.isOver)
        _ = c.tick(32.9,duration:0.9,settle:1)
        XCTAssertEqual(c.turnCount,30)
        XCTAssertEqual(c.lastTurn,32.9)
        _ = c.tick(33.5,duration:0.6,settle:1)
        XCTAssertEqual(c.turnCount,30,"ended after the 30 s")
        _ = c.tick(34,settle:1)
        XCTAssertTrue(c.isOver && !c.isSettling(34))
        XCTAssertEqual(c.score,100)
    }
    func testExportAndSplit() throws {
        let points = (0..<4).map { TrackPoint(t:Double($0),lat:47,lon:12,speed:5,alt:800,edgeLeft:1,edgeRight:2,g:1) }
        var summary = RunSummary()
        summary.maxEdge = 40        // measured, otherwise the angles are not exported
        let item = RunExport(start:Date(),summary:summary,track:points,turns:(0..<4).map(turn))
        let parts = item.split(at:2)
        XCTAssertEqual(parts[0].merged(with:parts[1]).turns,item.turns)
        XCTAssertTrue(String(decoding:try item.data("csv"),as:UTF8.self).contains(",turn,"))
        XCTAssertTrue(String(decoding:try item.data("gpx"),as:UTF8.self).contains("<trkpt"))
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let decoded = try d.decode(RunExport.self,from:item.data("json"))
        XCTAssertEqual(decoded.track,points)
        XCTAssertEqual(decoded.turns.first?.separationChange,18)
        // a layout that this version does not know is refused and not guessed
        let text = String(decoding:try item.data("json"),as:UTF8.self)
        for unknown in ["0","3"] {
            let other = text.replacingOccurrences(of:#""version"\s*:\s*2"#,with:"\"version\":\(unknown)",options:.regularExpression)
            XCTAssertNotEqual(other,text)
            XCTAssertThrowsError(try d.decode(RunExport.self,from:Data(other.utf8)))
        }
    }
    #if canImport(SQLite3)
    func testSnapshotIncludesCommittedTail() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let j = try RunJournal(url)
        try j.begin(epoch:Date(),phone:false)
        try j.append(.init(turn:turn(3)))
        try j.flush()
        let copy = try RunJournal(j.snapshot())
        try j.flush(end:true)
        XCTAssertTrue(try j.recover().isEmpty)
        let result = try copy.recover().first?.run.turns.first
        XCTAssertEqual(result?.start,3)
        XCTAssertEqual(result?.outsideLoadShare,58)
    }
    func testWALRecoveryAndAtomicRun() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for i in 0..<20 {
            let j = try RunJournal(url)
            try j.begin(epoch:Date(),phone:false)
            try j.append(.init(turn:turn(i)))
            try j.flush()
            try j.append(.init(turn:turn(i+1)))
            let replay = try RunJournal(url).recover()
            XCTAssertEqual(replay.last?.run.turns.count,1)
            XCTAssertTrue(replay.last?.run.summary.interrupted == true)
            try j.flush(run:FinishedRun(summary:RunSummary(),turns:[turn(i),turn(i+1)],jumps:[],track:[]))
            let committed = try RunJournal(url).recover()
            XCTAssertEqual(committed.count,1)
            XCTAssertEqual(committed.first?.run.turns.count,2)
            try j.flush(end:true)
            XCTAssertTrue(try j.recover().isEmpty)
        }
    }
    #endif
}
