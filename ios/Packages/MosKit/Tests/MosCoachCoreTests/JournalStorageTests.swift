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

    /// Paused by hand after a few metres, resumed 20 s later, then the app crashed.
    /// One point has no duration, so there was nothing to interrupt.
    func testASinglePointIsNoRun() throws {
        let j = try RunJournal(url)
        try j.begin(epoch: day, phone: false)
        try j.append(.init(point: point(0)))
        try j.flush()
        XCTAssertTrue(try RunJournal(url).recover().isEmpty)
        try j.append(.init(point: point(1)))
        try j.flush()
        XCTAssertEqual(try RunJournal(url).recover().first?.run.track.count, 2)
    }

    func testPointsBeforeAPauseDoNotJoinTheNextRun() throws {
        let j = try RunJournal(url)
        try j.begin(epoch: day, phone: false)
        for i in 0..<5 { try j.append(.init(point: point(i))) }
        try j.append(.init(turn: turn(1)))
        try j.cut()
        try j.flush()
        XCTAssertTrue(try RunJournal(url).recover().isEmpty)        // crash during the pause
        for i in 25..<45 { try j.append(.init(point: point(i))) }
        for i in 13..<20 { try j.append(.init(turn: turn(i))) }
        try j.flush()

        let again = try RunJournal(url), entries = try again.recover()
        XCTAssertEqual(again.unreadable, 0)
        XCTAssertEqual(entries.count, 1)
        let run = try XCTUnwrap(entries.first?.run)
        XCTAssertEqual(entries.first?.epoch, day)
        XCTAssertEqual(run.track.map(\.t), (25..<45).map(Double.init))
        XCTAssertEqual(run.turns.count, 7)
        XCTAssertEqual(run.summary.start, 25)
        XCTAssertEqual(run.summary.distance, 19 * 11.1, accuracy: 2)
    }

    /// A complete run before the pause stays.
    func testRunsKeepTheZoneOfTheirRecording() throws {
        var j = try RunJournal(url)
        try j.begin(epoch: Date(timeIntervalSince1970: 1_800_000_000), phone: false, zone: "America/Vancouver")
        try j.flush(run: finished((0..<8).map(turn)), epoch: Date(timeIntervalSince1970: 1_800_000_000), id: UUID())
        try j.begin(epoch: Date(timeIntervalSince1970: 1_800_100_000), phone: false, zone: "Europe/Vienna")
        for s in 0..<20 { try j.append(.init(point: point(s))) }
        try j.flush()
        try j.begin(epoch: Date(timeIntervalSince1970: 1_800_200_000), phone: false)        // as an earlier version writes it
        for s in 0..<20 { try j.append(.init(point: point(s))) }
        try j.flush()
        j = try RunJournal(url)
        XCTAssertEqual(try j.recover().map(\.zone), ["America/Vancouver", "Europe/Vienna", nil])
        XCTAssertEqual(j.unreadable, 0)
    }

    /// Two recordings that only the journal has, then a crash in a third one. The database takes the runs one by one and fails in between.
    func testRunsWithoutADatabaseArriveOnceAcrossRestarts() throws {
        let ids = (0..<3).map { _ in UUID() }
        func record(_ epoch: Date, _ runs: [UUID]) throws {
            let j = try RunJournal(url)
            try j.begin(epoch: epoch, phone: false, zone: "Europe/Vienna")
            for (n, id) in runs.enumerated() {
                let turns = (0..<8).map { turn($0 + 100 * n) }
                for m in turns { try j.append(.init(turn: m)) }
                try j.flush(run: finished(turns), epoch: epoch, id: id)
            }
            try j.flush()                               // STOP without an end mark: the database has nothing
        }
        try record(day, [ids[0], ids[1]])
        try record(day.addingTimeInterval(7200), [ids[2]])
        let open = try RunJournal(url)
        try open.begin(epoch: day.addingTimeInterval(14_400), phone: false, zone: "Europe/Vienna")
        for s in 0..<20 { try open.append(.init(point: point(s))) }
        try open.flush()

        var saved = [RunJournal.Entry]()
        /// As the app does it at the start and at START.
        func takeOver(_ limit: Int) throws {
            let j = try RunJournal(url)
            for e in try j.recover() where !saved.contains(where: { $0.mark.covers(e.mark, cutOff: e.cutOff) }) {
                guard saved.count < limit else { return }
                saved.append(e)
            }
            try j.flush(end: true)
        }
        try takeOver(0)
        try takeOver(2)
        XCTAssertEqual(saved.count, 2)
        try takeOver(.max)
        try takeOver(.max)
        XCTAssertEqual(saved.map(\.id), ids + [nil])
        XCTAssertEqual(saved.map(\.run.turns.count), [8, 8, 8, 0])
        XCTAssertEqual(saved.last?.run.track.count, 20)
        XCTAssertTrue(saved.allSatisfy { $0.zone == "Europe/Vienna" })
        XCTAssertEqual(saved.map(\.epoch), [0, 0, 7200, 14_400].map(day.addingTimeInterval))
        XCTAssertEqual(try RunJournal(url).recover().count, 0)
        XCTAssertEqual(try RunJournal(url).finishedRuns().count, 4)         // also there for a database that has to be made again
    }

    func testPauseKeepsTheFinishedRun() throws {
        let j = try RunJournal(url)
        try j.begin(epoch: day, phone: false)
        for i in 0..<8 { try j.append(.init(turn: turn(i))) }
        try j.flush(run: finished((0..<8).map(turn)), epoch: day)
        try j.cut()
        try j.flush()
        try j.append(.init(point: point(60)))
        try j.append(.init(point: point(61)))
        try j.flush()
        let runs = try RunJournal(url).recover().map(\.run)
        XCTAssertEqual(runs.map(\.turns.count), [8, 0])
        XCTAssertNil(runs.first?.summary.interrupted)
        XCTAssertEqual(runs.last?.track.map(\.t), [60, 61])
    }

    /// The boots fell silent, then the app crashed: the way stays, its angles are unknown.
    func testInterruptedRunKeepsTheTrackWithoutBootData() throws {
        let j = try RunJournal(url)
        try j.begin(epoch: day, phone: false)
        var live = LiveState()
        live.edgeLeft = 41; live.edgeRight = 43; live.g = 1.4
        for i in 0..<20 {
            live.stale = i >= 10
            let fix = LocationFix(t: Double(i), lat: 47.4 - Double(i) * 1e-4, lon: 12.2, speed: 11, course: 180, accuracy: 5)
            try j.append(.init(point: TrackPoint(t: fix.t, fix: fix, speed: 11, alt: 1500 - Double(i), live: live)))
        }
        for i in 0..<5 { try j.append(.init(turn: turn(i))) }
        try j.flush()
        let run = try XCTUnwrap(RunJournal(url).recover().first?.run)
        XCTAssertEqual(run.track.count, 20)
        XCTAssertEqual(run.summary.distance, 19 * 11.1, accuracy: 2)
        XCTAssertEqual(run.track.map { $0.strongestEdge() }, (0..<20).map { $0 < 10 ? 43 : nil })
        XCTAssertEqual(run.track.map(\.knownG), (0..<20).map { $0 < 10 ? 1.4 : nil })
        XCTAssertEqual(run.track.last?.accuracy, 5)
    }

    /// A crash in a gondola must not add a ski run.
    func testInterruptedDescentWithoutTurnsWaitsForConfirmation() throws {
        let j = try RunJournal(url)
        try j.begin(epoch: day, phone: false)
        for i in 0..<60 { try j.append(.init(point: point(i))) }
        try j.flush()
        let s = try XCTUnwrap(RunJournal(url).recover().first?.run.summary)
        XCTAssertGreaterThan(s.descent, 100)
        XCTAssertNil(s.confirmed)
        XCTAssertFalse(s.countsInTotals)
    }

    /// Edges of rejected turns are not measurements, also after a crash.
    func testInterruptedRunWithoutRatedTurnsIsNotMeasured() throws {
        for rated in [false, true] {
            let file = folder.appendingPathComponent("rated-\(rated)")
            let j = try RunJournal(file)
            try j.begin(epoch: day, phone: false)
            for i in 0..<8 {
                var m = turn(i)
                m.reliable = rated && i == 0
                try j.append(.init(turn: m))
            }
            try j.flush()
            let s = try XCTUnwrap(RunJournal(file).recover().first?.run.summary)
            XCTAssertEqual(s.measured, rated)
            XCTAssertEqual(s.turnCount, 8)
            XCTAssertEqual(try s.known()["maxEdge"], rated ? .int(40) : .null)
            let stored = try JSONDecoder().decode(RunSummary.self, from: StoredRun.data(s))
            XCTAssertEqual(stored.measured, rated)
        }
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
        XCTAssertFalse(s.measured)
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

    // The times in the rows begin anew with every start of the app. `broken`: which starts have a damaged record.
    private func starts(_ epochs: [Date], broken: [Int]) throws {
        let j = try RunJournal(url)
        for (n, epoch) in epochs.enumerated() {
            try j.begin(epoch: epoch, phone: false)
            for i in 0..<3 { try j.append(.init(turn: turn(10 * n + i))) }
            try j.flush()
        }
        for n in broken { execute("UPDATE log SET payload=x'00FF' WHERE id=(SELECT id FROM log WHERE kind='boots' ORDER BY id LIMIT 1 OFFSET \(n))", on: url) }
    }

    func testARecordingWithoutItsStartBelongsToNoDay() throws {
        let june = Date(timeIntervalSince1970: 1_782_820_800), july = june.addingTimeInterval(86_400)
        try starts([june, july], broken: [1])
        let entries = try RunJournal(url).recover()
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.map(\.run.turns.count), [3, 3])
        XCTAssertEqual(entries.map(\.run.summary.dayUnknown), [nil, true])
        XCTAssertEqual(entries.map(\.run.summary.countsInTotals), [true, false])
        XCTAssertFalse(entries[1].run.summary.needsConfirmation)
        var answered = entries[1].run.summary
        answered.confirmed = true
        XCTAssertFalse(answered.countsInTotals)
        // also after it went through the database
        XCTAssertEqual(StoredRun.summary(StoredRun.data(answered, id: nil))?.dayUnknown, true)
    }

    func testDamagedStartsInARowAndASoundOneAfterThem() throws {
        try starts([day, day.addingTimeInterval(86_400), day.addingTimeInterval(200_000), day.addingTimeInterval(300_000)], broken: [0, 1, 2])
        let first = try RunJournal(url).recover()
        XCTAssertEqual(first.map(\.run.summary.dayUnknown), [true, true, true, nil])
        XCTAssertEqual(first.last?.mark.start, day.addingTimeInterval(300_000 + 60))
        XCTAssertEqual(Set(first.compactMap(\.id)).count, 3)
        // opened again nothing arrives twice, and nothing passes for a run that only has the same times
        let again = try RunJournal(url).recover()
        XCTAssertEqual(again.map(\.id), first.map(\.id))
        XCTAssertTrue(again.allSatisfy { $0.isAmong(first.map(\.mark)) })
        let long = RunMark(id: UUID(), start: .distantPast, end: .distantFuture), old = RunMark(id: nil, start: .distantPast, end: .distantFuture)
        XCTAssertFalse(first[0].isAmong([long, old]))
        // a deleted one stays deleted, and only that one
        _ = try RunJournal(url).forget(first[1].mark)
        XCTAssertEqual(try RunJournal(url).recover().map(\.id), [first[0].id, first[2].id, nil])
    }

    /// The times begin with every start of the app, so two recordings of a day lie over each other as soon as one start is unknown.
    func testDeletingARunOfAnUnknownDayTakesNoOtherWithIt() throws {
        let j = try RunJournal(url)
        for (turns, from) in [(30..<36, day), (20..<50, day.addingTimeInterval(7200))] {
            try j.begin(epoch: from, phone: false)
            for i in turns { try j.append(.init(turn: turn(i))) }
            try j.flush()
        }
        execute("UPDATE log SET payload=x'00FF' WHERE id=(SELECT max(id) FROM log WHERE kind='boots')", on: url)
        let entries = try RunJournal(url).recover()
        XCTAssertEqual(entries.map(\.run.summary.dayUnknown), [nil, true])
        let unknown = entries[1], sound = entries[0]
        // as the database and a file give it back
        let stored = RunMark(StoredRun.data(unknown.run.summary, id: unknown.id), start: unknown.mark.start, end: unknown.mark.end)
        XCTAssertEqual(stored, unknown.mark)
        XCTAssertFalse(sound.isAmong([stored]))
        XCTAssertFalse(unknown.isAmong([sound.mark]))
        XCTAssertFalse(TransferRun.same(stored, RunMark(id: nil, start: stored.start, end: stored.end)))
        _ = try RunJournal(url).forget(stored)
        XCTAssertEqual(try RunJournal(url).deletedRuns(), [stored])
        XCTAssertEqual(try RunJournal(url).recover().map(\.mark), [sound.mark])
    }

    /// A finished run of the same recording still knows when it began.
    func testAFinishedRunTellsTheDayOfItsRecording() throws {
        let j = try RunJournal(url)
        try j.begin(epoch: day, phone: false)
        try j.append(.init(turn: turn(0)))
        try j.flush(run: finished([turn(0)]), epoch: day)
        for i in 10..<13 { try j.append(.init(turn: turn(i))) }
        try j.flush()
        execute("UPDATE log SET payload=x'00FF' WHERE kind='boots'", on: url)
        let entries = try RunJournal(url).recover()
        XCTAssertEqual(entries.map(\.run.summary.dayUnknown), [nil, nil])
        XCTAssertEqual(entries.last?.mark.start, day.addingTimeInterval(20))
    }

    /// If the record of a finished run is damaged, its turns are still there one by one.
    func testAWithdrawnTurnDoesNotComeBack() throws {
        let url = folder.appendingPathComponent("withdrawn.sqlite")
        do {
            let j = try RunJournal(url)
            try j.begin(epoch: Date(timeIntervalSince1970: 0), phone: false)
            for i in 0..<6 { try j.append(.init(turn: turn(i))) }
            try j.flush()
            try j.append(.init(withdrawn: turn(4).end))
            try j.append(.init(turn: turn(9)))
            try j.flush()
        }
        let turns = try XCTUnwrap(RunJournal(url).recover().first).run.turns
        XCTAssertEqual(turns.map(\.start), [0, 1, 2, 3, 9].map { turn($0).start })
        XCTAssertEqual(try JSONDecoder().decode(RunJournal.Row.self, from: Data("{}".utf8)).withdrawn, nil)
    }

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
    private func withoutSpace(beyond bytes: Int = 4096, _ body: () throws -> Void) rethrows {
        var old = rlimit()
        #if os(Linux)
        let kind = __rlimit_resource_t(RLIMIT_FSIZE.rawValue)
        #else
        let kind = RLIMIT_FSIZE
        #endif
        getrlimit(kind, &old)
        let handler = signal(SIGXFSZ, SIG_IGN)
        var small = old
        small.rlim_cur = rlim_t(bytes)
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

    /// What STOP asks before it lets go of the journal.
    func testAJournalThatCannotWriteHoldsTheRunUntilItCan() throws {
        let j = try RunJournal(url), id = UUID()
        try j.begin(epoch: day, phone: false)
        try j.append(.init(turn: turn(0)))
        try j.flush()
        XCTAssertFalse(j.holdsRecords)
        var other: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &other), SQLITE_OK)
        defer { sqlite3_close(other) }
        XCTAssertEqual(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        try j.append(.init(turn: turn(1)))
        XCTAssertThrowsError(try j.flush(run: finished([turn(0), turn(1)]), epoch: day, id: id))
        for _ in 0..<2 { XCTAssertThrowsError(try j.flush()); XCTAssertTrue(j.holdsRecords) }
        // the app is ended now: only the turn from before is left, and it is marked as cut off
        XCTAssertEqual(try RunJournal(url).recover().map(\.run.summary.interrupted), [true])
        sqlite3_exec(other, "ROLLBACK", nil, nil, nil)
        for _ in 0..<3 { try j.flush(); XCTAssertFalse(j.holdsRecords) }
        for _ in 0..<2 {
            let entries = try RunJournal(url).recover()
            XCTAssertEqual(entries.map(\.id), [id])
            XCTAssertEqual(entries.map(\.run.turns.count), [2])
        }
        XCTAssertEqual(try RunJournal(url).finishedRuns().count, 1)
    }

    /// The disk stays full. Raw data is most of what waits, and without it the run still fits.
    func testAFullDiskStillTakesTheRunWithoutItsRawData() throws {
        let j = try RunJournal(url), id = UUID()
        try j.begin(epoch: day, phone: false)
        for i in 0..<40 { try j.append(.init(side: .left, packet: Data((0..<2000).map { _ in UInt8.random(in: 0...255) }), arrival: Double(i) / 100)) }
        try withoutSpace(beyond: 60_000) {
            XCTAssertThrowsError(try j.flush(run: finished([turn(0), turn(1)]), epoch: day, id: id), "the raw data is still missing")
            XCTAssertFalse(j.holdsRecords)
            XCTAssertEqual(try RunJournal(url).recover().map(\.id), [id], "a new start of the app finds the run")
        }
        try j.flush()
        XCTAssertEqual(try RunJournal(url).recover().map(\.id), [id])
    }

    // MARK: notes for whoever calculates a recording again

    /// All rows of the file in their order.
    private func rows() throws -> [RunJournal.Row] {
        var db: OpaquePointer?, stmt: OpaquePointer?, out = [RunJournal.Row]()
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_finalize(stmt); sqlite3_close(db) }
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT payload FROM log WHERE kind IN ('data','raw') ORDER BY id", -1, &stmt, nil), SQLITE_OK)
        while sqlite3_step(stmt) == SQLITE_ROW {
            let data = Data(bytes: sqlite3_column_blob(stmt, 0), count: Int(sqlite3_column_bytes(stmt, 0)))
            out += try PropertyListDecoder().decode([RunJournal.Row].self, from: data)
        }
        return out
    }

    func testNotesStayWhenTheRawDataIsDeleted() throws {
        let mount = MountCalibration(rBS: Mat3(Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1)), theta0: 3.25)
        let notes = [JournalNote(.restored, side: .left, t: 1.5, after: 0, mount: mount), JournalNote(.syncSent, side: .right, t: 2, after: 26),
                     JournalNote(.calibrated, side: .left, t: 9.123456789, after: 210, mount: mount), JournalNote(.init(rawValue: "of a later version"))]
        let j = try RunJournal(url), id = UUID()
        try j.begin(epoch: day, phone: false)
        for n in notes { try j.append(.init(note: n)); try j.append(.init(side: .left, packet: Data(count: 88), arrival: 1)) }
        try j.append(.init(turn: turn(0)))
        try j.flush(run: finished([turn(0), turn(1)]), epoch: day, id: id, end: true)
        XCTAssertEqual(try rows().compactMap(\.note), notes)
        XCTAssertEqual(try RunJournal(url).recover().count, 0, "closed")
        XCTAssertEqual(try RunJournal(url).finishedRuns().count, 1)
        _ = try j.removeRawRecords()
        XCTAssertEqual(try rows().compactMap(\.note), notes)
        XCTAssertTrue(try rows().allSatisfy { $0.pack == nil })
        // none of them is taken for raw data that could still be deleted
        execute("VACUUM; PRAGMA wal_checkpoint(TRUNCATE);", on: url)
        XCTAssertEqual(try j.rawDataSize(), 0)
        // up to 727d881 a row did not know them
        let old = try PropertyListDecoder().decode([RowBeforeArrival].self, from: PropertyListEncoder().encode(notes.map { RunJournal.Row(note: $0) }))
        XCTAssertEqual(old.count, notes.count)
    }

    func testANoteAloneIsNoRun() throws {
        let j = try RunJournal(url)
        try j.begin(epoch: day, phone: false)
        try j.append(.init(note: JournalNote(.linkStarted, side: .left, t: 0, after: 0)))
        try j.flush()
        XCTAssertEqual(try RunJournal(url).recover().count, 0)
    }

    func testTheFileTellsHowMuchRawDataIsMissing() throws {
        let j = try RunJournal(url)
        try j.begin(epoch: day, phone: false)
        func fill(_ megabytes: Int) {
            for _ in 0..<megabytes { try? j.append(.init(side: .left, packet: Data((0..<1 << 20).map { _ in UInt8.random(in: 0...255) }))); try? j.flush() }
        }
        var first = 0
        withoutSpace(beyond: 60_000) { fill(20); first = j.droppedRaw }
        XCTAssertGreaterThan(first, 0)
        try j.flush()
        XCTAssertEqual(try rows().compactMap(\.note), [JournalNote(.droppedRaw, count: first)])
        try j.flush(); try j.append(.init(turn: turn(0))); try j.flush()
        XCTAssertEqual(try rows().compactMap(\.note).count, 1, "told once")
        XCTAssertEqual(try rows().filter { $0.packet != nil }.count, 20 - first)
        XCTAssertEqual(try RunJournal(url).recover().map(\.run.turns.count), [1])
    }

    /// The database has the run, the journal only its rows, and those go on for some seconds after its end.
    func testARunOfTheDatabaseIsNotRebuiltFromItsRows() throws {
        let j = try RunJournal(url)
        try j.begin(epoch: day, phone: false)
        for i in 0..<40 { try j.append(.init(point: point(i), turn: i % 2 == 0 ? turn(i / 2) : nil)) }
        try j.flush()
        let entry = try XCTUnwrap(RunJournal(url).recover().first)
        XCTAssertTrue(entry.cutOff)
        func stored(_ from: Double, _ to: Double) -> [RunMark] { [RunMark(id: UUID(), start: day.addingTimeInterval(from), end: day.addingTimeInterval(to))] }
        XCTAssertTrue(entry.isAmong(stored(0, 35)))
        XCTAssertTrue(entry.isAmong(stored(-3, 34)))
        XCTAssertFalse(entry.isAmong(stored(-60, 2)), "the run before, not this one")
        XCTAssertFalse(entry.isAmong(stored(39, 90)), "the run after")
        XCTAssertFalse(entry.isAmong(stored(100, 160)))
        var run = entry.run
        run.summary.interrupted = nil
        XCTAssertFalse(RunJournal.Entry(epoch: day, run: run).isAmong(stored(5, 35)), "only a rebuilt run is compared this way")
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

    // MARK: deleting raw data

    /// Points and turns of all records, closed or not, and the number of raw rows.
    private func content(_ url: URL) throws -> (points: [Double], turns: [Double], raw: Int, runs: Int) {
        var db: OpaquePointer?, stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_finalize(stmt); sqlite3_close(db) }
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT kind,payload FROM log ORDER BY id", -1, &stmt, nil), SQLITE_OK)
        var result = (points: [Double](), turns: [Double](), raw: 0, runs: 0)
        while sqlite3_step(stmt) == SQLITE_ROW {
            let kind = String(cString: sqlite3_column_text(stmt, 0))
            if kind == "run" { result.runs += 1 }
            guard kind == "data" || kind == "raw", let b = sqlite3_column_blob(stmt, 1) else { continue }
            for row in try PropertyListDecoder().decode([RunJournal.Row].self, from: Data(bytes: b, count: Int(sqlite3_column_bytes(stmt, 1)))) {
                if let p = row.point { result.points.append(p.t) }
                if let m = row.turn { result.turns.append(m.start) }
                if row.packet != nil || row.phone != nil { result.raw += 1 }
            }
        }
        return result
    }

    private func record(_ j: RunJournal, from first: Int, close: Bool) throws {
        try j.begin(epoch: day, phone: false)
        for i in first..<(first + 300) {
            try j.append(.init(side: .left, packet: Data(repeating: UInt8(i % 256), count: 400), arrival: Double(i)))
            if i % 10 == 0 { try j.append(.init(point: point(i))); try j.append(.init(turn: turn(i))) }
        }
        try j.flush(run: finished([turn(first)]), epoch: day, end: close)
    }

    func testDeletesOnlyRawDataOfClosedRecordings() throws {
        let j = try RunJournal(url)
        try record(j, from: 0, close: true)
        try record(j, from: 1000, close: false)
        let before = try content(url), open = try j.recover()
        XCTAssertEqual(before.raw, 600)
        XCTAssertGreaterThan(try j.rawDataSize(), 300 * 400)

        try j.deleteRawData()
        let after = try content(url)
        XCTAssertEqual(after.raw, 300)
        XCTAssertEqual(after.points, before.points)
        XCTAssertEqual(after.turns, before.turns)
        XCTAssertEqual(after.runs, before.runs)
        XCTAssertEqual(try j.recover().map(\.run.turns), open.map(\.run.turns))
        XCTAssertEqual(try j.rawDataSize(), 0)
        // recording goes on, and the rest can go once it is closed
        try j.flush(end: true)
        try j.deleteRawData()
        XCTAssertEqual(try content(url).raw, 0)
        XCTAssertEqual(try content(url).points, before.points)
    }

    func testFileGetsSmaller() throws {
        let j = try RunJournal(url)
        for r in 0..<10 { try record(j, from: r * 1000, close: true) }
        func size() throws -> Int { ["", "-wal"].reduce(0) { $0 + ((try? Data(contentsOf: URL(fileURLWithPath: url.path + $1)))?.count ?? 0) } }
        let before = try size()
        try j.deleteRawData()
        XCTAssertLessThan(try size(), before / 4)
    }

    /// Version 2.9 kept raw rows, points and turns in one record.
    func testDeletesRawDataOfVersion29() throws {
        let package = (0..<3).reduce(URL(fileURLWithPath: #filePath)) { u, _ in u.deletingLastPathComponent() }
        try FileManager.default.copyItem(at: package.appendingPathComponent("Fixtures/journal/piste-2.9.sqlite"), to: url)
        let j = try RunJournal(url)
        let before = try content(url)
        XCTAssertEqual(before.raw, 50)
        try j.deleteRawData()
        XCTAssertEqual(try content(url).raw, 50)        // the last day is not in the database yet
        XCTAssertEqual(try j.recover().count, 2)

        try j.flush(end: true)
        XCTAssertGreaterThan(try j.rawDataSize(), 0)
        try j.deleteRawData()
        let after = try content(url)
        XCTAssertEqual(after.raw, 0)
        XCTAssertEqual(after.points, before.points)
        XCTAssertEqual(after.turns, before.turns)
        XCTAssertEqual(after.runs, before.runs + 1)     // the one that was cut off has a record of its own since the end mark
    }

    /// It may hold a turn, so it stays, and the caller learns about it.
    func testAnUnreadableMixedRecordIsKeptAndReported() throws {
        let j = try RunJournal(url)
        try record(j, from: 0, close: false)
        execute("INSERT INTO log(kind,payload) VALUES('data',CAST('damaged packet' AS BLOB))", on: url)
        try j.flush(end: true)
        XCTAssertEqual(try j.deleteRawData(), 1)
        XCTAssertEqual(try j.deleteRawData(), 1)
        XCTAssertEqual(try j.rawDataSize(), 14, "only this record is left")
    }

    /// The app can be ended at any byte of the deletion.
    func testInterruptedDeletionLosesNoRun() throws {
        let j = try RunJournal(url)
        try record(j, from: 0, close: true)
        try record(j, from: 1000, close: false)
        execute("PRAGMA wal_checkpoint(TRUNCATE)", on: url)
        let before = try content(url), main = try Data(contentsOf: url)
        try j.removeRawRecords(batch: 1)
        let log = try Data(contentsOf: URL(fileURLWithPath: url.path + "-wal"))
        XCTAssertEqual(try Data(contentsOf: url), main)     // so the log holds the whole deletion
        var partly = 0
        for cut in stride(from: 0, through: log.count, by: max(log.count / 40, 1)) {
            let copy = folder.appendingPathComponent("cut-\(cut)")
            try main.write(to: copy)
            try log.prefix(cut).write(to: URL(fileURLWithPath: copy.path + "-wal"))
            let k = try RunJournal(copy)
            let left = try content(copy)
            if left.raw > 300 && left.raw < 600 { partly += 1 }
            XCTAssertEqual(left.points, before.points, "cut at \(cut)")
            XCTAssertEqual(left.turns, before.turns, "cut at \(cut)")
            XCTAssertEqual(left.runs, 2, "cut at \(cut)")
            XCTAssertEqual(try k.recover().count, 1, "cut at \(cut)")
            try k.deleteRawData()
            XCTAssertEqual(try content(copy).raw, 300, "cut at \(cut)")
        }
        XCTAssertGreaterThan(partly, 0)
    }

    func testDeletionOnAFullDiskCanBeRepeated() throws {
        let j = try RunJournal(url)
        try record(j, from: 0, close: true)
        let before = try content(url)
        try withoutSpace { XCTAssertThrowsError(try j.deleteRawData()) }
        XCTAssertEqual(try content(url).points, before.points)
        XCTAssertGreaterThan(try j.rawDataSize(), 0)
        try j.deleteRawData()
        XCTAssertEqual(try j.rawDataSize(), 0)
        XCTAssertEqual(try content(url).turns, before.turns)
        XCTAssertEqual(try content(url).runs, 1)
    }

    /// Records deleted, but the app ended before the file was made smaller.
    func testSpaceLeftOverByAnInterruptionIsStillOffered() throws {
        let j = try RunJournal(url)
        try record(j, from: 0, close: true)
        try j.removeRawRecords()
        XCTAssertGreaterThan(try j.rawDataSize(), 0)
        try j.deleteRawData()
        XCTAssertEqual(try j.rawDataSize(), 0)
    }
}
#endif
