import XCTest
@testable import MosFusion
import MosMapCore
@testable import MosCoachCore

final class PisteProgressTests: XCTestCase {
    // piste 1 runs north, piste 2 runs beside it 500 m east
    private let json = """
    {"areas":[{"n":"Berg","lon":12.2,"lat":47.5}],
     "pistes":[{"n":"Hohe Salve","r":"1","k":"easy","a":0,"p":[[12.2,47.5,12.2,47.51]]},
               {"n":"Ost","r":"2","k":"easy","a":0,"p":[[12.207,47.5,12.207,47.51]]}],
     "lifts":[]}
    """
    private func directory() throws -> PisteDirectory { try PisteDirectory(json: Data(json.utf8)) }

    /// One position a second, 10 m north each.
    private func track(lon: Double = 12.2, seconds: Int = 40, from lat: Double = 47.501) -> [TrackPoint] {
        (0...seconds).map {
            TrackPoint(t: Double($0), lat: lat + Double($0) * 10 / 111_195, lon: lon, speed: 10, alt: 0,
                       edgeLeft: 0, edgeRight: 0, g: 1, accuracy: 5)
        }
    }

    private func turns(_ n: Int = 8, from start: Double = 5, surface: Surface? = .hard, uneven: Bool? = false,
                       similarity: (Int) -> Double = { _ in 80 }) -> [TurnMetrics] {
        (0..<n).map { i in
            var t = TurnMetrics()
            t.start = start + 2 * Double(i)
            t.duration = 2
            t.isRight = i % 2 == 0
            t.maxEdge = 40
            t.reliable = true
            t.edgeSimilarity = similarity(i)
            t.parallelism = 90
            t.earlyEdging = 70
            t.quality = TurnQuality(balance: 80, edging: 70, rotary: 60, rhythm: 90)
            t.prediction = SwingPrediction(kind: .short, confidence: 90, styleConfidence: 90, cleanConfidence: 90,
                                           surface: surface, surfaceConfidence: surface == nil ? nil : 90, grade: nil,
                                           highBand: 0, chopped: uneven)
            return t
        }
    }

    private func input(_ day: Int, id: String? = nil, turns: [TurnMetrics]? = nil, track: [TrackPoint]? = nil,
                       noted: Set<SkiDayNote.Snow> = []) -> PisteRunInput {
        let turns = turns ?? self.turns()
        var summary = RunSummary(turns: turns)
        summary.confirmed = true
        return PisteRunInput(id: id ?? "run\(day)", start: Date(timeIntervalSince1970: 1_800_000_000 + Double(day) * 86_400),
                             summary: summary, turns: turns.map { StoredRun.data($0) },
                             track: StoredRun.data(track ?? self.track()), notedSnow: noted)
    }

    private func history(_ runs: [PisteRunInput], _ piste: Int = 0) throws -> PisteHistory? {
        PisteProgress.histories(runs, directory: try directory())[piste]
    }

    func testSixRunsGiveTwoGroupsThatShareNoRun() throws {
        let h = try XCTUnwrap(history((1...7).map { input($0) }))
        XCTAssertEqual(h.groups.count, 1)
        XCTAssertNil(h.notEnough)
        let c = try XCTUnwrap(h.groups[0].comparison(.iq))
        XCTAssertEqual(c.earlier.runs.map(\.id), ["run1", "run2", "run3"])
        XCTAssertEqual(c.latest.runs.map(\.id), ["run5", "run6", "run7"])
        XCTAssertEqual(c.change, 0)
        XCTAssertEqual(h.groups[0].comparison(.edging)?.latest.median, 70)
        XCTAssertEqual(h.groups[0].context.version, AltoScore.currentVersion)
    }

    func testFiveRunsAndOneRunTwiceAreNotEnough() throws {
        let h = try XCTUnwrap(history((1...5).map { input($0) } + [input(6, id: "run5")]))
        XCTAssertNil(h.groups[0].comparison(.iq))
        XCTAssertEqual(h.groups[0].samples.count, 5)
        XCTAssertTrue(h.notEnough?.contains("The most you have is 5.") == true)
    }

    func testSnowStyleAndNoteAreNeverMixed() throws {
        var runs = (1...3).map { input($0) }
        runs += (4...6).map { input($0, turns: turns(surface: .ice)) }
        runs += (7...9).map { input($0, noted: [.hard]) }
        let h = try XCTUnwrap(history(runs))
        XCTAssertEqual(h.groups.map(\.samples.count), [3, 3, 3])
        XCTAssertEqual(Set(h.groups.map(\.context.snow)), [.noted(.hard), .estimated("Ice"), .estimated("Firm snow")])
        XCTAssertTrue(h.groups.allSatisfy { $0.comparison(.iq) == nil })
    }

