import Foundation
import XCTest
@testable import MosCoachCore

/// All ski days and Health objects are made up. Nothing here touches HealthKit.
final class HealthLedgerTests: XCTestCase {
    private func date(_ s: Double) -> Date { Date(timeIntervalSince1970: 1_700_086_400 + s) }

    private func day(_ start: Double = 100, runs: [Double] = [110, 200]) -> HealthDay {
        HealthDay(start: date(start), end: date(start + 400), height: 120,
                  runs: runs.map { .init(start: date($0), end: date($0 + 30), distance: 300) })
    }

    private func ticket(_ step: HealthLedger.Step?, file: StaticString = #filePath, line: UInt = #line) throws -> HealthLedger.Ticket {
        switch step {
        case .save(let t), .remove(let t): return t
        default: XCTFail("no work: \(String(describing: step))", file: file, line: line); throw CancellationError()
        }
    }

    private func object(_ session: UUID?, _ revision: Int?, workout: Bool = false) -> HealthObject {
        HealthObject(id: UUID(), session: session, revision: revision, isWorkout: workout)
    }

    func testOnlyObjectsOfTheSameSkiDayGo() {
        let a = UUID(), b = UUID()
        // b lies inside the time of a, and one object is from a version without IDs
        let found = [object(a, 1, workout: true), object(a, 1), object(b, 1, workout: true), object(b, 1), object(nil, nil)]
        let plan = HealthCleanup(found, session: a, revision: 2)
        XCTAssertEqual(plan.outdated, [found[0].id, found[1].id])
        XCTAssertEqual(plan.leftovers, [])
        XCTAssertFalse(plan.stored)
    }

    /// Calories count without the pauses. A day without one looks as before, so it is not written again.
    func testAPauseChangesOnlyTheDayItIsIn() throws {
        func day(active: Double?) -> HealthDay {
            HealthDay(start: date(0), end: date(500), height: 120, runs: [.init(start: date(10), end: date(430), distance: 300, active: active)])
        }
        XCTAssertEqual(day(active: nil).runs[0].active, 420)
        XCTAssertEqual(day(active: 120).runs[0].active, 120)
        func written(_ first: HealthDay, then second: HealthDay) throws -> Bool {
            var ledger = HealthLedger()
            ledger.finish(first, enabled: true)
            let t = try ticket(ledger.step(first, enabled: true))
            ledger.stored(t)
            ledger.done(t, holdsDay: true)
            return ledger.changed(second, enabled: true)
        }
        XCTAssertFalse(try written(day(active: nil), then: day(active: 420)))
        XCTAssertTrue(try written(day(active: nil), then: day(active: 120)))
    }

    func testARepeatAfterACrashAddsNoCopy() {
        let a = UUID()
        let complete = [object(a, 2, workout: true), object(a, 2), object(a, 1, workout: true)]
        let plan = HealthCleanup(complete, session: a, revision: 2)
        XCTAssertTrue(plan.stored)
        XCTAssertEqual(plan.outdated, [complete[2].id])
        // samples without their workout are a save that was cut off
        let cut = [object(a, 2), object(a, 1, workout: true)]
        let again = HealthCleanup(cut, session: a, revision: 2)
        XCTAssertFalse(again.stored)
        XCTAssertEqual(again.leftovers, [cut[0].id])
        XCTAssertEqual(again.outdated, [cut[1].id])
    }

    func testIdentityAndRevisionSurviveARestart() throws {
        var ledger = HealthLedger()
        XCTAssertTrue(ledger.finish(day(), enabled: true))
        let first = try ticket(ledger.step(day(), enabled: true))
        var read = try JSONDecoder().decode(HealthLedger.self, from: JSONEncoder().encode(ledger))
        let again = try ticket(read.step(day(), enabled: true))
        XCTAssertEqual(again, first)
        read.stored(again)
        read.done(again, holdsDay: true)
        XCTAssertEqual(read.pending, [])
        // the same content is no new revision
        XCTAssertFalse(read.changed(day(), enabled: true))
        XCTAssertTrue(read.changed(day(runs: [110]), enabled: true))
        let next = try ticket(read.step(day(runs: [110]), enabled: true))
        XCTAssertEqual(next.session, first.session)
        XCTAssertEqual(next.revision, first.revision + 1)
    }

    func testTwoDaysWithinOneMillisecondStayTwo() {
        var ledger = HealthLedger()
        ledger.finish(day(100.0001), enabled: true)
        ledger.finish(day(100.0004), enabled: true)
        XCTAssertEqual(Set(ledger.entries.values.map(\.session)).count, 2)
    }

    func testNothingIsSavedAfterOptOut() throws {
        var ledger = HealthLedger()
        ledger.finish(day(), enabled: true)
        let queued = try ticket(ledger.step(day(), enabled: true))
        ledger.optOut()
        XCTAssertFalse(ledger.maySave(queued, enabled: false))
        XCTAssertEqual(ledger.step(day(), enabled: false), .hold)
        // switched on again: what was queued before stays invalid and the day is not created behind the rider's back
        XCTAssertFalse(ledger.maySave(queued, enabled: true))
        XCTAssertEqual(ledger.step(day(), enabled: true), .hold)
    }

    func testNoDayIsCreatedWhileOff() {
        var ledger = HealthLedger()
        XCTAssertFalse(ledger.finish(day(), enabled: false))
        XCTAssertFalse(ledger.changed(day(), enabled: false))
        XCTAssertTrue(ledger.entries.isEmpty)
    }

    func testWhileOffASavedDayCanOnlyBeRemoved() throws {
        var ledger = HealthLedger()
        ledger.finish(day(), enabled: true)
        let t = try ticket(ledger.step(day(), enabled: true))
        ledger.stored(t)
        ledger.done(t, holdsDay: true)
        ledger.optOut()
        ledger.changed(day(runs: [110]), enabled: false)
        XCTAssertEqual(ledger.step(day(runs: [110]), enabled: false), .hold)
        // the export is switched on again: the correction of a saved day may be written
        guard case .save = ledger.step(day(runs: [110]), enabled: true) else { return XCTFail() }
        ledger.changed(day(runs: []), enabled: false)
        guard case .remove = ledger.step(day(runs: []), enabled: false) else { return XCTFail() }
    }

    func testANewerAnswerStopsTheOlderWrite() throws {
        var ledger = HealthLedger()
        ledger.finish(day(), enabled: true)
        let old = try ticket(ledger.step(day(), enabled: true))
        ledger.changed(day(runs: [110]), enabled: true)
        XCTAssertFalse(ledger.isCurrent(old))
        XCTAssertFalse(ledger.maySave(old, enabled: true))
        ledger.done(old, holdsDay: true)
        XCTAssertEqual(ledger.pending, [day().key])
    }

    func testADayWithoutConfirmedRunsIsNotEntered() {
        var ledger = HealthLedger()
        XCTAssertFalse(ledger.finish(day(runs: []), enabled: true))
        XCTAssertTrue(ledger.entries.isEmpty)
    }
}
