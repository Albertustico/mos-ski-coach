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
        XCTAssertNil(h.notEnough(.iq))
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
        XCTAssertTrue(h.notEnough(.iq)?.contains("The most you have is 5.") == true)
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

    func testASeasonOnOnePisteListsItsRunsAndItsBestScore() throws {
        var damaged = input(3)
        var summary = damaged.summary
        summary.damaged = true
        damaged = PisteRunInput(id: "damaged", start: damaged.start, summary: summary, turns: damaged.turns, track: damaged.track, notedSnow: [])
        let directory = try directory()
        let matches = [input(1), input(2, turns: turns(3)), damaged, input(4, track: track(lon: 12.207))]
            .compactMap { PisteProgress.Match($0, directory: directory) }
        let year = SeasonCalendar.year(of: input(1).start)
        let season = PisteSeason(matches, piste: 0, season: year)
        XCTAssertEqual(season.runs.map(\.id), ["run2", "run1"])
        XCTAssertNil(season.runs[0].score)      // three turns give no Alto:IQ
        XCTAssertEqual(season.best, season.runs[1].score)
        XCTAssertNotNil(season.best)
        XCTAssertEqual(PisteSeason(matches, piste: 1, season: year).runs.map(\.id), ["run4"])
        XCTAssertTrue(PisteSeason(matches, piste: 0, season: year - 1).runs.isEmpty)
        XCTAssertNil(PisteSeason(matches, piste: 0, season: year - 1).best)
    }

    func testScoreVersionsStayApart() throws {
        let old = (1...3).map { day -> PisteRunInput in
            let now = input(day)
            var summary = now.summary
            // as stored by the version before: the version sits in the score
            var json = String(decoding: StoredRun.data(summary), as: UTF8.self)
            json = json.replacingOccurrences(of: AltoScore.currentVersion, with: "alto-iq.best8.2")
            // and that version took the mean of the rhythm
            var object = try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
            var score = object["score"] as! [String: Any], quality = score["quality"] as! [String: Any]
            quality["rhythm"] = 90; score["quality"] = quality; object["score"] = score
            summary = try! JSONDecoder().decode(RunSummary.self, from: JSONSerialization.data(withJSONObject: object))
            return PisteRunInput(id: now.id, start: now.start, summary: summary, turns: now.turns, track: now.track, notedSnow: [])
        }
        let h = try XCTUnwrap(history(old + (4...6).map { input($0) }))
        XCTAssertEqual(h.groups.map(\.samples.count), [3, 3])
        XCTAssertTrue(h.groups[1].context.title.hasSuffix("older score version"))
        XCTAssertNotNil(h.notEnough(.iq))
    }

    /// Scored turns 2 to 9 on firm snow (5) and ice (3), then two more on ice. Two of the firm ones cannot be read.
    func testAnUnreadableTurnDoesNotMoveTheScoredWindow() throws {
        var all = turns(12)
        for i in [7, 8, 9, 10, 11] { all[i].prediction = turns(1, surface: .ice)[0].prediction }
        for i in [0, 1, 10, 11] { all[i].quality?.balance = 0 }
        let whole = input(1, turns: all)
        XCTAssertEqual(whole.summary.score?.firstTurn, 2)
        func damaged(_ at: [Int], noted: Set<SkiDayNote.Snow> = []) -> PisteRunInput {
            var stored = whole.turns
            for i in at { stored[i] = Data("{".utf8) }
            return PisteRunInput(id: whole.id, start: whole.start, summary: whole.summary, turns: stored, track: whole.track, notedSnow: noted)
        }
        XCTAssertEqual(try history([whole])?.groups.first?.context.snow, .estimated("Firm snow"))
        // before the window: the same 8 turns are still there
        XCTAssertEqual(try history([damaged([0, 1])])?.groups.first?.context.snow, .estimated("Firm snow"))
        // in the window: turns that were not scored must not take their place
        let lost = try XCTUnwrap(history([damaged([2, 3])]))
        XCTAssertTrue(lost.groups.isEmpty)
        XCTAssertEqual(lost.excluded, [.unknownSnow: 1])
        // what the rider noted needs no turns
        XCTAssertEqual(try history([damaged([2, 3], noted: [.ice])])?.groups.first?.context.snow, .noted(.ice))
    }

    /// Eight turns in the time of the score are not enough, they have to be the ones it was made from (ASTRA 7d6f28b, piste).
    func testOnlyTheScoredTurnsTellTheSnow() throws {
        let whole = input(1, turns: turns(10))
        func changed(_ at: Int = 3, noted: Set<SkiDayNote.Snow> = [], _ change: (inout TurnMetrics) -> Void) throws -> PisteHistory? {
            var rows = turns(10); change(&rows[at])
            return try history([PisteRunInput(id: whole.id, start: whole.start, summary: whole.summary, turns: rows.map { StoredRun.data($0) },
                                              track: whole.track, notedSnow: noted)])
        }
        XCTAssertEqual(try changed { _ in }?.groups.first?.context.snow, .estimated("Firm snow"))
        let changes: [(inout TurnMetrics) -> Void] = [{ $0.start += 0.02 }, { $0.reliable = false }, { $0.quality = nil }]
        for (i, change) in changes.enumerated() {
            let h = try XCTUnwrap(changed { change(&$0) })
            XCTAssertTrue(h.groups.isEmpty, "\(i)")
            XCTAssertEqual(h.excluded, [.unknownSnow: 1], "\(i)")
            XCTAssertEqual(try changed(noted: [.ice], { change(&$0) })?.groups.first?.context.snow, .noted(.ice), "\(i)")
            XCTAssertEqual(try changed(9, { change(&$0) })?.groups.first?.context.snow, .estimated("Firm snow"), "after the window \(i)")
        }
    }

    func testCopiesAndEqualTimesCountTheSameInAnyOrder() throws {
        func long(_ rows: [TurnMetrics]) -> [TurnMetrics] {
            rows.map { var t = $0; t.prediction?.kind = .gs; t.quality = TurnQuality(balance: 50, edging: 50, rotary: 50, rhythm: 50); return t }
        }
        let directory = try directory(), empty = input(1, turns: turns(3))
        // a and b end the season at the same moment in different styles, and run1 is there twice, once without its score
        let runs = [input(1), empty, input(2, id: "a"), input(2, id: "b", turns: long(turns()))]
        let matches = runs.compactMap { PisteProgress.Match($0, directory: directory) }
        XCTAssertEqual(matches.count, 4)
        let year = SeasonCalendar.year(of: runs[0].start)
        for order in [[0, 1, 2, 3], [3, 2, 1, 0], [1, 3, 0, 2], [2, 0, 3, 1]] {
            let list = order.map { matches[$0] }, season = PisteSeason(list, piste: 0, season: year)
            XCTAssertEqual(season.runs.map(\.id), ["b", "a", "run1"], "\(order)")
            XCTAssertNotNil(season.runs[2].score, "\(order)")
            XCTAssertEqual(season.best, season.runs[0].score, "\(order)")
            XCTAssertNotEqual(season.runs[0].score, season.runs[1].score)
            XCTAssertEqual(season.style, .long)
            let groups = try XCTUnwrap(PisteProgress.histories(list)[0]).groups
            XCTAssertEqual(groups.map(\.samples.count).sorted(), [1, 2], "\(order)")
        }
    }

    /// The snow is noted: turns that do not fit the damaged score any more cannot tell it.
    func testDamagedValuesStayOutAndAreNotCounted() throws {
        let runs = (1...6).map { day -> PisteRunInput in
            let now = input(day, noted: [.ice])
            guard day < 3 else { return now }
            var json = try! JSONSerialization.jsonObject(with: StoredRun.data(now.summary)) as! [String: Any]
            var score = json["score"] as! [String: Any], quality = score["quality"] as! [String: Any]
            quality["edging"] = day == 1 ? 1e100 : -50
            score["quality"] = quality; json["score"] = score
            let summary = try! JSONDecoder().decode(RunSummary.self, from: JSONSerialization.data(withJSONObject: json))
            return PisteRunInput(id: now.id, start: now.start, summary: summary, turns: now.turns, track: now.track, notedSnow: [.ice])
        }
        let h = try XCTUnwrap(history(runs))
        XCTAssertEqual(h.groups[0].samples.count, 6)
        XCTAssertEqual(h.groups[0].count(.edging), 4)
        XCTAssertNotNil(h.groups[0].comparison(.iq))
        XCTAssertNil(h.groups[0].comparison(.edging))
        XCTAssertNil(h.notEnough(.iq))
        XCTAssertTrue(h.notEnough(.edging)?.contains("The most you have is 4.") == true)
        // a run from before the score had a version
        var old = RunSummary(); old.maxEdge = 40
        old.quality = TurnQuality(balance: 80, edging: 70, rotary: 60, rhythm: 90)
        XCTAssertNotNil(old.altoIQ)
        old.quality?.balance = 1e100
        XCTAssertNil(old.altoIQ)
    }

    func testAQuestionAboutOnePisteIsNeverAnsweredWithAnother() throws {
        let d = try PisteDirectory(json: Data("""
        {"areas":[{"n":"Berg","lon":12.2,"lat":47.5},{"n":"Tal","lon":13,"lat":47}],
         "pistes":[{"n":"Panorama","r":"1","k":"easy","a":0,"p":[[12.2,47.5,12.2,47.51]]},
                   {"n":"Sunshine","r":"2","k":"easy","a":0,"p":[[12.207,47.5,12.207,47.51]]},
                   {"n":"Panorama Nord","r":"3","k":"easy","a":0,"p":[[12.214,47.5,12.214,47.51]]},
                   {"n":"Panorama","r":"1","k":"easy","a":1,"p":[[13,47,13,47.01]]},
                   {"n":"Piste","r":"","k":"easy","a":1,"p":[[13.1,47,13.1,47.01]]},
                   {"n":"6","r":"6","k":"easy","a":1,"p":[[13.2,47,13.2,47.01]]}],
         "lifts":[]}
        """.utf8))
        let q = PisteQuestion.progress(style: nil, metric: .iq)
        func ask(_ text: String, _ h: [Int: PisteHistory]) -> String { q.answer(text, histories: h, directory: d) }
        let one = PisteProgress.histories((1...6).map { input($0) }, directory: d)
        XCTAssertEqual(Array(one.keys), [0])
        XCTAssertTrue(ask("Did I improve on the Panorama piste?", one).hasPrefix("1 · Panorama (Berg)"))
        for text in ["Did I improve on the Sunshine piste?", "Bin ich auf der Piste 2 besser geworden?", "Did I improve on the Panorama Nord piste?",
                     "Did I improve on the Panorama piste in Tal?", "Did I improve on slope 6?", "Did I improve on piste 99?"] {
            let answer = ask(text, one)
            XCTAssertFalse(answer.contains("median"), answer)
            XCTAssertFalse(answer.contains("Panorama (Berg)"), answer)
        }
        XCTAssertTrue(ask("Did I improve on the Sunshine piste?", one).contains("clearly followed 2 · Sunshine (Berg)."))
        XCTAssertTrue(ask("Did I improve on piste 99?", one).contains("can't find a piste 99"))
        // a question about all pistes stays one, also with other numbers in it, and a name nobody knows is said to be unknown
        for text in [PisteQuestion.suggestion, "Auf welcher Piste bin ich besser geworden?", "Did I improve on a piste in my last 6 runs?"] {
            XCTAssertTrue(ask(text, one).hasPrefix("1 · Panorama (Berg)"), ask(text, one))
        }
        XCTAssertTrue(ask("Did I improve on the Moonlight piste?", one).hasPrefix("I found no piste name"))
        // the same name in two areas: both are listed on their own, or the one that is asked for
        var two = one
        let there = track(lon: 13, from: 47.001)
        two[3] = PisteProgress.histories((11...16).map { input($0, track: there) }, directory: d)[3]
        XCTAssertNotNil(two[3])
        let both = ask("Did I improve on the Panorama piste?", two)
        XCTAssertTrue(both.hasPrefix("2 pistes you skied fit"), both)
        XCTAssertTrue(both.contains("(Berg)") && both.contains("(Tal)"), both)
        XCTAssertFalse(ask("Did I improve on the Panorama piste in Tal?", two).contains("(Berg)"))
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
