#if canImport(SQLite3)
import Foundation
import MosFusion
import XCTest
@testable import MosCoachCore

/// A deleted run does not come back from an open journal (A22). All data is made up.
final class DeletedRunTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private let day = Date(timeIntervalSince1970: 1_700_086_400)
    private var url: URL { folder.appendingPathComponent("Piste-v1.sqlite") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func run(_ from: Double) -> FinishedRun {
        var s = RunSummary()
        s.start = from; s.end = from + 30; s.turnCount = 3
        return FinishedRun(summary: s, turns: [], jumps: [], track: [])
    }

    private func mark(_ id: UUID?, _ from: Double) -> RunMark {
        RunMark(id: id, start: day.addingTimeInterval(from), end: day.addingTimeInterval(from + 30))
    }

    func testDeletedRunStaysDeletedAfterACrash() throws {
        let a = UUID(), b = UUID()
        var journal: RunJournal? = try RunJournal(url)
        try journal?.begin(epoch: day, phone: false)
        try journal?.flush(run: run(10), epoch: day, id: a)
        try journal?.flush(run: run(100), epoch: day, id: b)
        try RunJournal(url).forget(mark(a, 10))
        journal = nil       // no end mark: the app was killed
        let entries = try RunJournal(url).recover()
        XCTAssertEqual(entries.map(\.id), [b])
    }

    func testDifferentIDsWithTheSameTimesStaySeparate() throws {
        let a = UUID(), b = UUID()
        let journal = try RunJournal(url)
        try journal.begin(epoch: day, phone: false)
        try journal.flush(run: run(10), epoch: day, id: a)
        try journal.flush(run: run(10), epoch: day, id: b)
        try journal.forget(mark(a, 10))
        XCTAssertEqual(try journal.recover().map(\.id), [b])
        XCTAssertFalse(mark(a, 10).covers(mark(b, 10), cutOff: false))
    }

    func testAWithdrawnDeletionKeepsTheRun() throws {
        let journal = try RunJournal(url)
        try journal.begin(epoch: day, phone: false)
        try journal.flush(run: run(10), epoch: day, id: nil)
        let note = try journal.forget(mark(nil, 10))
        XCTAssertEqual(try journal.recover().count, 0)
        try journal.withdraw(note)
        XCTAssertEqual(try journal.recover().count, 1)
        XCTAssertEqual(journal.unreadable, 0)
    }

    /// Runs stored by earlier versions have no ID, and a run rebuilt from rows may be only a part of the deleted one.
    func testDeletionWithoutIDsGoesByTheTimes() {
        XCTAssertTrue(mark(nil, 10).covers(mark(UUID(), 10), cutOff: false))
        XCTAssertFalse(mark(nil, 10).covers(mark(nil, 100), cutOff: false))
        let part = RunMark(id: nil, start: day.addingTimeInterval(15), end: day.addingTimeInterval(25))
        XCTAssertTrue(mark(UUID(), 10).covers(part, cutOff: true))
        XCTAssertFalse(mark(UUID(), 10).covers(part, cutOff: false))
    }

    func testTheIDIsKeptWithTheSummary() throws {
        let id = UUID()
        var s = RunSummary(); s.turnCount = 4
        let data = StoredRun.data(s, id: id)
        XCTAssertEqual(StoredRun.runID(data), id)
        XCTAssertEqual(try JSONDecoder().decode(RunSummary.self, from: data).turnCount, 4)
        XCTAssertEqual(StoredRun.runID(try XCTUnwrap(StoredRun.summary(data, confirmed: true))), id)
        XCTAssertNil(StoredRun.runID(StoredRun.data(s)))
    }
}
#endif
