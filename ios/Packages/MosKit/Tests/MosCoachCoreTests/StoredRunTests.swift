import Foundation
import MosFusion
import XCTest
@testable import MosCoachCore

/// All data is made up.
final class StoredRunTests: XCTestCase {
    private func point(edge: Double, speed: Double = 9, alt: Double = 1500) -> TrackPoint {
        TrackPoint(t: 1, lat: 47.4, lon: 12.2, speed: speed, alt: alt, edgeLeft: edge, edgeRight: edge, g: 1.1)
    }

    private func csv(_ e: RunExport) throws -> [[String]] {
        String(decoding: try e.data("csv"), as: UTF8.self).split(separator: "\n").map {
            $0.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        }
    }

    // MARK: stored runs

    /// Written by the first version of the app (c1248ce), with all fields it had.
    func testReadsSummaryAndTurnOfTheFirstVersion() throws {
        let summary = """
        {"start":10,"end":70,"turnCount":12,"medianEdge":41.5,"maxEdge":55,"medianEdgeLeftTurns":40,"medianEdgeRightTurns":42,
        "earlyEdging":0.6,"edgeSimilarity":0.8,"parallelism":0.7,"rollRate":90,"gPeak":1.6,"backseatShare":0.1,"forwardShare":0.5,
        "rough":false,"sub":{"edge":70,"early":60,"similarity":80,"parallel":70,"balance":65,"dynamics":50,"rhythm":75},
        "msi":112,"topSpeed":15.2,"distance":820,"descent":190}
        """
        let s = try JSONDecoder().decode(RunSummary.self, from: Data(summary.utf8))
        XCTAssertEqual(s.msi, 112)
        XCTAssertEqual(s.sub.rhythm, 75)
        XCTAssertNil(s.hasGap)
        XCTAssertTrue(s.hasTechnique)

        let turn = """
        {"start":10,"duration":1.8,"isRight":true,"maxEdge":44,"maxEdgeInside":38,"edgeDifference":6,"timeTo80":0.5,"earlyEdging":0.6,
        "edgeSimilarity":0.8,"parallelism":0.7,"rollRate":90,"aFrame":false,"gPeak":1.6,"gIntegral":2.1,"lean":1,"backseat":false,
        "forwardMove":true,"speed":12}
        """
        let m = try JSONDecoder().decode(TurnMetrics.self, from: Data(turn.utf8))
        XCTAssertEqual(m.maxEdge, 44)
        XCTAssertNil(m.reliable)
    }

    func testOneBrokenNumberDoesNotEraseTheRun() throws {
        var s = RunSummary()
        s.turnCount = 12; s.maxEdge = 50; s.topSpeed = 14; s.medianEdge = .nan
        s.quality = try JSONDecoder().decode(TurnQuality.self, from: Data(#"{"balance":1,"edging":1,"rotary":1,"rhythm":1}"#.utf8))
        s.quality?.balance = .infinity
        let back = try JSONDecoder().decode(RunSummary.self, from: StoredRun.data(s))
        XCTAssertEqual(back.turnCount, 12)
        XCTAssertEqual(back.topSpeed, 14)
        XCTAssertEqual(back.hasGap, true)
        XCTAssertNil(back.quality)

        var m = TurnMetrics()
        m.duration = 1.7; m.maxEdge = 40; m.rollRate = .infinity; m.lateralJerk = .nan; m.reliable = true
        let turn = try JSONDecoder().decode(TurnMetrics.self, from: StoredRun.data(m))
        XCTAssertEqual(turn.duration, 1.7)
        XCTAssertNil(turn.lateralJerk)
        XCTAssertEqual(turn.reliable, false)
    }

    func testGoodValuesAreStoredUnchanged() throws {
        var s = RunSummary()
        s.maxEdge = 51.25; s.msi = 100
        XCTAssertEqual(try JSONDecoder().decode(RunSummary.self, from: StoredRun.data(s)), s)
    }

    func testTrackCompressedAndPlain() {
        let track = (0..<500).map { i -> TrackPoint in var p = point(edge: 30); p.t = Double(i); return p }
        XCTAssertEqual(StoredRun.track(StoredRun.data(track))?.count, 500)
        XCTAssertEqual(StoredRun.track(TrackCodec.encode(track))?.last?.t, 499)
        XCTAssertEqual(StoredRun.track(StoredRun.data([TrackPoint]())), [])
        XCTAssertNil(StoredRun.track(Data()))
        XCTAssertNil(StoredRun.track(Data([9, 9, 9])))
    }

    // MARK: export

    func testUnknownPointsAreEmptyInCSVAndGPX() throws {
        var s = RunSummary()
        s.hasGap = true
        let e = RunExport(start: Date(timeIntervalSince1970: 0), summary: s, track: [point(edge: 0, speed: -1, alt: 0), point(edge: 31)], turns: [])
        let rows = try csv(e)
        XCTAssertEqual(rows[1].count, rows[0].count)
        XCTAssertEqual(Array(rows[1][4...7]), ["", "", "", ""])
        XCTAssertEqual(Array(rows[2][4...7]), ["1500.0", "9.0", "31.0", "31.0"])
        let gpx = String(decoding: try e.data("gpx"), as: UTF8.self)
        XCTAssertFalse(gpx.contains("<ele>0"))
        XCTAssertTrue(gpx.contains("<ele>1500.0</ele>"))
    }

    func testPhoneRunExportsNoEdges() throws {
        var s = RunSummary()
        s.phone = PhoneSummary(); s.turnCount = 1; s.topSpeed = 9; s.distance = 100
        var m = TurnMetrics()
        m.duration = 2; m.inclination = 21
        let e = RunExport(start: Date(timeIntervalSince1970: 0), summary: s, track: [point(edge: 0)], turns: [m])
        XCTAssertEqual(try csv(e)[1][6], "")
        let o = try JSONDecoder().decode(JSONValue.self, from: e.data("json"))
        XCTAssertEqual(o["summary"]?["medianEdge"], .null)
        XCTAssertEqual(o["summary"]?["topSpeed"], .int(9))
        guard case .array(let turns)? = o["turns"], case .array(let track)? = o["track"] else { return XCTFail("no lists") }
        XCTAssertEqual(turns[0]["maxEdge"], .null)
        XCTAssertEqual(turns[0]["inclination"], .int(21))
        XCTAssertEqual(track[0]["edgeLeft"], .null)
    }

    func testRunWithoutRatedTurnsExportsNull() throws {
        var s = RunSummary()
        s.hasGap = true; s.turnCount = 7
        let o = try s.known()
        for k in ["medianEdge", "maxEdge", "parallelism", "gPeak", "sub", "topSpeed", "distance", "descent"] { XCTAssertEqual(o[k], .null, k) }
        XCTAssertEqual(o["turnCount"], .int(7))
    }

    func testExportCanBeReadAgain() throws {
        var s = RunSummary()
        s.hasGap = true; s.turnCount = 1
        let e = RunExport(start: Date(timeIntervalSince1970: 0), summary: s, track: [point(edge: 0, speed: -1)], turns: [TurnMetrics()])
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let back = try d.decode(RunExport.self, from: e.data("json"))
        XCTAssertEqual(back.summary, s)
        XCTAssertEqual(back.track, e.track)
        XCTAssertEqual(back.turns, e.turns)
    }

    func testExportSurvivesNaN() throws {
        var p = point(edge: 30)
        p.g = .nan
        let e = RunExport(start: Date(), summary: RunSummary(), track: [p], turns: [])
        XCTAssertNoThrow(try e.data("json"))
        XCTAssertEqual(try csv(e)[1][8], "")
    }
}
