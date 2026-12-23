#if canImport(SQLite3)
import Foundation
import MosFusion
import XCTest
@testable import MosCoachCore

final class JournalStorageTests: XCTestCase {
    /// The row as versions up to 2.9 wrote it.
    private struct RowBeforeArrival: Codable {
        var point: TrackPoint?
        var turn: TurnMetrics?
        var side: Side?
        var packet: Data?
        var phone: [Double]?
    }

    func testRowKeepsArrivalAndReadsOldRows() throws {
        let row = RunJournal.Row(side: .left, packet: Data([1, 2, 3]), arrival: 12.345678)
        let back = try PropertyListDecoder().decode(RunJournal.Row.self, from: PropertyListEncoder().encode(row))
        XCTAssertEqual(back.arrival, 12.345678)

        let old = try PropertyListEncoder().encode(RowBeforeArrival(side: .right, packet: Data([4, 5])))
        let read = try PropertyListDecoder().decode(RunJournal.Row.self, from: old)
        XCTAssertEqual(read.packet, Data([4, 5]))
        XCTAssertEqual(read.side, .right)
        XCTAssertNil(read.arrival)
    }
}
#endif
