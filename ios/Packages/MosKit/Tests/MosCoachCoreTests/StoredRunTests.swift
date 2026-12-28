import Foundation
import MosFusion
import XCTest
@testable import MosCoachCore

/// All data is made up.
final class StoredRunTests: XCTestCase {
    private func point(edge: Double, speed: Double = 9, alt: Double = 1500) -> TrackPoint {
        TrackPoint(t: 1, lat: 47.4, lon: 12.2, speed: speed, alt: alt, edgeLeft: edge, edgeRight: edge, g: 1.1)
    }

    /// `s` seconds and some metres on.
    private func later(_ p: TrackPoint, _ s: Double) -> TrackPoint { var q = p; q.t += s; q.lat -= s * 1e-4; return q }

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
        XCTAssertTrue(s.measured)

        let turn = """
        {"start":10,"duration":1.8,"isRight":true,"maxEdge":44,"maxEdgeInside":38,"edgeDifference":6,"timeTo80":0.5,"earlyEdging":0.6,
        "edgeSimilarity":0.8,"parallelism":0.7,"rollRate":90,"aFrame":false,"gPeak":1.6,"gIntegral":2.1,"lean":1,"backseat":false,
        "forwardMove":true,"speed":12}
        """
        let m = try JSONDecoder().decode(TurnMetrics.self, from: Data(turn.utf8))
        XCTAssertEqual(m.maxEdge, 44)
        XCTAssertNil(m.reliable)
    }

    func testDamagedPhoneRhythmKeepsSourceAndManualFlag() throws {
        var summary = RunSummary(), phone = PhoneSummary()
        phone.manual = true
        phone.leftSeconds = 1.7
        phone.rhythm = .nan
        summary.phone = phone
        let restored = try JSONDecoder().decode(RunSummary.self, from: StoredRun.data(summary))
        XCTAssertEqual(restored.hasGap, true)
        XCTAssertEqual(restored.phone?.manual, true)
        XCTAssertEqual(restored.phone?.leftSeconds, 1.7)
        XCTAssertNil(restored.phone?.rhythm)
        XCTAssertNil(restored.altoIQ)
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

    /// Bytes as every version up to 2.9 stored them: two points, 8 values each.
    func testReadsTrackOfOlderVersions() throws {
        var old = Data([1])
        for v in [100.0, 47.5, 12.25] { withUnsafeBytes(of: v.bitPattern.littleEndian) { old.append(contentsOf: $0) } }
        for v: Float in [0, 0, 0, 9, 1500, 30, 31, 1.5, 0.5, 0.25, -0.25, 10, 1499, 32, 33, 1.25] {
            withUnsafeBytes(of: v.bitPattern.littleEndian) { old.append(contentsOf: $0) }
        }
        let track = try XCTUnwrap(StoredRun.track(old))
        XCTAssertEqual(track, [
            TrackPoint(t: 100, lat: 47.5, lon: 12.25, speed: 9, alt: 1500, edgeLeft: 30, edgeRight: 31, g: 1.5),
            TrackPoint(t: 100.5, lat: 47.75, lon: 12, speed: 10, alt: 1499, edgeLeft: 32, edgeRight: 33, g: 1.25),
        ])
        XCTAssertNil(track[0].fixTime)
        XCTAssertNil(track[0].accuracy)
        XCTAssertEqual(TrackCodec.encode(track), old)       // without the new values the format stays the old one
        // a point in the journal of 2.9 or in an exported file has no such keys either
        let json = #"{"t":1,"lat":47,"lon":12,"speed":9,"alt":1500,"edgeLeft":30,"edgeRight":31,"g":1}"#
        XCTAssertNil(try JSONDecoder().decode(TrackPoint.self, from: Data(json.utf8)).accuracy)
    }

    func testTrackKeepsTheBoots() throws {
        var track = [point(edge: 30), point(edge: 31), point(edge: 32), point(edge: 33)]
        for i in track.indices { track[i].t = 100 + Double(i) }
        track[0].boots = BootPoses(left: BootPose(roll: -30.25, pitch: 4.5, heading: 179.99), right: BootPose(roll: -28, pitch: -3, heading: -180, quality: .filled), crossSlope: -2.5)
        track[1].boots = BootPoses(left: nil, right: BootPose(roll: 12, pitch: 88, quality: .doubtful))
        track[2].boots = BootPoses(left: BootPose(roll: .nan, pitch: 0), right: nil)      // broken: unknown, not 0
        let data = TrackCodec.encode(track), back = try XCTUnwrap(StoredRun.track(StoredRun.data(track)))
        XCTAssertEqual(back[0].boots, track[0].boots)
        XCTAssertEqual(back[1].boots, track[1].boots)
        XCTAssertNil(back[2].boots)
        XCTAssertNil(back[3].boots)
        XCTAssertEqual(back.map(\.edgeLeft), track.map(\.edgeLeft))
        XCTAssertEqual(back.map(\.fixTime), track.map(\.fixTime))
        XCTAssertEqual(data.count, 25 + 4 * 55)
        for n in 1..<data.count where (n - 25) % 55 != 0 && n != 1 { XCTAssertNil(TrackCodec.decode(data.prefix(n)), "\(n)") }
        XCTAssertNil(TrackCodec.decode(Data([4]) + data.dropFirst()))

        // in the export the angles of a run without a reliable turn are unknown, like the edge angles
        var s = RunSummary()
        s.start = 100
        for measured in [true, false] {
            s.turnCount = measured ? 1 : 0; s.medianEdge = measured ? 30 : 0; s.maxEdge = s.medianEdge;
            guard s.measured == measured else { XCTFail("summary"); continue }
            let json = try RunExport(start: Date(timeIntervalSince1970: 0), summary: s, track: track.filter { $0.t != 102 }, turns: []).data("json")
            let d = JSONDecoder()
            d.dateDecodingStrategy = .iso8601
            XCTAssertEqual(try d.decode(RunExport.self, from: json).track.first?.boots, measured ? track[0].boots : nil)
        }
    }

    /// The database, the journal and the time they take. The limits are far above the measured values.
    func testBootsStaySmall() throws {
        let plain = (0..<3000).map { i -> TrackPoint in       // 5 minutes
            let t = Double(i) / 10
            return TrackPoint(t: t, lat: 47 - t * 9e-5, lon: 12 + t * 1e-6, speed: 10 + sin(t), alt: 2000 - 3 * t, edgeLeft: abs(40 * sin(t)), edgeRight: abs(38 * sin(t)),
                              g: 1.2 + 0.3 * sin(t), fixTime: t.rounded(.down), accuracy: 4.7)
        }
        var full = plain
        for i in full.indices {
            let t = full[i].t
            full[i].boots = BootPoses(left: BootPose(roll: 40 * sin(t), pitch: 5 * cos(t), heading: 25 * cos(t)), right: BootPose(roll: 38 * sin(t), pitch: 4 * cos(t), heading: 24 * cos(t)))
        }
        XCTAssertEqual(TrackCodec.encode(full).count - TrackCodec.encode(plain).count, 3000 * 15)
        let e = PropertyListEncoder()
        e.outputFormat = .binary
        func size(_ track: [TrackPoint]) throws -> Int { try e.encode(FinishedRun(summary: RunSummary(), turns: [], jumps: [], track: track)).count }
        let begin = Date()
        let a = try size(plain), b = try size(full)
        print("BOOTS journal bytes per point", a / 3000, b / 3000, "seconds", -begin.timeIntervalSinceNow)
        XCTAssertLessThan(b - a, 3000 * 250)
    }

    func testTrackKeepsTimeAndAccuracyOfThePosition() throws {
        var a = point(edge: 30), b = point(edge: 31), c = point(edge: 32)
        a.t = 5000; b.t = 5000.5; c.t = 5001
        a.fixTime = 4999.5; a.accuracy = 4.5        // a position is older than its point
        b.accuracy = 6
        let back = try XCTUnwrap(StoredRun.track(StoredRun.data([a, b, c])))
        XCTAssertEqual(back.map(\.fixTime), [4999.5, nil, nil])
        XCTAssertEqual(back.map(\.accuracy), [4.5, 6, nil])
        XCTAssertEqual(back.map(\.t), [5000, 5000.5, 5001])
        XCTAssertNil(TrackCodec.decode(TrackCodec.encode([a, b]).dropLast()))

        var s = RunSummary()
        s.start = 5000
        let rows = try csv(RunExport(start: Date(timeIntervalSince1970: 0), summary: s, track: [a, c], turns: [TurnMetrics()]))
        XCTAssertEqual(Set(rows.map(\.count)), [16])
        XCTAssertEqual(Array(rows[1][13...14]), ["4.5", "1969-12-31T23:59:59.500Z"])
        XCTAssertEqual(Array(rows[2][13...14]), ["", ""])
    }

    func testEngineRecordsThePositionWithItsTimeAndAccuracy() {
        let e = SessionEngine(phone: true)
        _ = e.location(LocationFix(t: 1, lat: 47.4, lon: 12.2, speed: 8, course: 180, accuracy: 5))
        for i in 0..<100 {
            _ = e.phone(PhoneSample(t: 1 + Double(i) / 100, gravity: Vec3(0, -1, 0), rotation: Vec3(0, 0, 0), acceleration: Vec3(0, -1, 0)))
        }
        let track = e.wholeSession()?.track ?? []
        XCTAssertGreaterThan(track.count, 5)
        XCTAssertTrue(track.allSatisfy { $0.fixTime == 1 && $0.accuracy == 5 })
    }

    // MARK: confirmed descents

    private struct Stored: Decodable { var summaries: [Data], turn: Data, track: Data }

    /// The bytes were written by the code of 2.8 (6bbef25) and 2.9 (3d1843a): a boot run, one with a gap and a phone run.
    func testRunsOfVersion28And29StayReadableAndCount() throws {
        let package = (0..<3).reduce(URL(fileURLWithPath: #filePath)) { u, _ in u.deletingLastPathComponent() }
        for version in ["2.8", "2.9"] {
            let file = package.appendingPathComponent("Fixtures/stored/run-\(version).json")
            let stored = try JSONDecoder().decode(Stored.self, from: Data(contentsOf: file))
            let runs = try stored.summaries.map { try JSONDecoder().decode(RunSummary.self, from: $0) }
            XCTAssertEqual(runs.map(\.turnCount), [10, 10, 14])
            XCTAssertEqual(runs.map(\.descent), [190.1, 120, 200])
            XCTAssertEqual(runs.map(\.measured), [true, true, false])
            XCTAssertEqual(runs.map(\.confirmed), [nil, nil, nil])
            XCTAssertTrue(runs.allSatisfy(\.countsInTotals))
            XCTAssertEqual(runs[0].moIQ, 104)
            XCTAssertEqual(try JSONDecoder().decode(TurnMetrics.self, from: stored.turn).maxEdge, 43.5)
            XCTAssertEqual(StoredRun.track(stored.track)?.count, 20)

            for (data, old) in zip(stored.summaries, runs) {
                for answer in [true, false, nil] {
                    var expected = old
                    expected.confirmed = answer
                    let new = try XCTUnwrap(StoredRun.summary(data, confirmed: answer))
                    XCTAssertEqual(try JSONDecoder().decode(RunSummary.self, from: new), expected)
                }
            }
        }
    }

    func testAnswerChangesNothingElse() throws {
        var o = try JSONValue(RunSummary())
        o["descent"] = .double(411.123456789)
        o["fromALaterVersion"] = .string("x")
        let data = try JSONEncoder().encode(o)
        let yes = try XCTUnwrap(StoredRun.summary(data, confirmed: true))
        var read = try JSONDecoder().decode(JSONValue.self, from: yes)
        XCTAssertEqual(read["confirmed"], .bool(true))
        read["confirmed"] = nil
        XCTAssertEqual(read, o)
        let undone = try XCTUnwrap(StoredRun.summary(yes, confirmed: nil))
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: undone), o)
    }

    /// A summary that cannot be read counts only after a clear answer, and the answer is kept with the old bytes.
    func testDamagedSummaryNeverTurnsAnAnswerAround() throws {
        var columns = RunSummary()
        columns.turnCount = 4; columns.maxEdge = 40; columns.distance = 600; columns.descent = 110; columns.msi = 110
        XCTAssertTrue(columns.countsInTotals)
        func broken(_ change: (inout JSONValue) -> Void) throws -> Data {
            var o = try JSONValue(columns)
            o["turnCount"] = .string("?")
            change(&o)
            return try JSONEncoder().encode(o)
        }
        let no = StoredRun.remains(try broken { $0["confirmed"] = .bool(false) }, columns: columns)
        XCTAssertFalse(no.countsInTotals); XCTAssertFalse(no.needsConfirmation)
        let yes = StoredRun.remains(try broken { $0["confirmed"] = .bool(true) }, columns: RunSummary())
        XCTAssertTrue(yes.countsInTotals)
        let phone = StoredRun.remains(try broken { $0["phone"] = .object(["manual": .string("?")]) }, columns: columns)
        XCTAssertNotNil(phone.phone); XCTAssertFalse(phone.countsInTotals); XCTAssertFalse(phone.measured)
        XCTAssertNil(StoredRun.remains(try broken { $0["phone"] = .null }, columns: columns).phone)

        let half = try JSONEncoder().encode(columns).dropLast(20)
        for data in [Data(), Data([1, 2]), Data("[]".utf8), Data(half), try broken { _ in }] {
            XCTAssertNil(StoredRun.summary(data))
            let open = StoredRun.remains(data, columns: columns)
            XCTAssertEqual(open.damaged, true)
            XCTAssertTrue(open.needsConfirmation); XCTAssertFalse(open.countsInTotals)
            XCTAssertNil(open.altoIQ); XCTAssertFalse(open.rated); XCTAssertEqual(open.descent, 110)
            XCTAssertEqual(try open.known()["status"], .string("unconfirmed"))
            var stored = data
            for answer in [true, false, nil, true] {
                stored = try XCTUnwrap(StoredRun.summary(stored, confirmed: answer))
                XCTAssertNil(StoredRun.summary(stored), "still damaged")
                let s = StoredRun.remains(stored, columns: columns)
                XCTAssertEqual(s.confirmed, answer); XCTAssertEqual(s.countsInTotals, answer == true)
                XCTAssertNil(s.altoIQ)
                let o = try JSONDecoder().decode(JSONValue.self, from: stored)
                if case .string(let old)? = o["damaged"] { XCTAssertEqual(Data(base64Encoded: old), data) } else { XCTAssertEqual(o["turnCount"], .string("?")) }
            }
        }
    }

    func testAProfileThatCannotBeReadIsNoEmptyOne() throws {
        var m = CoachMemory(); m.runsTotal = 11
        let data = try XCTUnwrap(StoredMemory.data(m)), other = try XCTUnwrap(StoredMemory.data(CoachMemory()))
        for (rows, expected, save) in [([], .absent, true), ([Data()], .absent, true), ([data], .usable(m), true), ([data, data], .usable(m), true),
                                       ([Data([1])], .undecodable, false), ([data, other], .ambiguous, false), (nil, .inaccessible, false)] as [([Data]?, StoredMemory, Bool)] {
            let found = StoredMemory(rows)
            XCTAssertEqual(found, expected)
            XCTAssertEqual(found.maySave, save); XCTAssertEqual(found.problem == nil, save)
            XCTAssertEqual(found.memory.runsTotal, expected == .usable(m) ? 11 : 0)
        }
        m.targets.rollRate.value = .nan
        XCTAssertNil(StoredMemory.data(m), "the old bytes stay")
    }

    func testExportMarksDescentsThatDoNotCount() throws {
        for (answer, status) in [(nil, "unconfirmed"), (false, "rejected"), (true, "counted")] as [(Bool?, String)] {
            var s = RunSummary()
            s.descent = 411; s.topSpeed = 20; s.distance = 5000; s.confirmed = answer
            let e = RunExport(start: Date(timeIntervalSince1970: 0), summary: s, track: [point(edge: 0)], turns: [])
            XCTAssertEqual(try csv(e).map(\.last), ["run_status", status])
            XCTAssertEqual(try s.known()["status"], .string(status))
            XCTAssertEqual(String(decoding: try e.data("gpx"), as: UTF8.self).contains("<desc>\(status)</desc>"), answer != true)
            let d = JSONDecoder()
            d.dateDecodingStrategy = .iso8601
            XCTAssertEqual(try d.decode(RunExport.self, from: e.data("json")).summary, s)
        }
    }

    // MARK: export

    /// A run with a gap has points with and without angles.
    func testEachPointSaysWhetherItsAngleIsKnown() throws {
        var s = RunSummary()
        s.hasGap = true; s.maxEdge = 45
        XCTAssertTrue(s.measured)
        var half = point(edge: 0)
        half.edgeRight = 33
        let e = RunExport(start: Date(timeIntervalSince1970: 0), summary: s, track: [point(edge: 0), half, point(edge: 31)], turns: [])
        XCTAssertEqual(try csv(e).dropFirst().map { Array($0[6...7]) }, [["", ""], ["", "33.0"], ["31.0", "31.0"]])
        guard case .array(let track)? = try e.known()["track"] else { return XCTFail("no track") }
        XCTAssertEqual(track.map { $0["edgeLeft"] }, [.null, .null, .int(31)])
        XCTAssertEqual(track.map { $0["edgeRight"] }, [.null, .int(33), .int(31)])
    }

    func testUnknownPointsAreEmptyInCSVAndGPX() throws {
        var s = RunSummary()
        s.hasGap = true; s.maxEdge = 45
        let e = RunExport(start: Date(timeIntervalSince1970: 0), summary: s, track: [point(edge: 0, speed: -1, alt: 0), later(point(edge: 31), 1)], turns: [])
        let rows = try csv(e)
        XCTAssertEqual(rows[1].count, rows[0].count)
        XCTAssertEqual(Array(rows[1][4...7]), ["", "", "", ""])
        XCTAssertEqual(Array(rows[2][4...7]), ["1500.0", "9.0", "31.0", "31.0"])
        let gpx = String(decoding: try e.data("gpx"), as: UTF8.self)
        XCTAssertFalse(gpx.contains("<ele>0"))
        XCTAssertTrue(gpx.contains("<ele>1500.0</ele>"))
    }

    /// No turn was reliable, so the angles in between are no measurements either, although the points have some.
    func testRunThatWasNotMeasuredExportsNoAngles() throws {
        var m = TurnMetrics()
        m.duration = 2; m.maxEdge = 41; m.rollRate = 80; m.reliable = false
        var s = RunSummary(turns: [m])
        s.topSpeed = 9; s.distance = 100
        XCTAssertFalse(s.measured)
        let e = RunExport(start: Date(timeIntervalSince1970: 0), summary: s, track: [point(edge: 41)], turns: [m])
        let row = try csv(e)[1]
        XCTAssertEqual(Array(row[4...8]), ["1500.0", "9.0", "", "", "1.1"])
        let o = try e.known()
        guard case .array(let track)? = o["track"], case .array(let turns)? = o["turns"] else { return XCTFail("no lists") }
        XCTAssertEqual(track[0]["edgeLeft"], .null)
        XCTAssertEqual(track[0]["edgeRight"], .null)
        XCTAssertEqual(turns[0]["maxEdge"], .null)
        XCTAssertEqual(turns[0]["rollRate"], .null)
        XCTAssertEqual(turns[0]["duration"], .int(2))
    }

    /// Unknown speed is stored as a negative number or NaN, unknown height as 0 or NaN. Standing still is a measurement.
    func testUnknownSpeedAndHeightAreNeverZero() throws {
        var s = RunSummary()
        s.maxEdge = 45; s.turnCount = 1; s.distance = 300; s.topSpeed = -1; s.descent = 0
        var m = TurnMetrics()
        m.duration = 2; m.maxEdge = 40; m.reliable = true       // turning at speed 0 means that no speed was known
        let track = [point(edge: 30, speed: -1, alt: 0), later(point(edge: 30, speed: .nan, alt: .nan), 1), later(point(edge: 30, speed: 0, alt: -3), 2)]
        let e = RunExport(start: Date(timeIntervalSince1970: 0), summary: s, track: track, turns: [m])
        XCTAssertEqual(try csv(e)[1...3].map { Array($0[4...5]) }, [["", ""], ["", ""], ["-3.0", "0.0"]])
        let gpx = String(decoding: try e.data("gpx"), as: UTF8.self)
        XCTAssertEqual(gpx.components(separatedBy: "<ele>").count - 1, 1)
        let o = try JSONDecoder().decode(JSONValue.self, from: e.data("json"))
        guard case .array(let points)? = o["track"], case .array(let turns)? = o["turns"] else { return XCTFail("no lists") }
        XCTAssertEqual(points.map { $0["speed"] }, [.null, .null, .int(0)])
        XCTAssertEqual(points.map { $0["alt"] }, [.null, .null, .int(-3)])
        XCTAssertEqual(o["summary"]?["topSpeed"], .null)
        XCTAssertEqual(o["summary"]?["distance"], .int(300))
        XCTAssertEqual(o["summary"]?["descent"], .null)
        XCTAssertEqual(turns[0]["speed"], .null)
        XCTAssertEqual(turns[0]["maxEdge"], .int(40))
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
