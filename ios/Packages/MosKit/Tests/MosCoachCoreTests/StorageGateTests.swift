import Foundation
import MosCoachCore
import XCTest

final class StorageGateTests: XCTestCase {
    private struct Full: Error {}

    func testNothingStartsWithATemporaryDatabase() {
        var gate = StorageGate()
        gate.report(.database)
        var recovered = 0
        XCTAssertFalse(gate.repair(reopen: { false }, recover: { recovered += 1; return true }))
        XCTAssertEqual(recovered, 0)                    // nothing may be brought into a database that is gone after closing the app
        XCTAssertNil(gate.begin(journal: { XCTFail("no recording"); return 1 }, session: { 1 }))
        XCTAssertNotNil(gate.message(recording: false))
    }

    func testAReopenedDatabaseGetsTheRunsOfTheJournalFirst() {
        var gate = StorageGate()
        gate.report(.database)
        XCTAssertFalse(gate.repair(reopen: { true }, recover: { false }))
        XCTAssertEqual(gate.faults, [.recovery])
        XCTAssertNil(gate.begin(journal: { 1 }, session: { 1 }))
        XCTAssertTrue(gate.repair(reopen: { XCTFail("is open"); return false }, recover: { true }))
        XCTAssertTrue(gate.isSound)
        XCTAssertNotNil(gate.begin(journal: { 1 }, session: { 1 }))
    }

    func testAFaultStaysUntilTheSameThingWorks() {
        var gate = StorageGate()
        XCTAssertNil(gate.begin(journal: { throw Full() }, session: { XCTFail("no journal, no session"); return 1 }) as (journal: Int, session: Int)?)
        XCTAssertEqual(gate.faults, [.journal])
        XCTAssertFalse(gate.keepsTurns)
        XCTAssertNotNil(gate.message(recording: true))
        XCTAssertNil(gate.begin(journal: { 1 }, session: { nil as Int? }))
        XCTAssertEqual(gate.faults, [.database])
        // the database was open all the time, so START can go on as soon as there is space
        XCTAssertTrue(gate.repair(reopen: { true }, recover: { true }))
        XCTAssertNotNil(gate.begin(journal: { 1 }, session: { 1 }))
        XCTAssertNil(gate.message(recording: true))
    }

    func testTheMostBasicFaultIsShown() {
        var gate = StorageGate()
        gate.report(.journal); gate.report(.recovery)
        let recovery = gate.message(recording: false)
        gate.solved(.journal)
        XCTAssertEqual(gate.message(recording: false), recovery)
        XCTAssertTrue(gate.keepsTurns)                  // the journal has the run that the database did not take
    }
}
