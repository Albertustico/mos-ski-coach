import Foundation
import MosFusion
import XCTest
@testable import MosCoachCore

/// Crash recovery and export of files. All data is made up.
final class RecoveryExportTests: XCTestCase {
    private func point(_ t: Double, _ lat: Double, _ lon: Double, speed: Double = 11, alt: Double = 1500) -> TrackPoint {
        TrackPoint(t: t, lat: lat, lon: lon, speed: speed, alt: alt, edgeLeft: 30, edgeRight: 32, g: 1.2)
    }

    private func turn(_ start: Double) -> TurnMetrics {
        var m = TurnMetrics()
        m.start = start; m.duration = 1.8; m.maxEdge = 40; m.maxEdgeInside = 35; m.reliable = true; m.speed = 11
        return m
    }

    private func export(_ track: [TrackPoint], turns: [TurnMetrics] = []) -> RunExport {
        var s = RunSummary(turns: turns)
        s.start = track.first?.t ?? 0; s.end = track.last?.t ?? 0
        return RunExport(start: Date(timeIntervalSince1970: 1_700_000_000), summary: s, track: track, turns: turns)
    }

    private func text(_ e: RunExport, _ format: String) throws -> String { String(decoding: try e.data(format), as: UTF8.self) }
    private func count(_ needle: String, in text: String) -> Int { text.components(separatedBy: needle).count - 1 }

    // MARK: A01

    private var mixed: [TrackPoint] {
        [point(0, 47.4, 12.2), point(1, 0, 0), point(2, 91, 12), point(3, 47.4, 181), point(4, .nan, 12), point(5, 47.4, .infinity),
         point(6, 47.4001, 12.2)]
    }

    func testGPXKeepsOnlyPositionsAndDoesNotBridgeGaps() throws {
        let gpx = try text(export(mixed), "gpx")
        XCTAssertEqual(count("<trkpt", in: gpx), 2)
        XCTAssertEqual(count("<trkseg>", in: gpx), 2)
    }

    func testGPXStartsANewSegmentAfterAGapAndAJump() throws {
        let gpx = try text(export([point(0, 47.4, 12.2), point(1, 47.4001, 12.2), point(20, 47.401, 12.2), point(21, 47.5, 12.2)]), "gpx")
        XCTAssertEqual(count("<trkpt", in: gpx), 4)
        XCTAssertEqual(count("<trkseg>", in: gpx), 3)
    }

    /// The track has 10 rows per second and one fix. A row between two fixes is no new position.
    func testGPXHoldsEveryFixOnceWithItsOwnTime() throws {
        let rows = (0..<41).map { i -> TrackPoint in
            let fix = Double(i / 10), t = Double(i) / 10 + 0.05
            var p = point(t, 0.00002, 0.00001 + fix * 1e-4)
            p.fixTime = fix
            return p
        }
        let e = export(rows), gpx = try text(e, "gpx")
        XCTAssertEqual(count("<trkpt", in: gpx), 5)
        XCTAssertEqual(count("<trkseg>", in: gpx), 1)
        let times = gpx.components(separatedBy: "<time>").dropFirst().map { String($0.prefix(24)) }
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let read = try times.map { try XCTUnwrap(f.date(from: $0)) }
        XCTAssertTrue(zip(read, read.dropFirst()).allSatisfy { abs($1.timeIntervalSince($0) - 1) < 0.002 }, "\(times)")
        XCTAssertFalse(gpx.contains("e-"), "no exponent in XML")
        XCTAssertTrue(gpx.contains("lat=\"0.000020000\""))
        XCTAssertEqual(count(",gps,", in: try text(e, "csv")), 41, "the telemetry keeps its rows")
    }

