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
