import XCTest
import Foundation
@testable import MosFusion
@testable import MosCoachCore

final class ProgramTests: XCTestCase {
    func turn(_ i: Int) -> TurnMetrics {
        var t = TurnMetrics()
        t.start = Double(i); t.duration = 1; t.isRight = i%2 == 0
        t.reliable = true; t.maxEdge = 23; t.syncMS = 35; t.syncRMS = 5
        t.parallelism = 88; t.rotationDPS = 35
        t.quality = TurnQuality(balance:75,edging:75,rotary:75,rhythm:95)
        t.prediction = SwingPrediction(kind:.medium,confidence:85,surface:.grip,surfaceConfidence:80,grade:12,highBand:0.1)
        return t
    }
    func testFreeAndRestart() throws {
        let turns = (0..<10).map(turn)
        let first = try XCTUnwrap(RunReference(turns))
        XCTAssertTrue(first.brief(previous:nil).contains("Baseline"))
        XCTAssertTrue(first.brief(previous:first).contains("Zuletzt"))
        let short = Array(turns.prefix(6))
        XCTAssertNil(RunReference(short))
        let restart = try XCTUnwrap(RunReference(short,restart:true))
        XCTAssertFalse(restart.brief(previous:first).contains("Zuletzt"))
        var unknown = turns
        unknown[0].reliable = false
        XCTAssertNil(RunReference(unknown))
    }
    func testSingleMonitorAndUnknown() {
        var m = turn(0)
        XCTAssertEqual(Metric.sync.message(m),"5 Grad, 35 Millisekunden")
        XCTAssertEqual(Metric.angle.message(m),"23 Grad")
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
        XCTAssertFalse(ice.brief(previous:grip).contains("Zuletzt"))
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
        _ = c.tick(33)
        XCTAssertEqual(c.score,0)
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
    func testExportAndSplit() throws {
        let points = (0..<4).map { TrackPoint(t:Double($0),lat:47,lon:12,speed:5,alt:800,edgeLeft:1,edgeRight:2,g:1) }
        let item = RunExport(start:Date(),summary:RunSummary(),track:points,turns:(0..<4).map(turn))
        let parts = item.split(at:2)
        XCTAssertEqual(parts[0].merged(with:parts[1]).turns,item.turns)
        XCTAssertTrue(String(decoding:try item.data("csv"),as:UTF8.self).contains(",turn,"))
        XCTAssertTrue(String(decoding:try item.data("gpx"),as:UTF8.self).contains("<trkpt"))
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try d.decode(RunExport.self,from:item.data("json")).track,points)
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
        XCTAssertEqual(try copy.recover().first?.run.turns.first?.start,3)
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
