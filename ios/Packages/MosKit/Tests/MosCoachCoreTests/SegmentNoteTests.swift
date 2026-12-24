import Foundation
import MosFusion
import XCTest
@testable import MosCoachCore

/// All runs and answers are made up.
final class SegmentNoteTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private var url: URL { folder.appendingPathComponent("SkiDays.json") }
    private let day = Date(timeIntervalSince1970: 1_800_000_000)
    private var run: RunMark { RunMark(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001"), start: day, end: day.addingTimeInterval(60)) }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func turns(_ starts: [Double]) -> [TurnMetrics] {
        starts.map { var m = TurnMetrics(); m.start = $0; m.duration = 1; m.reliable = true; return m }
    }
    private func range(_ starts: [Double]) -> SegmentNote.Range { SegmentNote.Range(turns(starts))! }

    func testAnswersAreChangedAndRemovedAndStayWithTheDayNotes() throws {
        var book = SkiDayBook(url)
        var note = SkiDayNote()
        note.snow = [.groomed]
        try book.set(note, on: day)
        let r = range([10, 12, 14])
        try book.set(SegmentNote(range: r, snow: "slush", style: SegmentNote.unsure), of: run)
        var read = SkiDayBook(url)
        XCTAssertEqual(read.segmentNote(of: run, range: r)?.snowTitle, "Slush")
        XCTAssertEqual(read.segmentNote(of: run, range: r)?.styleTitle, "Not sure")
        try read.set(SegmentNote(range: r, snow: "ice"), of: run)
        XCTAssertEqual(read.segmentNotes(of: run), [SegmentNote(range: r, snow: "ice")])
        // writing a day note keeps the segments, and the other way round
        try read.set(note, on: day.addingTimeInterval(86_400))
        XCTAssertEqual(SkiDayBook(url).segmentNotes(of: run).count, 1)
        try read.set(SegmentNote(range: r), of: run)
        XCTAssertEqual(SkiDayBook(url).segmentNotes(of: run), [])
        XCTAssertEqual(SkiDayBook(url).note(on: day), note)
    }

    func testAnAnswerNeverMovesToOtherTurnsOrRuns() throws {
        var book = SkiDayBook(url)
        try book.set(SegmentNote(range: range([10, 12, 14]), snow: "ice"), of: run)
        for other in [range([10, 12]), range([12, 14, 16]), range([10, 14]), range([10, 11, 12, 14])] {
            XCTAssertNil(book.segmentNote(of: run, range: other))
        }
        let next = RunMark(id: UUID(), start: run.start, end: run.end)
        XCTAssertNil(book.segmentNote(of: next, range: range([10, 12, 14])))
    }

    func testDeletingARunRemovesOnlyItsAnswers() throws {
        var book = SkiDayBook(url)
        let other = RunMark(id: nil, start: day.addingTimeInterval(600), end: day.addingTimeInterval(660))
        try book.set(SegmentNote(range: range([10]), snow: "ice"), of: run)
        try book.set(SegmentNote(range: range([10]), snow: "hard"), of: other)
        try book.removeSegmentNotes(of: run)
        XCTAssertEqual(SkiDayBook(url).segmentNotes(of: run), [])
        XCTAssertEqual(SkiDayBook(url).segmentNotes(of: other).map(\.snow), ["hard"])
    }

    func testAFileOfANewerVersionIsNotWritten() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"version":99,"days":{}}"#.utf8).write(to: url)
        var book = SkiDayBook(url)
        XCTAssertThrowsError(try book.set(SegmentNote(range: range([10]), snow: "ice"), of: run))
    }

    func testExportCarriesTheAnswerAndTheSummaryStays() throws {
        let all = turns([10, 12, 14, 20, 22, 24])
        var summary = RunSummary(turns: all)
        summary.start = 10; summary.end = 25
        var plain = RunExport(start: day, summary: summary, track: [], turns: all)
        let before = try plain.known()
        plain.riderNotes = [SegmentNote(range: range([10, 12, 14]), snow: "slush", style: "Carving")]
        let read = try JSONDecoder().decode(RunExport.self, from: JSONEncoder().encode(plain))
        XCTAssertEqual(read.riderNotes, plain.riderNotes)
        XCTAssertEqual(try plain.known()["summary"], before["summary"])
        XCTAssertNotNil(try plain.known()["riderNotes"])
        // a part that holds only some of the turns does not take the answer along
        XCTAssertNil(plain.section(12...25).riderNotes)
        XCTAssertEqual(plain.section(0...16).riderNotes?.count, 1)
    }
}
