import MosFusion
import XCTest
@testable import MosCoachCore

/// Independent check (P60) of alto/integration b96277b. Every test states the behaviour the app promises.
/// The ones named in QA_REPORT.md fail until the package named there has fixed the cause. All values are made up.
final class QACoachTests: XCTestCase {
    private func boots(gps: Bool = true, reliable: Int = 10) -> RunSummary {
        var turns = (0..<10).map { i -> TurnMetrics in
            var m = TurnMetrics()
            m.start = Double(i) * 2; m.duration = 2; m.isRight = i % 2 == 0
            m.maxEdge = 40; m.speed = gps ? 10 : 0; m.reliable = i < reliable
            return m
        }
        turns.sort { $0.start < $1.start }
        var s = RunSummary(turns: turns)
        s.start = 0; s.end = 20
        s.topSpeed = gps ? 12 : 0; s.distance = gps ? 200 : 0; s.descent = gps ? 60 : 0
        return s
    }
    private func point(_ t: Double) -> TrackPoint {
        TrackPoint(t: t, lat: 47, lon: 12, speed: 10, alt: 1500, edgeLeft: 41, edgeRight: 39, g: 1.2)
    }

    // MARK: unknown is not 0

    /// QA-05. A run without any position has no top speed.
    func testChatDoesNotCallAnUnknownSpeedZero() {
        let text = CoachChat.answer("How fast was I?", runs: [boots(gps: false)], memory: CoachMemory())
        XCTAssertFalse(text.contains(" 0 km/h"), text)
    }

    /// QA-05. The same for the height, without a barometer and without a position.
    func testChatDoesNotCallAnUnknownHeightZero() {
        let text = CoachChat.answer("How was my day?", runs: [boots(gps: false)], memory: CoachMemory())
        XCTAssertFalse(text.contains(" 0 vertical"), text)
    }

    /// QA-05. The spoken answer to "How was my last run?".
    func testSpokenReportDoesNotCallAnUnknownSpeedZero() {
        let text = CoachCommand.report(boots(gps: false))
        XCTAssertFalse(text.contains("speed 0 "), text)
    }

    /// QA-06. No turn of this run was reliable, so its angles are no measurement. The app shows none, the export must not either.
    func testExportHidesAnglesOfAnUnmeasuredRun() throws {
        let s = boots(reliable: 0)
        XCTAssertFalse(s.measured)
        XCTAssertNil(point(1).edges(measured: s.measured).left)
        let export = RunExport(start: Date(timeIntervalSince1970: 0), summary: s, track: [point(1)], turns: [])
        let row = String(decoding: try export.data("csv"), as: UTF8.self).split(separator: "\n")[1].components(separatedBy: ",")
        XCTAssertEqual(row[6], "", "left edge in the CSV")
        XCTAssertEqual(row[7], "", "right edge in the CSV")
    }

    // MARK: safety while skiing

    private func turn(_ i: Int, speed: Double) -> TurnMetrics {
        var m = TurnMetrics()
        m.start = Double(i) * 2; m.duration = 2; m.isRight = i % 2 == 0; m.reliable = true
        m.maxEdge = 45; m.earlyEdging = 80; m.transitionMS = 200; m.syncMS = 40; m.speed = speed; m.backseat = true
        return m
    }

    /// QA-01. The coach is silent above 17 m/s. A turn without a known speed (0 while turning) may be that fast.
    func testUnknownSpeedIsSilence() {
        var c = RideCoach()
        let spoken = (0..<30).compactMap { i -> VoiceEvent? in let m = turn(i, speed: 0); return c.turn(m, now: m.end + 0.1) }
        XCTAssertTrue(spoken.isEmpty, "\(spoken)")
    }

    /// Whatever arrives in whatever order: never two announcements at once, nothing while the phase is uncertain.
    func testNeverTwoAnnouncementsAtOnce() {
        var g = SpeechGate(), random = SystemRandomNumberGenerator(), playing: Int?, now = 0.0
        func check(_ s: SpeechGate.Step) {
            if s.stop { XCTAssertNotNil(playing); playing = nil }
            if let item = s.start { XCTAssertNil(playing, "second announcement"); playing = item.ticket }
            XCTAssertEqual(g.active?.ticket, playing)
        }
        let phases: [VoicePhase] = [.ride, .lift, .stopped, .uncertain]
        let sets: [Set<VoicePhase>] = [[.ride], [.lift, .stopped], [.lift], [.ride, .lift, .stopped]]
        let priorities: [VoicePriority] = [.system, .answer]
        for _ in 0..<20_000 {
            now += Double.random(in: 0...3, using: &random)
            switch Int.random(in: 0..<10, using: &random) {
            case 0...4: check(g.submit([.speech("x")], priority: priorities.randomElement(using: &random)!,
                                       phases: sets.randomElement(using: &random)!, patience: 4, now: now))
            case 5, 6:
                let done = playing
                playing = nil           // the player is through and only then says so
                check(g.finished(done ?? 0, now: now))
            case 7: check(g.enter(phases.randomElement(using: &random)!, now: now))
            case 8: check(g.hold(.interruption, now: now))
            default: g.release(.interruption)
            }
            if g.phase == .uncertain { XCTAssertNil(playing) }
        }
    }

