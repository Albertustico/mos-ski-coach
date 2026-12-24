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
        let both = gate.message(recording: false)
        gate.solved(.journal)
        XCTAssertNotEqual(gate.message(recording: false), both)     // without the journal nothing at all is kept
        XCTAssertTrue(gate.keepsTurns)                  // the journal has the run that the database did not take
    }

    func testTheJournalAloneOnlyRecordsAfterAQuestion() {
        var gate = StorageGate()
        XCTAssertNil(gate.beginSecured(journal: { XCTFail("nothing is missing"); return 1 }))
        gate.report(.database)
        XCTAssertTrue(gate.maySecure)
        XCTAssertNil(gate.beginSecured(journal: { throw Full() }) as Int?)      // START stays locked
        XCTAssertFalse(gate.isSecuredOnly)
        XCTAssertEqual(gate.faults, [.journal, .database])
        let locked = gate.message(recording: false)
        XCTAssertEqual(gate.beginSecured(journal: { 1 }), 1)
        XCTAssertTrue(gate.isSecuredOnly)
        XCTAssertFalse(gate.keepsTurns)                 // no level and no best value
        let secured = gate.message(recording: true)
        XCTAssertNotNil(secured)
        XCTAssertNotEqual(secured, locked)
        gate.report(.journal)                           // now nothing is kept any more, and that matters more
        XCTAssertNotEqual(gate.message(recording: true), secured)
        gate.solved(.journal)
        gate.endSecured()
        XCTAssertEqual(gate.faults, [.database])
        XCTAssertTrue(gate.repair(reopen: { true }, recover: { true }))
        XCTAssertTrue(gate.isSound && gate.keepsTurns)
        XCTAssertNil(gate.beginSecured(journal: { 1 }))
    }
}
