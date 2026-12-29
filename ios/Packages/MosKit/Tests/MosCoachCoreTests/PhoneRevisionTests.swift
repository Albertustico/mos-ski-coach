import Foundation
import MosFusion
import XCTest
@testable import MosCoachCore

final class PhoneRevisionTests: XCTestCase {
    func testRevisionIdentityUndoAndBootRefusal() throws {
        var summary = RunSummary.phone(turns: [], config: FusionConfig())
        summary.start = 100
        summary.end = 200
        let id = UUID()
        let bytes = StoredRun.data(summary, id: id, zone: "Europe/Vienna")
        let data = try XCTUnwrap(PhoneRevision.apply(.lift, to: bytes, track: [], turns: [], cursor: 120))
        let edit = try XCTUnwrap(PhoneRevision.read(data))
        XCTAssertEqual(edit.original, bytes)
        XCTAssertEqual(edit.runID, id)
        XCTAssertEqual(StoredRun.timeZone(data), "Europe/Vienna")
        XCTAssertFalse(try XCTUnwrap(StoredRun.summary(data)).countsInTotals)
        XCTAssertNil(PhoneRevision.apply(.ski, to: data, track: [], turns: [], cursor: 120))
        XCTAssertNil(PhoneRevision.read(Data(data.dropLast())))
        summary.phone = nil
        XCTAssertNil(PhoneRevision.apply(.drive, to: StoredRun.data(summary, id: id), track: [], turns: [], cursor: 120))
    }

    func testPartitionUndoAndReopenJournal() throws {
        var summary = RunSummary.phone(turns: [], config: FusionConfig())
        summary.start = 10
        summary.end = 40
        summary.distance = 300
        let id = UUID()
        let bytes = StoredRun.data(summary, id: id, zone: "Europe/Vienna")
        var rows = [TrackPoint]()
        for x in 10...40 {
            let t = Double(x)
            rows.append(TrackPoint(t: t, lat: 47+t/11119, lon: 12, speed: (20...29).contains(x) ? 25 : 8,
                                   alt: 1500-t, edgeLeft: 0, edgeRight: 0, g: 1, fixTime: t, accuracy: 4))
        }
        let first = try XCTUnwrap(PhoneRevision.update(bytes, part: id, range: 20...30, kind: .lift, track: rows, turns: []))
        let edit = try XCTUnwrap(PhoneRevision.read(first))
        let pieces = try XCTUnwrap(edit.sections)
        XCTAssertEqual(pieces.map(\.kind), [.ski, .lift, .ski])
        XCTAssertEqual(try XCTUnwrap(edit.undo()), bytes)
        let tail = try XCTUnwrap(pieces.last)
        let next = try XCTUnwrap(PhoneRevision.update(first, part: tail.id, range: 35...35, kind: nil, track: rows, turns: []))
        let split = try XCTUnwrap(PhoneRevision.read(next))
        let undone = try XCTUnwrap(split.undo())
        XCTAssertEqual(PhoneRevision.read(undone)?.sections, pieces)
        #if canImport(SQLite3)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("test.sqlite")
        let start = Date(timeIntervalSince1970: 1800000000)
        let record = TransferRun(session: "a", sessionStart: start, sessionEnd: nil, number: 1,
                                 start: start, end: start.addingTimeInterval(30), summary: try XCTUnwrap(StoredRun.summary(next)),
                                 stored: next, track: StoredRun.data(rows), turns: [])
        do {
            let writer = try RunJournal(url)
            try writer.saveTimeline(record)
            try writer.saveTimeline(record)
        }
        let copy = try RunJournal.historyForRebuild(url)
        XCTAssertEqual(try copy.timelineIDs(), [id])
        let recovered = try XCTUnwrap(copy.timeline(id))
        XCTAssertEqual(recovered.track, record.track)
        XCTAssertEqual(recovered.summary, next)
        XCTAssertEqual(PhoneRevision.read(recovered.summary)?.original, bytes)
        #endif
    }

    #if canImport(SQLite3)
    func testTransferRestoresEditableTail() throws {
        var s = RunSummary.phone(turns: [], config: FusionConfig())
        s.start = 10
        s.end = 13
        let rows = [10.0,11,12,13].map { t in
            TrackPoint(t: t, lat: 47+t*0.0001, lon: 12, speed: t < 13 ? 9 : 22,
                       alt: 2000-t, edgeLeft: 0, edgeRight: 0, g: 1, fixTime: t, accuracy: 3)
        }
        let original = StoredRun.data(s, id: UUID(), zone: "Europe/Vienna")
        let data = try XCTUnwrap(PhoneRevision.apply(.trim, to: original, track: rows, turns: [], cursor: 12))
        let effective = try XCTUnwrap(StoredRun.summary(data))
        XCTAssertEqual(effective.topSpeed, 9)
        let date = Date()
        let run = TransferRun(session: "a", sessionStart: date, sessionEnd: nil, number: 1,
                              start: date, end: date.addingTimeInterval(3), summary: effective,
                              stored: data, track: StoredRun.data(rows), turns: [])
        let restored = try JSONDecoder().decode(TransferRun.self, from: JSONEncoder().encode(run))
        XCTAssertEqual(restored.mark.id, run.mark.id)
        XCTAssertEqual(restored.track, run.track)
        XCTAssertEqual(PhoneRevision.read(restored.summary)?.original, original)
        XCTAssertEqual(PhoneRevision.read(restored.summary)?.revisionID, PhoneRevision.read(data)?.revisionID)
    }
    #endif
}
