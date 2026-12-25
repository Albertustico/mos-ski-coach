import Foundation
import XCTest
@testable import MosCoachCore
import MosFusion
import MosMapCore

/// Checks against the real files of the repository.
final class ResourceTests: XCTestCase {
    private let repo = (0..<6).reduce(URL(fileURLWithPath: #filePath)) { u, _ in u.deletingLastPathComponent() }
    private var resources: URL { repo.appendingPathComponent("ios/Mos/Resources") }

    func testSlicedVoiceCoverage() throws {
        let root = resources.appendingPathComponent("Voice")
        let lines = try JSONDecoder().decode([String:String].self,from:Data(contentsOf:root.appendingPathComponent("english.json")))
        struct Cut: Decodable { let block: Int; let start,end: Double }
        let cuts = try JSONDecoder().decode([String:Cut].self,from:Data(contentsOf:root.appendingPathComponent("segments.json")))
        XCTAssertEqual(lines.count,971)
        XCTAssertEqual(Set(lines.filter { $0.key.hasPrefix("mx_") }.values).count,546)
        XCTAssertEqual(cuts.count,150)
        XCTAssertTrue(lines.values.allSatisfy { !$0.isEmpty })
        XCTAssertEqual(Set(cuts.values.map(\.block)),Set(1...8))
        for (id,cut) in cuts {
            XCTAssertNotNil(lines[id])
            XCTAssertGreaterThan(cut.end,cut.start)
            let bytes = try Data(contentsOf:root.appendingPathComponent(id+".mp3"))
            XCTAssertGreaterThan(bytes.count,1000)
        }
        for i in 1...60 { XCTAssertNotNil(cuts[String(format:"sum_%03d",i)]) }
        for block in 1...8 {
            let group = cuts.values.filter { $0.block == block }.sorted { $0.start < $1.start }
            for (a,b) in zip(group,group.dropFirst()) { XCTAssertLessThanOrEqual(a.end,b.start+0.001) }
        }
    }

    func testActiveCoach() {
        var c = ActiveCoach()
        for _ in 1...10 { XCTAssertFalse(c.turn([65,45,75,85]).ping) }
        XCTAssertEqual(c.axis,.edging)
        XCTAssertEqual(c.target,47)
        for i in 1...30 {
            let result = c.turn([75,60,78,86])
            XCTAssertTrue(result.ping)
            XCTAssertEqual(result.raised,i%10 == 0)
            XCTAssertEqual(c.target,Double(47+i/10))
        }
        XCTAssertFalse(c.turn([70,49,82,88]).ping)
        XCTAssertEqual(c.streak,0)
    }

    func testDebriefBuilderRoutingAndReplay() {
        var builder = LiftBuilder()
        var review = LiftReview(iq:99,previous:107,left:44,right:43,scores:[74,80,55,85])
        review.previousScores = [69,81,78,85]
        review.edgeGap = true
        XCTAssertTrue(builder.build(review,runID:"1",stopped:false,enabled:true).isEmpty)
        XCTAssertTrue(builder.build(review,runID:"1",stopped:true,enabled:false).isEmpty)
        let cues = builder.build(review,runID:"1",stopped:true,enabled:true)
        XCTAssertEqual(cues.count,2,"the exercise is said by `tasks`, and rhythm was the strongest area before")
        XCTAssertEqual(cues[1].id,"sum_037")
        XCTAssertTrue(builder.build(review,runID:"1",stopped:true,enabled:true).isEmpty)
        XCTAssertTrue(LiftReview.answer("Warum niedriger?",review:review,temperatures:[])!.contains("rotary, from 78 to 55"))
    }

    func testSeasonSkillsTopFiveOfLastFifty() {
        let segments = (1...51).map { SkillSegment(discipline:.carving,iq:$0,metrics:[.angle:Double($0),.grip:Double($0)]) }
        let report = SkillReport(newestFirst:segments,discipline:.carving)
        XCTAssertEqual(report.included,5)
        XCTAssertEqual(report.best[.carving],51)
        XCTAssertEqual(report.averages[.angle],48)
        XCTAssertEqual(report.recommended,.grip,"never the edge angle")
        XCTAssertNil(SkillReport(newestFirst:segments,discipline:.moguls).recommended)
        for skill in SkiSkill.allCases where skill.leveled {
            for level in 1...30 { XCTAssertEqual(skill.target(level).map(skill.level),level) }
        }
        for d in Discipline.allCases { XCTAssertEqual(d.weights.reduce(0,+),1,accuracy:0.00001) }
    }

    func testWeightReleaseRequiresTransitionSamples() {
        var t = TurnMetrics()
        t.duration = 1
        t.reliable = true
        t.gPeak = 2
        let track = [0.2,0.8,0.9].map { TrackPoint(t:$0,lat:0,lon:0,speed:0,alt:0,edgeLeft:0,edgeRight:0,g:1) }
        XCTAssertEqual(releaseEstimate(turns:[t],samples:track),50)
        XCTAssertNil(releaseEstimate(turns:[t],samples:Array(track.prefix(2))))
        t.reliable = false
        XCTAssertNil(releaseEstimate(turns:[t],samples:track))
    }

    func testAdaptiveAndFixedGoals() {
        var coach = FocusTarget()
        for _ in 1...10 { XCTAssertFalse(coach.record(39,fixed:nil,limit:90)) }
        XCTAssertEqual(coach.target,40)
        for _ in 1...10 { XCTAssertTrue(coach.record(42,fixed:nil,limit:90)) }
        XCTAssertEqual(coach.target,43)
        XCTAssertEqual(coach.streak,0,"the ten hits belonged to the old target")
        XCTAssertFalse(coach.record(nil,fixed:nil,limit:90))
        XCTAssertEqual(coach.streak,0)
        XCTAssertTrue(coach.record(40,fixed:40,limit:90))
        XCTAssertFalse(coach.record(39,fixed:40,limit:90))
    }

    func testLiftDialogue() {
        let r = LiftReview(iq:102,previous:107,left:47,right:48,scores:[70,80,61,45])
        XCTAssertEqual(r.parts.count,4)
        XCTAssertEqual(r.focus,.rhythm)
        XCTAssertTrue(r.parts[0].contains("5 points down"))
        XCTAssertTrue(LiftReview.answer("Wie war mein linker Kantwinkel?",review:r,temperatures:[])!.contains("47"))
        XCTAssertTrue(LiftReview.answer("Wie warm?",review:nil,temperatures:[3,7])!.contains("3 and 7"))
        XCTAssertTrue(LiftReview.answer("Next drill",review:r,temperatures:[])!.contains("Thousand Steps"))
        XCTAssertNil(LiftReview.answer("xyz",review:r,temperatures:[]))
    }

    func testOfflineEdgePalette() throws {
        let file = repo.appendingPathComponent("maps/mos_style.json")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf:file)) as? [String:Any])
        let layers = try XCTUnwrap(root["layers"] as? [[String:Any]])
        let paint = try XCTUnwrap(layers.first { $0["id"] as? String == "track" }?["paint"] as? [String:Any])
        let stops = try XCTUnwrap(paint["line-color"] as? [Any])
        XCTAssertEqual(stops.compactMap { $0 as? String }.suffix(3),["#0EA5E9","#38BDF8","#E0F5FF"])
    }
    func testEveryCueHasClips() throws {
        let voice = resources.appendingPathComponent("Voice")
        let book = try PhraseBook(json: Data(contentsOf: voice.appendingPathComponent("manifest.json")))
        let cues = [
            Cue("aframe", [12]), Cue("aframe_run"), Cue("wedge"), Cue("backseat"), Cue("backseat_run"),
            Cue("slow_edge"), Cue("slow_edge_run"), Cue("late_edge"), Cue("asym", [8], side: .left),
            Cue("good_turn", [40]), Cue("good_turn_run", [40]), Cue("streak", [5]), Cue("streak_run", [5]),
            Cue("run_summary", [1, 20, 9, 47, 112], focus: .rhythm), Cue("run_summary_short", [1, 6, 2, 30], focus: .edges),
            Cue("shifted", side: .left), Cue("shifted_run", side: .right), Cue("battery", side: .left),
            Cue("ready"), Cue("lost_left"), Cue("lost_right"), Cue("calib_start"), Cue("calib_done"),
            Cue("focus_edges"), Cue("focus_balance"), Cue("focus_parallel"), Cue("focus_rhythm"), Cue("jump", [4]),
            Cue("phone_start"), Cue("phone_rhythm", [8]), Cue("phone_uneven"), Cue("phone_summary", [1, 24, 52, 38]),
            Cue("phone_glide", [2, 40]), Cue("phone_asym", side: .left),
        ]
        XCTAssertEqual(Set(cues.map(\.id)), Set(book.phrases.keys))
        for c in cues {
            let clips = try XCTUnwrap(book.clips(for: c), c.id)
            for f in clips {
                XCTAssertTrue(FileManager.default.fileExists(atPath: voice.appendingPathComponent(f + ".m4a").path), f)
            }
            XCTAssertFalse(book.text(for: c).contains("{"), c.id)
        }
        XCTAssertEqual(book.clips(for: Cue("streak", [5]))?.first, "num_005")
        XCTAssertNil(book.clips(for: Cue("streak", [161])))
        XCTAssertNil(book.clips(for: Cue("shifted")))
        XCTAssertEqual(book.text(for: Cue("shifted_run", side: .left)).prefix(13), "Linker Sensor")
        XCTAssertTrue(book.text(for: Cue("asym", [8], side: .right)).hasPrefix("Rechtsschwünge 8 Grad"))
        XCTAssertNil(PhraseBook.empty.clips(for: Cue("ready")))
    }

    func testMapStyle() throws {
        let template = try Data(contentsOf: repo.appendingPathComponent("maps/mos_style.json"))
        let f = URL(fileURLWithPath: "/a b/x.pmtiles")
        func layers(_ austria: URL?) throws -> [[String: Any]] {
            let d = try StyleBuilder.build(template: template, files: .init(base: f, austria: austria, ski: f, contours: f),
                                           glyphs: "file:///App/Mos.app/Glyphs")
            let text = String(decoding: d, as: UTF8.self)
            XCTAssertFalse(text.contains("{{"))
            let o = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
            XCTAssertEqual(o["glyphs"] as? String, "file:///App/Mos.app/Glyphs/{fontstack}/{range}.pbf")
            let base = (o["sources"] as? [String: [String: Any]])?["base"]?["url"] as? String
            XCTAssertTrue(base?.hasPrefix("pmtiles://file:///") == true && base?.contains(" ") == false, base ?? "")
            return try XCTUnwrap(o["layers"] as? [[String: Any]])
        }
        let plain = try layers(nil), both = try layers(f)
        let base = plain.filter { $0["source"] as? String == "base" }.count
        XCTAssertEqual(both.count, plain.count + base)
        XCTAssertEqual(Set(both.compactMap { $0["id"] as? String }).count, both.count)
        XCTAssertTrue(plain.contains { $0["id"] as? String == "track" })
    }

    func testPisteFile() throws {
        let idx = try PisteIndex(json: Data(contentsOf: resources.appendingPathComponent("Maps/ski_lines_at.json")))
        XCTAssertGreaterThan(idx.counts.runs, 5000)
        XCTAssertGreaterThan(idx.counts.lifts, 1000)
    }

    func testTrackCodec() throws {
        let track = (0..<600).map { i in
            TrackPoint(t: 5000 + Double(i) * 0.1, lat: 47.47 - Double(i) * 1e-5, lon: 12.28 + Double(i) * 1e-5, speed: 12.5,
                       alt: 1600 - Double(i) * 0.3, edgeLeft: 33.25, edgeRight: -20, g: 1.75)
        }
        let d = TrackCodec.encode(track)
        let back = try XCTUnwrap(TrackCodec.decode(d))
        XCTAssertEqual(back.count, 600)
        for (a, b) in zip(track, back) {
            XCTAssertEqual(a.t, b.t, accuracy: 1e-3)
            XCTAssertEqual(a.lat, b.lat, accuracy: 1e-8)
            XCTAssertEqual(a.alt, b.alt, accuracy: 1e-3)
            XCTAssertEqual(a.edgeLeft, b.edgeLeft)
        }
        XCTAssertEqual(TrackCodec.decode(TrackCodec.encode([])), [])
        XCTAssertNil(TrackCodec.decode(d.dropLast()))
        XCTAssertNil(TrackCodec.decode(Data()))
    }

    func testCrew() throws {
        let id = UUID(), now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = CrewEntry(id: id, name: "A", msi: 90, edge: 30, moguls: 0, updated: now)
        var new = old
        new.msi = 999
        new.name = String(repeating: "x", count: 99)
        new.updated = now.addingTimeInterval(60)
        let read = try CrewEntry.decode(CrewEntry.encode([new]))
        XCTAssertEqual(read[0].msi, 160)
        XCTAssertEqual(read[0].name.count, 24)
        XCTAssertEqual(CrewEntry.merge([old], read), read)
        XCTAssertEqual(CrewEntry.merge(read, [old]), read)
    }

    func testFriendsAreOnlyRankedWithinOneStyleAndVersion() throws {
        func friend(_ name: String, _ iq: Int, _ group: String?, day: Double = 0) -> CrewEntry {
            CrewEntry(id: UUID(), name: name, msi: iq, edge: 0, moguls: 0, updated: Date(timeIntervalSince1970: 1_800_000_000 + day), msiGroup: group)
        }
        let now = AltoScore.currentVersion
        let me = friend("Me", 100, "\(now)|short"), better = friend("Better", 120, "\(now)|short")
        let long = friend("Long", 150, "\(now)|long"), old = friend("Old", 155, "alto-iq.best8.2|short"), none = friend("None", 0, nil, day: 9)
        // a file of an earlier version has no group
        let earlier = Data(#"[{"id":"\#(UUID().uuidString)","name":"Earlier","msi":140,"edge":40,"moguls":0,"updated":"2026-12-01T10:00:00Z"}]"#.utf8)
        let crew = try CrewEntry.decode(CrewEntry.encode([me, better, long, old, none])) + CrewEntry.decode(earlier)
        let list = CrewRanking(crew, me: me.id, score: \.msi, group: \.msiGroup)
        XCTAssertEqual(list.ranked.map(\.name), ["Better", "Me"])
        XCTAssertEqual(list.others.map(\.name), ["Earlier", "Long", "None", "Old"])
        XCTAssertEqual(list.style, .short)
        // without an own score the entry updated last sets the kind
        let others = CrewRanking([better, friend("New", 90, "\(now)|long", day: 5), long], me: me.id, score: \.msi, group: \.msiGroup)
        XCTAssertEqual(others.ranked.map(\.name), ["Long", "New"])
        XCTAssertTrue(CrewRanking([none], me: me.id, score: \.msi, group: \.msiGroup).ranked.isEmpty)
        XCTAssertNil(CrewRanking.style("x|unknown"))
    }

    /// The file has to stay readable for an app that does not know the new fields.
    func testAnEarlierAppStillReadsTheFriendsFile() throws {
        struct Earlier: Decodable { var id: UUID; var name: String; var msi: Int; var edge: Int; var moguls: Int; var updated: Date }
        let e = CrewEntry(id: UUID(), name: "A", msi: 100, edge: 30, moguls: 90, updated: Date(timeIntervalSince1970: 1_800_000_000), msiGroup: "v|short", mogulsGroup: "v|long")
        let c = JSONDecoder(); c.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try c.decode([Earlier].self, from: CrewEntry.encode([e])).first?.msi, 100)
    }
}