    // MARK: old runs

    /// Written by the unchanged packages of 2.8 (6bbef25) and 2.9 (3d1843a), byte for byte the same in both. Made-up signal.
    private let oldSummary = #"{"backseatShare":0,"descent":111,"distance":418.78584000020254,"earlyEdging":70.00000000000004,"edgeSimilarity":100,"end":39.99,"forwardShare":0,"gPeak":1,"maxEdge":40,"medianEdge":40,"medianEdgeLeftTurns":40,"medianEdgeRightTurns":40,"msi":107,"parallelism":100,"quality":{"balance":100,"edging":65.4974159517027,"rhythm":96.85384615384599,"rotary":100},"rollRate":125.64303631250803,"rough":false,"start":2,"sub":{"balance":50,"dynamics":0,"early":70.00000000000004,"edge":55.55555555555556,"parallel":100,"rhythm":99.6837951268034,"similarity":100},"topSpeed":11,"turnCount":39}"#
    private let oldTurn = #"{"aFrame":false,"backseat":false,"consistency":99.99999999999964,"drift":false,"duration":0.9999999999999982,"earlyEdging":70.00000000000011,"edgeDifference":0,"edgeReversal":1.4210854715202004e-14,"edgeSimilarity":100,"forwardMove":false,"gIntegral":0.9900000000000002,"gPeak":1,"isRight":false,"lateralJerk":0,"lean":0,"maxEdge":40,"maxEdgeInside":40,"parallelism":100,"pitchScatter":0,"prediction":{"confidence":47,"highBand":0,"kind":"Mittelradius"},"quality":{"balance":100,"edging":65.5,"rhythm":96.99999999999979,"rotary":100},"reliable":true,"rollRate":125.64303631250803,"rotationDPS":0,"speed":11,"start":11.000000000000002,"syncMS":0,"syncRMS":0,"timeTo80":0.29999999999999893,"transitionMS":180,"wedge":false}"#
    private let oldTrack = "Ac3MzMzMzABA2jwOg/l/R0AAAAAAAAAoQAAAAAAAAAAAAAAAAAAAMEEAQPlEWMVFQVjFRUEAAIA/zczMPQAAAAAAAAAAAAAwQQBA+UReF7xBXhe8QQAAgD89Clc+AAAAAAAAAAAAADBBAED5RDhVBEI4VQRCAACAPw=="

    func testOldRunsStayReadable() throws {
        let s = try JSONDecoder().decode(RunSummary.self, from: Data(oldSummary.utf8))
        XCTAssertEqual(s.turnCount, 39)
        XCTAssertEqual(s.descent, 111)
        XCTAssertEqual(s.maxEdge, 40)
        XCTAssertTrue(s.measured)
        XCTAssertNil(s.hasGap)
        XCTAssertEqual(try XCTUnwrap(s.quality).edging, 65.4974159517027, accuracy: 1e-9)
        let m = try JSONDecoder().decode(TurnMetrics.self, from: Data(oldTurn.utf8))
        XCTAssertEqual(m.maxEdge, 40)
        XCTAssertEqual(m.reliable, true)
        XCTAssertEqual(m.prediction?.kind.rawValue, "Mittelradius")
        let track = try XCTUnwrap(TrackCodec.decode(try XCTUnwrap(Data(base64Encoded: oldTrack))))
        XCTAssertEqual(track.count, 3)
        XCTAssertEqual(track[0].t, 2.1, accuracy: 1e-6)
        XCTAssertEqual(track[0].speed, 11)
        XCTAssertEqual(track[0].alt, 1994)
        XCTAssertEqual(track[2].edgeLeft, 33.083, accuracy: 1e-3)
        XCTAssertNil(track[0].fixTime)
        let export = RunExport(start: Date(timeIntervalSince1970: 0), summary: s, track: track, turns: [m])
        for format in ["csv", "json", "gpx"] { XCTAssertFalse(try export.data(format).isEmpty, format) }
    }
}