    func testScoreVersionsStayApart() throws {
        let old = (1...3).map { day -> PisteRunInput in
            let now = input(day)
            var summary = now.summary
            // as stored by the version before: the version sits in the score
            var json = String(decoding: StoredRun.data(summary), as: UTF8.self)
            json = json.replacingOccurrences(of: AltoScore.currentVersion, with: "alto-iq.best8.2")
            summary = try! JSONDecoder().decode(RunSummary.self, from: Data(json.utf8))
            return PisteRunInput(id: now.id, start: now.start, summary: summary, turns: now.turns, track: now.track, notedSnow: [])
        }
        let h = try XCTUnwrap(history(old + (4...6).map { input($0) }))
        XCTAssertEqual(h.groups.map(\.samples.count), [3, 3])
        XCTAssertTrue(h.groups[1].context.title.hasSuffix("older score version"))
        XCTAssertNotNil(h.notEnough)
    }

    func testUnknownSnowTerrainAndScoreStayOut() throws {
        let h = try XCTUnwrap(history([
            input(1, turns: turns(surface: nil)),
            input(2, noted: [.hard, .ice]),
            input(3, turns: turns(uneven: nil)),
            input(4, turns: turns(6)),
        ]))
        XCTAssertTrue(h.groups.isEmpty)
        XCTAssertEqual(h.excluded, [.unknownSnow: 2, .unknownTerrain: 1, .noScore: 1])
    }

    func testTheWholeScoredStretchHasToLieOnThePiste() throws {
        let d = try directory()
        XCTAssertEqual(d.pisteOfWhole(track(), from: 5, to: 21), 0)
        // leaves the piste for the other one in the middle of the window
        var changed = track()
        for i in 12...40 { changed[i].lon = 12.207 }
        XCTAssertNil(d.pisteOfWhole(changed, from: 5, to: 21))
        // one bad position, a hole, and a window that the track does not cover
        var bad = track(); bad[10].accuracy = 80
        XCTAssertNil(d.pisteOfWhole(bad, from: 5, to: 21))
        XCTAssertNil(d.pisteOfWhole(track().filter { !(9...14).contains($0.t) }, from: 5, to: 21))
        XCTAssertNil(d.pisteOfWhole(track(seconds: 15), from: 5, to: 21))
        var long = self.track(seconds: 60); long[10].accuracy = 80      // the run still followed the piste
        let h = try XCTUnwrap(history([input(1, track: long)]))
        XCTAssertEqual(h.excluded, [.notWhollyOnPiste: 1])
    }

    func testAnswersOnlyLookBack() throws {
        let d = try directory()
        XCTAssertEqual(PisteQuestion.parse("Which piste should I ski now?"), .live)
        XCTAssertEqual(PisteQuestion.parse("Auf welcher Piste bin ich besser geworden?"), .progress(style: nil, metric: .iq))
        XCTAssertEqual(PisteQuestion.parse("Did I improve my parallel technique on a slope?"), .progress(style: .skidded, metric: .iq))
        XCTAssertNil(PisteQuestion.parse("How did I ski today?"))
        XCTAssertNil(PisteQuestion.parse("How do I get better on this slope?"))
        XCTAssertNil(PisteQuestion.parse("What should I improve?"))

        let q = PisteQuestion.progress(style: nil, metric: .iq)
        let few = PisteProgress.histories((1...4).map { input($0) }, directory: d)
        XCTAssertTrue(q.answer("Did I improve on a piste?", histories: few, directory: d).contains("with 4."))
        let enough = PisteProgress.histories((1...6).map { input($0) }, directory: d)
        let text = q.answer("Did I improve on piste 1?", histories: enough, directory: d)
        XCTAssertTrue(text.contains("1 · Hohe Salve (Berg)"), text)
        XCTAssertTrue(text.contains("no change"), text)
        XCTAssertTrue(q.answer("", histories: [:], directory: d).hasPrefix("Not enough data."))
        XCTAssertTrue(PisteQuestion.live.answer("", histories: enough, directory: d).contains("don't recommend a route"))
    }

    func testHalvesNeedFourUnbrokenTurnsEach() {
        let eight = turns { $0 < 4 ? 80 : 60 }
        let h = SegmentHalves(eight, metric: .similarity)
        XCTAssertEqual(h?.first, 80)
        XCTAssertEqual(h?.second, 60)
        XCTAssertEqual(h?.firstTurns, 4)
        XCTAssertNil(SegmentHalves(turns(7), metric: .similarity))
        var gap = turns(10); for i in 5..<10 { gap[i].start += 5 }
        XCTAssertNil(SegmentHalves(gap, metric: .similarity))
        var unknown = eight; unknown[2].reliable = false
        XCTAssertNil(SegmentHalves(unknown, metric: .similarity))
        XCTAssertNil(SegmentHalves(eight, metric: .angle))
    }

    func testBootNotesNameTheEstimates() {
        for metric in [Metric.centered, .angle, .early, .parallel, .similarity, .rotation] {
            XCTAssertTrue(metric.bootNote?.hasPrefix("Boot estimate") == true, metric.rawValue)
        }
    }
}
