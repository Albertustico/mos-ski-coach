import Foundation
import XCTest
@testable import MosCoachCore
@testable import MosFusion

/// Independent checks of requests, exports and Health (N01, N12, N13). Made-up data, nothing touches HealthKit.
final class QANightCoachTests: XCTestCase {
    /// Muted, silent and unsafe always win, whatever else is allowed.
    func testNoCombinationSpeaksAgainstMuteOrSafety() {
        for phase in [VoicePhase.ride, .lift, .stopped, .uncertain] { for bits in 0..<64 {
            func on(_ i: Int) -> Bool { bits >> i & 1 == 1 }
            let r = SpokenRequest(recording: on(0), phase: phase, byTap: on(1), muted: on(2), silentMode: on(3), liftOnly: on(4), listening: on(5))
            if on(2) || on(3) || on(5) { XCTAssertNotNil(r.refusal) }
            if on(0), !phase.resting { XCTAssertNotNil(r.refusal, "\(phase)") }
            if !on(0), !on(1) { XCTAssertNotNil(r.refusal) }
        } }
    }

    /// iOS names the same temporary folder with and without "/private".
    func testTheTemporaryFolderIsTheSameWithAndWithoutPrivate() {
        let short = "/var/mobile/Containers/Data/Application/A/tmp/AltoExports", file = "/export/1/a.csv"
        for (root, path) in [(short, "/private" + short + file), ("/private" + short, short + file), (short, short + file)] {
            XCTAssertTrue(ExportFiles(root: URL(fileURLWithPath: root)).owns(URL(fileURLWithPath: path)), path)
        }
        let files = ExportFiles(root: URL(fileURLWithPath: short))
        for other in [short, short + "2/export/1/a.csv", "/private/var/mobile/a.csv", short + "/../a.csv", "/private/tmp/AltoExports/export/1/a.csv"] {
            XCTAssertFalse(files.owns(URL(fileURLWithPath: other)), other)
            XCTAssertThrowsError(try files.remove(URL(fileURLWithPath: other)))
        }
    }

    /// Switched off while a write waits, then a run is deleted: nothing is saved, and a day Health never held stays unsaved.
    func testOptOutWhileAWriteWaits() throws {
        func date(_ s: Double) -> Date { Date(timeIntervalSince1970: 1_798_000_000 + s) }
        func day(_ runs: Int) -> HealthDay {
            HealthDay(start: date(0), end: date(900), height: 100, runs: (0..<runs).map { .init(start: date(Double($0) * 100), end: date(Double($0) * 100 + 60), distance: 300) })
        }
        var ledger = HealthLedger()
        ledger.finish(day(2), enabled: true)
        guard case .save(let t)? = ledger.step(day(2), enabled: true) else { return XCTFail() }
        ledger.optOut()
        ledger.changed(day(1), enabled: false)
        XCTAssertFalse(ledger.maySave(t, enabled: true))
        XCTAssertFalse(ledger.isCurrent(t))
        XCTAssertEqual(ledger.step(day(1), enabled: false), .hold)
        // the app tells the rider about a waiting correction only if Health holds the day
        XCTAssertEqual(ledger.entry(day(1).key)?.saved, false)
        // the last run is gone too: only a removal is left, also while the export is off
        ledger.changed(day(0), enabled: false)
        guard case .remove? = ledger.step(day(0), enabled: false) else { return XCTFail() }
    }

    /// Crash after the run was stored and before the profile was: learned once at the next start, never twice.
    func testARunIsLearnedOnceAcrossACrashAndARecovery() throws {
        let start = Date(timeIntervalSince1970: 1_798_000_000)
        let run = RunMark(id: UUID(), start: start, end: start.addingTimeInterval(60))
        let onDisk = LearnedRuns(since: .distantPast)
        var first = onDisk
        XCTAssertTrue(first.admit(run))             // lost with the crash
        var next = try JSONDecoder().decode(LearnedRuns.self, from: JSONEncoder().encode(onDisk))
        XCTAssertEqual(next.pending([run, run]), [run])
        XCTAssertTrue(next.admit(run))
        // the recovery finds the same run again, once with its ID and once rebuilt without one
        XCTAssertTrue(next.pending([run, RunMark(id: nil, start: run.start, end: run.end)]).isEmpty)
    }
}