    func testJoinedRunsKeepTheirOwnStatus() throws {
        func run(_ start: Double, _ answer: Bool?, turns: Bool) -> RunExport {
            let track = [point(start, 47.4, 12.2), point(start + 1, 47.4001, 12.2)]
            var s = RunSummary(turns: turns ? [turn(start)] : [])
            s.start = start; s.end = start + 2; s.confirmed = answer
            return RunExport(start: Date(timeIntervalSince1970: 1_700_000_000 + start), summary: s, track: track, turns: turns ? [turn(start)] : [])
        }
        let counted = run(0, nil, turns: true), rejected = run(600, false, turns: true), open = run(600, nil, turns: false)
        for (next, state, edge) in [(rejected, "rejected", "30.0"), (open, "unconfirmed", "")] {
            let both = counted.merged(with: next)
            let rows = try text(both, "csv").split(separator: "\n").dropFirst().map { $0.split(separator: ",", omittingEmptySubsequences: false).map(String.init) }
            let points = rows.filter { $0[1] == "gps" }
            XCTAssertEqual(points.map { $0.last }, ["counted", "counted", state, state])
            XCTAssertEqual(points.map { $0[6] }, ["30.0", "30.0", edge, edge], "angles only where the boots measured")
            XCTAssertEqual(rows.filter { $0[1] == "turn" }.map { $0.last }, state == "rejected" ? ["counted", state] : ["counted"])
            XCTAssertTrue(try text(both, "gpx").contains("<desc>counted, \(state)</desc>"))
            let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
            XCTAssertEqual(try d.decode(RunExport.self, from: both.data("json")).joinedRuns?.map(\.status), ["counted", state])
        }
        let parts = counted.split(at: 1)
        XCTAssertNil(parts[0].merged(with: parts[1]).joinedRuns, "one run stays one run")
    }

    func testCSVAndJSONLeaveUnknownPositionsEmpty() throws {
        let e = export([point(0, 47.4, 12.2), point(1, 0, 0), point(2, 91, 12)])
        let rows = try text(e, "csv").split(separator: "\n").dropFirst().map { $0.split(separator: ",", omittingEmptySubsequences: false) }
        XCTAssertEqual(rows.map { String($0[2]) }, ["47.4", "", ""])
        XCTAssertEqual(rows.map { String($0[3]) }, ["12.2", "", ""])
        let json = try JSONDecoder().decode(JSONValue.self, from: e.data("json"))
        guard case .array(let points)? = json["track"] else { return XCTFail() }
        XCTAssertEqual(points.map { $0["lat"] }, [.double(47.4), .null, .null])
        XCTAssertEqual(points.map { $0["lon"] }, [.double(12.2), .null, .null])
    }

    // MARK: A25

    private func interrupted(_ track: [TrackPoint]) -> RunSummary { FinishedRun(interrupted: [], track: track, phone: false).summary }

    func testRecoveryDoesNotCountUnknownPositions() {
        let s = interrupted([point(0, 47.1, 12.1), point(1, 0, 0), point(2, 47.1001, 12.1)])
        XCTAssertEqual(s.distance, 11.1, accuracy: 0.2)
    }

    func testRecoveryDoesNotCountJumpsGapsAndImpossibleSpeeds() {
        // 111 m in 0.1 s is no movement, and nothing is known about the way over a gap of a minute
        let s = interrupted([point(0, 47.1, 12.1), point(0.1, 47.101, 12.1), point(60, 47.102, 12.1, speed: .infinity, alt: 1000),
                             point(61, 47.1021, 12.1, speed: 500, alt: 999)])
        XCTAssertEqual(s.distance, 11.1, accuracy: 0.2)
        XCTAssertEqual(s.topSpeed, 11)
        XCTAssertEqual(s.descent, 1)
    }

    func testRecoveryOfAValidTrackKeepsItsTotals() {
        let s = interrupted((0..<10).map { point(Double($0), 47.4 - Double($0) * 1e-4, 12.2, alt: 1500 - 3 * Double($0)) })
        XCTAssertEqual(s.distance, 100, accuracy: 1)
        XCTAssertEqual(s.topSpeed, 11)
        XCTAssertEqual(s.descent, 27, accuracy: 0.001)
        XCTAssertEqual(s.hasGap, true)
    }
}

/// STOP is a tap, not a measurement (A24).
final class SessionStopTests: XCTestCase {
    private func live(_ state: SkiState, _ speed: Double?) -> LiveState {
        var l = LiveState(); l.state = state; l.knownSpeed = speed
        return l
    }

