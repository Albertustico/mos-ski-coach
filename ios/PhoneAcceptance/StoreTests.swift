#if targetEnvironment(simulator)
import Foundation
import XCTest
import SwiftData
import MosFusion
import MosCoachCore
import MosStore

final class StoreTests: XCTestCase {
    @MainActor func testPhoneCorrectionJournalAndUndoOnDisk() throws {
        let store = MosStore()
        XCTAssertFalse(store.isTemporary)
        let date = Date(timeIntervalSince1970: 1800000000)
        let session = try XCTUnwrap(store.beginSession(at: date))
        var s = RunSummary.phone(turns: [], config: FusionConfig())
        s.start = 10
        s.end = 40
        s.distance = 300
        s.confirmed = true
        var rows = [TrackPoint]()
        for x in 10...40 {
            let t = Double(x)
            rows.append(TrackPoint(t:t, lat:47+t/11119, lon:12, speed:(20...29).contains(x) ? 25 : 8,
                                   alt:1500-t, edgeLeft:0, edgeRight:0, g:0, fixTime:t, accuracy:4))
        }
        let id = UUID()
        let f = FinishedRun(summary:s, turns:[], jumps:[], track:rows)
        let end = date.addingTimeInterval(30)
        XCTAssertTrue(store.add(f, number:1, start:date, end:end, to:session, id:id, zone:"Europe/Vienna"))
        store.finish(session, at:end)
        let root = try XCTUnwrap(session.runs.first)
        let before = root.summaryData
        let track = root.trackData
        let after = try XCTUnwrap(PhoneRevision.update(before, part:id, range:20...30, kind:.lift, track:root.track, turns:[]))
        XCTAssertTrue(store.revisePhone(root, from:before, to:after))
        XCTAssertFalse(store.revisePhone(root, from:before, to:after))
        XCTAssertEqual(session.runs.count, 3)
        XCTAssertEqual(session.runs.filter { $0.summary.countsInTotals }.count, 2)
        XCTAssertEqual(session.runs.filter { $0.summary.phone?.isLift == true }.count, 1)
        let journal = try RunJournal()
        let saved = try XCTUnwrap(journal.timeline(id))
        XCTAssertEqual(saved.summary, after)
        XCTAssertEqual(saved.track, track)
        let reopened = MosStore()
        XCTAssertFalse(reopened.isTemporary)
        try reopened.recoverTimelines(journal)
        let all = try reopened.context.fetch(FetchDescriptor<Run>())
        let again = try XCTUnwrap(all.first { StoredRun.runID($0.summaryData) == id })
        XCTAssertEqual(again.session?.runs.count, 3)
        XCTAssertEqual(again.trackData, track)
        let undo = try XCTUnwrap(again.phoneRevision?.undo())
        XCTAssertEqual(undo, before)
        XCTAssertTrue(reopened.revisePhone(again, from:after, to:undo))
        XCTAssertEqual(again.summaryData, before)
        XCTAssertEqual(again.session?.runs.count, 1)
        XCTAssertEqual(again.trackData, track)
        XCTAssertTrue(reopened.setConfirmed(false, for:again))
        XCTAssertEqual(try journal.timeline(id)?.summary, again.summaryData)
    }
}
#endif
