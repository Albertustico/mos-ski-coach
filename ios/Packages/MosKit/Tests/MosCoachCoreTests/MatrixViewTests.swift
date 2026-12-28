import XCTest
import MosFusion
import MosMapCore
@testable import MosCoachCore

/// Logic behind the views of the matrix sprint: lesson (6.8), second view of old runs (4.7), what's new (7.11),
/// friend groups (8.2), bookmarks, GPX import and the lines of the map (9.9).
final class MatrixViewTests: XCTestCase {
    private func quality(_ v: Double) -> TurnQuality {
        try! JSONDecoder().decode(TurnQuality.self, from: Data(#"{"balance":\#(v),"edging":\#(v),"rotary":\#(v),"rhythm":\#(v)}"#.utf8))
    }

    private func turns(_ count: Int, _ score: Double = 70) -> [TurnMetrics] {
        (0..<count).map { i in
            var m = TurnMetrics()
            m.start = Double(i) * 1.8; m.duration = 1.8; m.isRight = i % 2 == 0; m.reliable = true; m.maxEdge = 40
            m.quality = quality(score)
            m.prediction = try! JSONDecoder().decode(SwingPrediction.self, from: Data(#"{"kind":"Mittelradius","confidence":80,"highBand":0}"#.utf8))
            return m
        }
    }

    // MARK: lesson

    func testALessonWithoutSegmentsStartsAtLevelOneAndSaysWhy() throws {
        let skill = try XCTUnwrap(Discipline.short.cards.first(where: \.leveled))
        let plan = LessonPlan(skill, levels: SkillLevels(), report: SkillReport(newestFirst: [], discipline: .short))
        XCTAssertNil(plan.level)
        XCTAssertFalse(plan.earned)
        XCTAssertEqual(plan.nextLevel, 1)
        XCTAssertEqual(plan.trainLevel, 1)
        XCTAssertEqual(plan.button, "TRAIN NOW")
        XCTAssertTrue(try XCTUnwrap(plan.note).hasPrefix("No level yet. It needs a segment"))
        XCTAssertEqual(plan.drills.first, skill.exercise)
        XCTAssertEqual(plan.drills.count, Set(plan.drills).count)
        XCTAssertEqual(Set(plan.drills), Set(Discipline.short.cards.map(\.exercise)))
    }

    func testAnEarnedLevelIsNamedAsEarnedAndTheLastOneHasNoNext() throws {
        let skill = try XCTUnwrap(Discipline.short.cards.first(where: \.leveled))
        let empty = SkillReport(newestFirst: [], discipline: .short)
        var levels = SkillLevels()
        levels.earn(3, skill)
        var plan = LessonPlan(skill, levels: levels, report: empty)
        XCTAssertEqual(plan.level, 3)
        XCTAssertTrue(plan.earned)
        XCTAssertEqual(plan.trainLevel, 4)
        levels.earn(SkillTraining.top, skill)
        plan = LessonPlan(skill, levels: levels, report: empty)
        XCTAssertNil(plan.nextLevel)
        XCTAssertEqual(plan.note, "All 30 levels earned. Free practice from here.")
    }

    func testASkillWithoutLevelsIsPractised() throws {
        let skill = try XCTUnwrap(Discipline.allCases.flatMap(\.cards).first { !$0.leveled })
        let plan = LessonPlan(skill, levels: SkillLevels(), report: SkillReport(newestFirst: [], discipline: skill.discipline))
        XCTAssertNil(plan.level)
        XCTAssertNil(plan.nextLevel)
        XCTAssertNil(plan.note)
        XCTAssertEqual(plan.button, "PRACTICE NOW")
    }

    // MARK: second view of an old run

    private func old(_ t: [TurnMetrics], version: String = "alto-iq.best8.7") -> RunSummary {
        var s = RunSummary(turns: t)
        s.scoreVersion = version
        return s
    }

    func testAnOldRunGetsASecondNumberAndKeepsItsOwn() throws {
        let t = turns(10)
        let summary = old(t)
        let before = summary
        let second = try XCTUnwrap(Rescore.today(summary, turns: t.reversed()))
        XCTAssertEqual(second.version, AltoScore.currentVersion)
        XCTAssertEqual(second.value, AltoScore.best(t)?.value)
        XCTAssertEqual(summary, before)
    }

    func testNoSecondNumberWithoutAllTurnsOrForTodaysVersionOrAGap() {
        let t = turns(10)
        XCTAssertNil(Rescore.today(RunSummary(turns: t), turns: t))
        XCTAssertNil(Rescore.today(old(t), turns: Array(t.dropLast())))
        XCTAssertNil(Rescore.today(old(t), turns: []))
        var gap = old(t)
        gap.hasGap = true
        XCTAssertNil(Rescore.today(gap, turns: t))
        XCTAssertNil(Rescore.today(old(turns(7)), turns: turns(7)))
    }

    // MARK: what's new

    func testTheMarkForNewThingsGoesAwayAfterReading() {
        XCTAssertTrue(WhatsNew.unseen(since: 0))
        XCTAssertFalse(WhatsNew.unseen(since: WhatsNew.newest))
        XCTAssertEqual(WhatsNew.entries.map(\.number), WhatsNew.entries.map(\.number).sorted(by: >))
    }

    // MARK: groups

    private func entry(_ id: UUID) -> CrewEntry { CrewEntry(id: id, name: "A", msi: 100, edge: 0, moguls: 0, updated: Date()) }

    func testAGroupShowsItsMembersAndAlwaysMe() throws {
        let me = UUID(), a = UUID(), b = UUID()
        let crew = [entry(me), entry(a), entry(b)]
        var groups = CrewGroups()
        let id = try XCTUnwrap(groups.add("  Weekend "))
        XCTAssertNil(groups.add("weekend"))
        XCTAssertNil(groups.add("   "))
        XCTAssertEqual(groups.groups.map(\.name), ["Weekend"])
        XCTAssertEqual(groups.filter(crew, to: id, me: me).map(\.id), [me])
        groups.toggle(a, in: id)
        XCTAssertEqual(groups.filter(crew, to: id, me: me).map(\.id), [me, a])
        XCTAssertEqual(groups.filter(crew, to: nil, me: me).count, 3)
        XCTAssertEqual(groups.filter(crew, to: UUID(), me: me).count, 3)
        let back = try JSONDecoder().decode(CrewGroups.self, from: JSONEncoder().encode(groups))
        XCTAssertEqual(back, groups)
        groups.forget(a)
        XCTAssertEqual(groups.filter(crew, to: id, me: me).map(\.id), [me])
        groups.remove(id)
        XCTAssertTrue(groups.groups.isEmpty)
    }

    func testThereIsALimitOfGroups() {
        var groups = CrewGroups()
        for i in 0..<CrewGroups.most { XCTAssertNotNil(groups.add("G\(i)")) }
        XCTAssertNil(groups.add("one more"))
    }

    // MARK: bookmarks

    func testBookmarksFollowTheRunNotTheTime() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let a = RunMark(id: UUID(), start: start, end: start), b = RunMark(id: UUID(), start: start, end: start)
        let oldRun = RunMark(id: nil, start: start, end: start)
        var marks = RunBookmarks()
        marks.toggle(a)
        XCTAssertTrue(marks.contains(a))
        XCTAssertFalse(marks.contains(b))
        marks.toggle(oldRun)
        XCTAssertTrue(marks.contains(oldRun))
        marks.toggle(a)
        XCTAssertFalse(marks.contains(a))
        marks.forget(oldRun)
        XCTAssertTrue(marks.isEmpty)
    }

    // MARK: GPX

    private func gpx(_ body: String) -> Data {
        Data(#"<?xml version="1.0"?><gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1">\#(body)</gpx>"#.utf8)
    }
    private func point(_ lat: Double, _ lon: Double, _ more: String = "") -> String { "<trkpt lat=\"\(lat)\" lon=\"\(lon)\">\(more)</trkpt>" }

    func testATrackKeepsItsStretchesNameAndFirstTime() throws {
        let data = gpx("<trk><name>Hartkaiser</name><trkseg>" + point(47.5, 12.2, "<time>2026-01-02T10:00:00.500Z</time><name>x</name>") + point(47.51, 12.21)
            + "</trkseg><trkseg>" + point(47.52, 12.22) + point(47.53, 12.23) + "</trkseg><trkseg>" + point(47.6, 12.3) + "</trkseg></trk>")
        let t = try GPXImport.read(data, name: "file")
        XCTAssertEqual(t.name, "Hartkaiser")
        XCTAssertEqual(t.segments.map(\.count), [2, 2])
        XCTAssertEqual(try XCTUnwrap(t.date).timeIntervalSince1970, 1_767_348_000.5, accuracy: 0.01)
    }

    func testBadPositionsBreakTheLineInsteadOfBeingBridged() throws {
        let data = gpx("<trk><trkseg>" + point(47.5, 12.2) + point(47.51, 12.2) + point(0, 0) + point(47.52, 12.2) + point(200, 12) + point(47.53, 12.2)
            + point(47.54, 12.2) + "</trkseg></trk>")
        XCTAssertEqual(try GPXImport.read(data, name: "file").segments.map(\.count), [2, 2])
        XCTAssertEqual(try GPXImport.read(data, name: "file").name, "file")
    }

    func testARouteIsReadToo() throws {
        let data = gpx("<rte><rtept lat=\"47.5\" lon=\"12.2\"/><rtept lat=\"47.6\" lon=\"12.2\"/></rte>")
        XCTAssertEqual(try GPXImport.read(data, name: "r").pointCount, 2)
    }

    func testWhatIsNoTrackIsRefusedWithAReason() {
        func refusal(_ data: Data) -> GPXImport.Refusal? {
            do { _ = try GPXImport.read(data, name: "f"); return nil } catch { return error as? GPXImport.Refusal }
        }
        XCTAssertEqual(refusal(Data("hello".utf8)), .notGPX)
        XCTAssertEqual(refusal(Data("<kml></kml>".utf8)), .notGPX)
        XCTAssertEqual(refusal(Data("<gpx><trk><trkseg>".utf8)), .notGPX)
        XCTAssertEqual(refusal(gpx("<trk><trkseg>" + point(47, 12) + "</trkseg></trk>")), .empty)
        XCTAssertEqual(refusal(Data(count: GPXImport.mostBytes + 1)), .tooLarge)
    }

    func testAnExportOfAltoCanBeImportedAgain() throws {
        var s = RunSummary()
        s.end = 2
        let track = (0..<3).map { TrackPoint(t: Double($0), lat: 47.5 + Double($0) * 0.0001, lon: 12.2, speed: 5, alt: 900, edgeLeft: 0, edgeRight: 0, g: 1, fixTime: Double($0)) }
        let data = try RunExport(start: Date(timeIntervalSince1970: 0), summary: s, track: track, turns: []).data("gpx")
        let back = try GPXImport.read(data, name: "alto")
        XCTAssertEqual(back.pointCount, 3)
        XCTAssertNotNil(back.date)
    }

    func testImportedTracksAreKeptOnceAndCanBeRemoved() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tracks-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ImportedTracks(folder: folder)
        XCTAssertTrue(store.all().isEmpty)
        let line = [ImportedTrack.Point(lat: 47, lon: 12), .init(lat: 47.1, lon: 12)]
        let first = ImportedTrack(name: "a", date: Date(timeIntervalSince1970: 1), segments: [line])
        try store.add(first)
        var conflict = first
        conflict.segments[0][0].lat = 48
        XCTAssertThrowsError(try store.add(conflict))
        XCTAssertEqual(store.all(), [first])
        XCTAssertThrowsError(try store.add(ImportedTrack(name: "bad", date: nil, segments: [[]])))
        let corrupt = folder.appendingPathComponent(UUID().uuidString + ".json")
        try Data("broken".utf8).write(to: corrupt)
        conflict.id = try XCTUnwrap(UUID(uuidString: corrupt.deletingPathExtension().lastPathComponent))
        XCTAssertThrowsError(try store.add(conflict))
        XCTAssertEqual(try Data(contentsOf: corrupt), Data("broken".utf8))
        XCTAssertThrowsError(try store.add(ImportedTrack(name: "again", date: nil, segments: [line]))) { XCTAssertEqual($0 as? ImportedTracks.Refusal, .known) }
        try Data("broken".utf8).write(to: folder.appendingPathComponent("x.json"))
        XCTAssertEqual(store.all(), [first])
        try store.remove(first.id)
        XCTAssertTrue(store.all().isEmpty)
    }

    func testTheMapLinesBreakAtAGapAndStayInBounds() {
        func p(_ t: Double, _ lat: Double) -> TrackPoint { TrackPoint(t: t, lat: lat, lon: 12, speed: 5, alt: 900, edgeLeft: 0, edgeRight: 0, g: 1, fixTime: t) }
        let lines = SkiedLines.of([p(0, 47), p(1, 47.0001), p(100, 47.01), p(101, 47.0101)])
        XCTAssertEqual(lines.map(\.count), [2, 2])
        let long = [(0..<1000).map { ImportedTrack.Point(lat: Double($0) * 1e-5 + 47, lon: 12) }]
        let thin = SkiedLines.thinned(long, most: 100)
        XCTAssertLessThanOrEqual(thin[0].count, 101)
        XCTAssertEqual(thin[0].first, long[0].first)
        XCTAssertEqual(thin[0].last, long[0].last)
        XCTAssertEqual(SkiedLines.thinned(long), long)
    }
}