    func testOnlyACurrentStandstillAllowsSpeech() {
        XCTAssertEqual(VoicePhase.afterStop(live(.pause, 0.2), age: 0.1), .stopped)
        for (l, age) in [(live(.pause, 15), 0.1), (live(.pause, nil), 0.1), (live(.pause, .nan), 0.1), (live(.run, 0), 0.1),
                         (live(.lift, 15), 0.1), (live(.lift, nil), 0.1), (live(.pause, 0), 4)] {
            XCTAssertEqual(VoicePhase.afterStop(l, age: age), .uncertain)
        }
        XCTAssertEqual(VoicePhase.afterStop(nil, age: 0), .uncertain)
        XCTAssertEqual(VoicePhase.afterStop(live(.lift, 3), age: 1), .lift)
    }

    func testNothingIsSpokenAfterStopWithoutStandstill() {
        var gate = SpeechGate()
        _ = gate.enter(.afterStop(live(.pause, 15), age: 0), now: 0)
        XCTAssertNil(gate.submit([Cue("x")], priority: .system, patience: 10, now: 1).start)
        _ = gate.enter(.afterStop(live(.pause, 0), age: 0), now: 2)
        XCTAssertNotNil(gate.submit([Cue("x")], priority: .system, patience: 10, now: 3).start)
    }
}

/// A file with only a part of a run, or with two, says what its summary belongs to (A04).
final class ExportScopeTests: XCTestCase {
    private func original() -> RunExport {
        let turns = (0..<40).map { i -> TurnMetrics in
            var m = TurnMetrics(); m.start = Double(i * 2); m.duration = 1.8; m.maxEdge = 40; m.reliable = true; return m
        }
        let track = (0..<100).map { TrackPoint(t: Double($0), lat: 47.4, lon: 12.2, speed: 10, alt: 1500, edgeLeft: 30, edgeRight: 30, g: 1) }
        var s = RunSummary(turns: turns)
        s.start = 0; s.end = 100
        return RunExport(start: Date(timeIntervalSince1970: 0), summary: s, track: track, turns: turns)
    }

    private func scope(_ e: RunExport) throws -> JSONValue? {
        try JSONDecoder().decode(JSONValue.self, from: e.data("json"))["scope"]
    }

    func testPartsAndSectionsNameTheirBounds() throws {
        let whole = original()
        XCTAssertNil(try scope(whole))
        let parts = whole.split(at: 50)
        for p in parts {
            XCTAssertEqual(try scope(p)?["summaryCovers"], .string("originalRun"))
            XCTAssertEqual(p.scope?.pointCount, 50)
            XCTAssertEqual(p.summary.turnCount, 40)     // the summary of the run is not rewritten
        }
        XCTAssertEqual(parts.map { $0.scope?.turnCount }, [25, 15])
        XCTAssertEqual(parts[1].scope?.from, 50)
        XCTAssertEqual(whole.section(10...20).scope?.kind, .section)
        XCTAssertEqual(whole.section(10...20).scope?.turnCount, 5)
        XCTAssertEqual(whole.merged(with: whole).scope?.summaryCovers, "firstRunOnly")
        XCTAssertEqual(try JSONDecoder.iso.decode(RunExport.self, from: parts[0].data("json")).scope, parts[0].scope)
        XCTAssertNil(try JSONDecoder.iso.decode(RunExport.self, from: whole.data("json")).scope)
    }
}

private extension JSONDecoder {
    static var iso: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}

/// The exported JSON carries the one Alto:IQ and no value of how the boot brakes.
final class ExportScoreTests: XCTestCase {
    func testJSONCarriesAltoIQAndNoForwardValues() throws {
        var turn = TurnMetrics()
        turn.duration = 2; turn.maxEdge = 40; turn.reliable = true; turn.forwardMove = true
        let summary = RunSummary(turns: [turn])
        let e = RunExport(start: Date(timeIntervalSince1970: 0), summary: summary, track: [], turns: [turn])
        let json = try JSONDecoder().decode(JSONValue.self, from: e.data("json"))
        let unknown: JSONValue? = .null
        XCTAssertEqual(json["summary"]?["scoreVersion"], JSONValue.string(AltoScore.currentVersion))
        XCTAssertEqual(json["summary"]?["altoIQ"], unknown)      // one turn gives no score
        XCTAssertEqual(json["summary"]?["forwardShare"], unknown)
        guard case .array(let rows)? = json["turns"] else { return XCTFail() }
        XCTAssertEqual(rows.first?["forwardMove"], unknown)
    }
}
