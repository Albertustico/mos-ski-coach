#if canImport(SQLite3)
import Foundation
import MosFusion
import SQLite3
import XCTest
@testable import MosCoachCore

/// Interrupted recordings, full disk and damaged files. All data is made up.
final class JournalStorageTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private var url: URL { folder.appendingPathComponent("Piste-v1.sqlite") }
    private let day = Date(timeIntervalSince1970: 1_700_086_400)

    private func turn(_ i: Int) -> TurnMetrics {
        var m = TurnMetrics()
        m.start = Double(i * 2); m.duration = 1.8; m.isRight = i % 2 == 0
        m.maxEdge = 40; m.maxEdgeInside = 35; m.reliable = true; m.speed = 11
        return m
    }

    private func point(_ s: Int, speed: Double = 11) -> TrackPoint {
        TrackPoint(t: Double(s), lat: 47.4 - Double(s) * 1e-4, lon: 12.2, speed: speed, alt: 1500 - 3 * Double(s), edgeLeft: 30, edgeRight: 32, g: 1.2)
    }

    private func finished(_ turns: [TurnMetrics]) -> FinishedRun {
        var s = RunSummary(turns: turns)
        s.start = turns.first?.start ?? 0; s.end = turns.last?.end ?? 0
        return FinishedRun(summary: s, turns: turns, jumps: [], track: [])
    }

    private func execute(_ text: String, on url: URL) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, text, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
    }

    // MARK: format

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

    /// The file was written by the journal code of 2.9: one closed day, then a complete run and one cut off by an empty battery.
    func testReadsJournalOfVersion29() throws {
        let package = (0..<3).reduce(URL(fileURLWithPath: #filePath)) { u, _ in u.deletingLastPathComponent() }
        try FileManager.default.copyItem(at: package.appendingPathComponent("Fixtures/journal/piste-2.9.sqlite"), to: url)
        let entries = try RunJournal(url).recover()
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.map(\.epoch), [day, day])
        XCTAssertEqual(entries.first?.run.turns.count, 8)
        XCTAssertEqual(entries.first?.run.jumps.count, 1)
        XCTAssertNil(entries.first?.run.summary.interrupted)
        let cut = try XCTUnwrap(entries.last?.run)
        XCTAssertEqual(cut.turns.count, 15)
        XCTAssertEqual(cut.track.count, 30)
        XCTAssertEqual(cut.summary.interrupted, true)
    }

    // MARK: interrupted recording

    func testInterruptedRunHasMeasuredTotalsButNoScore() throws {
        let j = try RunJournal(url)
        try j.begin(epoch: day, phone: false)
        for i in 0..<30 { try j.append(.init(point: point(i, speed: i == 10 ? -1 : 11))) }
        for i in 0..<15 { try j.append(.init(turn: turn(i))) }
        try j.flush()
        let s = try XCTUnwrap(RunJournal(url).recover().first?.run.summary)
        XCTAssertEqual(s.topSpeed, 11)
        XCTAssertEqual(s.distance, 29 * 11.1, accuracy: 2)
        XCTAssertEqual(s.descent, 87, accuracy: 0.01)
        XCTAssertEqual(s.medianEdge, 40)
        XCTAssertEqual(s.hasGap, true)
        XCTAssertNil(s.msi)
        XCTAssertNil(s.quality)
        XCTAssertNil(s.phone)
    }

    func testInterruptedPhoneRunStaysAPhoneRun() throws {
        let j = try RunJournal(url)
        try j.begin(epoch: day, phone: true)
        for i in 0..<10 {
            var m = TurnMetrics()
            m.start = Double(i * 2); m.duration = 2; m.isRight = i % 2 == 0; m.inclination = 20
            try j.append(.init(turn: m))
        }
        try j.flush()
        let s = try XCTUnwrap(RunJournal(url).recover().first?.run.summary)
        XCTAssertEqual(s.phone?.inclination, 20)
        XCTAssertEqual(s.phone?.leftSeconds, 2)
        XCTAssertEqual(s.interrupted, true)
    }

    /// The engine drops a descent without turns. Its points must not become the start of the next run.
    func testPointsOfADroppedDescentDoNotJoinTheNextRun() throws {
        let j = try RunJournal(url)
        try j.begin(epoch: day, phone: false)
        for i in 0..<5 { try j.append(.init(point: point(i))) }
        for i in 4000..<4010 { try j.append(.init(point: point(i))) }
        try j.append(.init(turn: turn(2002)))
        try j.flush()
        let run = try XCTUnwrap(RunJournal(url).recover().first?.run)
        XCTAssertEqual(run.track.count, 10)
        XCTAssertEqual(run.summary.start, 4000)
    }

    /// The battery can die at any byte of a write: every complete run before it has to be readable.
    func testEveryCutOfTheLogKeepsTheRunsBefore() throws {
        let j = try RunJournal(url)
        try j.begin(epoch: day, phone: false)
        let wal = URL(fileURLWithPath: url.path + "-wal")
        var ends = [Int]()
        for r in 0..<4 {
            for i in 0..<10 { try j.append(.init(turn: turn(r * 20 + i))) }
            try j.flush(run: finished((0..<10).map { turn(r * 20 + $0) }), epoch: day)
            ends.append(try Data(contentsOf: wal).count)
        }
        let main = try Data(contentsOf: url), log = try Data(contentsOf: wal)
        for cut in stride(from: ends[0], through: log.count, by: 1777) {
            let copy = folder.appendingPathComponent("cut-\(cut)")
            try main.write(to: copy)
            try log.prefix(cut).write(to: URL(fileURLWithPath: copy.path + "-wal"))
            let entries = try RunJournal(copy).recover()
            let whole = entries.filter { $0.run.summary.interrupted != true }.count
            XCTAssertGreaterThanOrEqual(whole, ends.filter { $0 <= cut }.count, "cut at \(cut)")
        }
    }

    // MARK: damage

    func testDamagedRowDoesNotCostTheOtherRuns() throws {
        let j = try RunJournal(url)
        try j.begin(epoch: day, phone: false)
        try j.append(.init(turn: turn(0)))
        try j.flush(run: finished([turn(0)]), epoch: day)
        for i in 10..<13 { try j.append(.init(turn: turn(i))); try j.flush() }
        execute("UPDATE log SET payload=x'00FF' WHERE id=(SELECT max(id)-1 FROM log)", on: url)
        let entries = try RunJournal(url).recover()
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.last?.run.turns.map(\.start), [20, 24])
    }

    /// If the record of a finished run is damaged, its turns are still there one by one.
    func testDamagedRunIsRebuiltFromItsTurns() throws {
        let j = try RunJournal(url)
        try j.begin(epoch: day, phone: false)
        for i in 0..<9 { try j.append(.init(turn: turn(i))) }
        try j.flush(run: finished((0..<9).map(turn)), epoch: day)
        execute("UPDATE log SET payload=x'' WHERE kind='run'", on: url)
        let entries = try RunJournal(url).recover()
        XCTAssertEqual(entries.first?.run.turns.count, 9)
        XCTAssertEqual(entries.first?.run.summary.interrupted, true)
    }

    func testUnreadableFileIsSetAsideAndRecordingGoesOn() throws {
        let garbage = Data(repeating: 0x5A, count: 9000)
        try garbage.write(to: url)
        let j = try RunJournal(url)
        try j.begin(epoch: day, phone: false)
        try j.append(.init(turn: turn(1)))
        try j.flush()
        XCTAssertEqual(try RunJournal(url).recover().count, 1)
        let kept = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains("damaged") }
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(try kept.first.map { try Data(contentsOf: $0) }, garbage)
    }

    func testDamagedPagesKeepTheReadableRunsAndTheJournalUsable() throws {
        do {
            let j = try RunJournal(url)
            try j.begin(epoch: day, phone: false)
            for r in 0..<60 {
                try j.append(.init(turn: turn(r * 20)))
                try j.flush(run: finished((0..<10).map { turn(r * 20 + $0) }), epoch: day)
            }
        }
        var bytes = try Data(contentsOf: url)
        let from = bytes.count * 3 / 4 / 4096 * 4096
        bytes.replaceSubrange(from..<bytes.count, with: Data(repeating: 0xFF, count: bytes.count - from))
        try bytes.write(to: url)
        let j = try RunJournal(url)
        let entries = try j.recover()
        XCTAssertGreaterThan(entries.filter { $0.run.turns.count == 10 }.count, 20)
        // the caller can fail before it has stored them, so they have to be there again
        XCTAssertEqual(try RunJournal(url).recover().count, entries.count)
        try j.flush(end: true)
        XCTAssertTrue(try RunJournal(url).recover().isEmpty)
    }

    // MARK: full disk

    /// A real write error of the system: files must not grow any more.
    private func withoutSpace(_ body: () throws -> Void) rethrows {
        var old = rlimit()
        #if os(Linux)
        let kind = __rlimit_resource_t(RLIMIT_FSIZE.rawValue)
        #else
        let kind = RLIMIT_FSIZE
        #endif
        getrlimit(kind, &old)
        let handler = signal(SIGXFSZ, SIG_IGN)
        var small = old
        small.rlim_cur = 4096
        setrlimit(kind, &small)
        defer { setrlimit(kind, &old); signal(SIGXFSZ, handler) }
        try body()
    }

    func testFullDiskLosesNothingOnceThereIsSpaceAgain() throws {
        let j = try RunJournal(url)
        try j.begin(epoch: day, phone: false)
        try j.append(.init(turn: turn(0)))
        try j.flush()
        try withoutSpace {
            XCTAssertThrowsError(try j.flush(run: finished([turn(0), turn(1)]), epoch: day))
            for i in 10..<20 { try? j.append(.init(turn: turn(i))) }
            XCTAssertThrowsError(try j.flush())
        }
        XCTAssertEqual(try RunJournal(url).recover().count, 1)      // what was written before is unharmed
        try j.flush(run: finished((10..<20).map(turn)), epoch: day)
        let entries = try RunJournal(url).recover()
        XCTAssertEqual(entries.map(\.run.turns.count), [2, 10])
        XCTAssertTrue(entries.allSatisfy { $0.run.summary.interrupted != true })
    }

    func testRecordingStartedOnAFullDiskKeepsItsDate() throws {
        let j = try RunJournal(url)
        try withoutSpace { XCTAssertThrowsError(try j.begin(epoch: day, phone: true)) }
        try j.append(.init(turn: turn(3)))
        try j.flush()
        let entry = try XCTUnwrap(RunJournal(url).recover().first)
        XCTAssertEqual(entry.epoch, day)
        XCTAssertNotNil(entry.run.summary.phone)
    }

    // MARK: long days

    /// An hour of phone motion at 100 Hz. Recovery runs while the app starts, where iOS allows only seconds.
    func testRecoveryDoesNotReadRawData() throws {
        let j = try RunJournal(url)
        try j.begin(epoch: day, phone: true)
        for i in 0..<360_000 {
            let t = Double(i) / 100
            try j.append(.init(phone: [t, 0.1, -1, 0.2, t, 0.3, 0.1, 5, 6, 7]))
            if i % 100 == 0 { try j.append(.init(point: point(i / 100))) }
        }
        try j.flush()
        let begin = Date()
        let entries = try RunJournal(url).recover()
        XCTAssertLessThan(Date().timeIntervalSince(begin), 1)
        XCTAssertEqual(entries.first?.run.track.count, 3600)
    }
}
#endif
