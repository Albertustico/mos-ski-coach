#if canImport(SQLite3)
import Foundation
import MosFusion
import SQLite3
import XCTest
@testable import MosCoachCore

/// How often and how much the journal writes, and what is left after a crash, a loss of power and a damaged database. All data is made up.
final class JournalLoadTests: XCTestCase {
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

    private func point(_ s: Int) -> TrackPoint {
        TrackPoint(t: Double(s), lat: 47.4 - Double(s) * 1e-4, lon: 12.2, speed: 11, alt: 1500 - 3 * Double(s), edgeLeft: 30, edgeRight: 32, g: 1.2)
    }

    private func finished(_ turns: [TurnMetrics]) -> FinishedRun {
        var s = RunSummary(turns: turns)
        s.start = turns.first?.start ?? 0; s.end = turns.last?.end ?? 0
        return FinishedRun(summary: s, turns: turns, jumps: [], track: (0..<20).map { point(Int(s.start) + $0) })
    }

    private func packet(_ g: inout SplitMix) -> Data { Data((0..<88).map { _ in UInt8.random(in: 0...255, using: &g) }) }

    /// All records with their kind.
    private func records(_ url: URL) throws -> [(kind: String, payload: Data)] {
        var db: OpaquePointer?, stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_finalize(stmt); sqlite3_close(db) }
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT kind,payload FROM log ORDER BY id", -1, &stmt, nil), SQLITE_OK)
        var out = [(kind: String, payload: Data)]()
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append((String(cString: sqlite3_column_text(stmt, 0)),
                        sqlite3_column_blob(stmt, 1).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(stmt, 1))) } ?? Data()))
        }
        return out
    }

    // MARK: raw data

    func testPackedRawDataIsComplete() throws {
        var g = SplitMix(77), packets = [Side: [(Data, Double?)]](), motion = [[Double]](), odd = 0
        var now = 0.0
        do {
            let j = try RunJournal(url)
            j.clock = { now }
            try j.begin(epoch: day, phone: false)
            for i in 0..<4_000 {
                now += 0.01
                switch Int.random(in: 0..<40, using: &g) {
                case 0:
                    // not the usual form: kept as it came
                    try j.append(.init(side: .left, packet: Data([1, 2, 3]), arrival: now)); odd += 1
                case 1..<20:
                    let side = Bool.random(using: &g) ? Side.left : .right, p = packet(&g), at = i % 50 == 0 ? nil : now
                    try j.append(.init(side: side, packet: p, arrival: at))
                    packets[side, default: []].append((p, at))
                default:
                    let v = [now] + (0..<9).map { _ in Double.random(in: -20...20, using: &g) }
                    try j.append(.init(phone: v))
                    motion.append(v)
                }
                if i % 100 == 99 { try j.flush() }
            }
            try j.flush()
        }
        var read = [Side: [(Data, Double?)]](), samples = [[Double]](), rest = 0
        for r in try records(url) where r.kind == "raw" {
            for row in try PropertyListDecoder().decode([RunJournal.Row].self, from: r.payload).flatMap({ $0.pack?.unpacked ?? [$0] }) {
                if let v = row.phone { samples.append(v) } else if let p = row.packet, p.count == 88 { read[try XCTUnwrap(row.side), default: []].append((p, row.arrival)) } else { rest += 1 }
            }
        }
        XCTAssertEqual(rest, odd)
        for side in Side.allCases {
            XCTAssertEqual(read[side]?.map(\.0), packets[side]?.map(\.0))
            XCTAssertEqual(read[side]?.map(\.1), packets[side]?.map(\.1), "arrival times to the last bit")
        }
        XCTAssertEqual(samples.map { $0[0] }, motion.map { $0[0] })
        XCTAssertEqual(samples.map { $0.dropFirst().map { Float($0) } }, motion.map { $0.dropFirst().map { Float($0) } })
    }

    // MARK: how much is written

    /// Ten minutes with both sensors the way the app records them. Before, the timer and the rows both wrote, about 1200 commits.
    func testRecordingIsWrittenOncePerInterval() throws {
        var now = 0.0, g = SplitMix(1), commits = 0, size = 0, next = RunJournal.flushSeconds, longest = 0.0, last = 0.0
        let j = try RunJournal(url)
        j.clock = { now }
        try j.begin(epoch: day, phone: false)
        j.wrote = { commits += 1; longest = max(longest, now - last); last = now }
        for i in 0..<600 * 52 {
            now = Double(i) / 52
            if now >= next { try j.flush(); next += RunJournal.flushSeconds }
            try j.append(.init(side: i % 2 == 0 ? .left : .right, packet: packet(&g), arrival: now))
            size += 88
            if i % 52 == 0 { try j.append(.init(point: point(i / 52))) }
        }
        XCTAssertLessThanOrEqual(commits, 800)
        XCTAssertLessThanOrEqual(longest, RunJournal.flushSeconds + 0.02, "no more is lost than before")
        try j.flush()
        let stored = try records(url).reduce(0) { $0 + $1.payload.count }
        XCTAssertLessThan(Double(stored), Double(size) * 1.35, "arrival times, points and the format need less than a third on top")
        XCTAssertEqual(try RunJournal(url).recover().first?.run.track.count, 600)
    }

    /// Nobody calls `flush`, for example because the timer is late.
    func testRowsAreWrittenWithoutTheTimer() throws {
        var now = 0.0, commits = 0
        let j = try RunJournal(url)
        j.clock = { now }
        try j.begin(epoch: day, phone: false)
        j.wrote = { commits += 1 }
        for i in 0...300 { now = Double(i) / 100; try j.append(.init(turn: turn(i))) }
        XCTAssertEqual(commits, 2)
    }

    // MARK: crash and loss of power

    /// The app can be ended at any moment. Everything that was written is there.
    func testCrashAtAnyMomentKeepsWhatWasWritten() throws {
        var now = 0.0, g = SplitMix(4)
        let j = try RunJournal(url)
        j.clock = { now }
        try j.begin(epoch: day, phone: false)
        let wal = URL(fileURLWithPath: url.path + "-wal")
        var runs = 0
        for s in 0..<240 {
            now = Double(s)
            for _ in 0..<20 { try j.append(.init(side: .left, packet: packet(&g), arrival: now)) }
            if s % 40 < 30 { try j.append(.init(point: point(s))); if s % 2 == 0 { try j.append(.init(turn: turn(s / 2))) } }
            try j.flush()
            if s % 40 == 32 { try j.flush(run: finished((0..<8).map { turn(s / 2 - 16 + $0) }), epoch: day, id: UUID()); runs += 1 }
            guard s % 7 == 0 else { continue }
            // the files as the next start finds them
            let copy = folder.appendingPathComponent("crash-\(s)")
            try FileManager.default.copyItem(at: url, to: copy)
            try FileManager.default.copyItem(at: wal, to: URL(fileURLWithPath: copy.path + "-wal"))
            let entries = try RunJournal(copy).recover()
            XCTAssertEqual(entries.filter { !$0.cutOff }.count, runs, "second \(s)")
            let open = s % 40 >= 32 ? 0 : min(s % 40, 29) + 1
            XCTAssertEqual(entries.last { $0.cutOff }?.run.track.count ?? 0, open, "second \(s)")
        }
        XCTAssertGreaterThan(runs, 4)
    }

    /// The phone can switch off in the cold. What was committed is on the flash, the commit after it may be there in part or be anything.
    func testLossOfPowerCostsNothingThatWasWritten() throws {
        var now = 0.0, g = SplitMix(8)
        let j = try RunJournal(url)
        j.clock = { now }
        try j.begin(epoch: day, phone: false)
        let wal = URL(fileURLWithPath: url.path + "-wal")
        var safePoints = 0, points = 0, runs = 0
        j.wrote = { safePoints = points }
        for s in 0..<150 {
            now = Double(s)
            points += 1
            try j.append(.init(point: point(s)))
            try j.flush()
            if s % 60 == 59 { points = 0; try j.flush(run: finished((0..<8).map { turn(s / 2 - 16 + $0) }), epoch: day, id: UUID()); runs += 1 }
            XCTAssertEqual(points, safePoints)
            for cut in 0..<3 {
                let main = try Data(contentsOf: url), log = try Data(contentsOf: wal)
                let copy = folder.appendingPathComponent("power-\(s)-\(cut)"), torn = Int.random(in: 0...9000, using: &g)
                try main.write(to: copy)
                try (log + Data((0..<torn).map { _ in UInt8.random(in: 0...255, using: &g) })).write(to: URL(fileURLWithPath: copy.path + "-wal"))
                let entries = try RunJournal(copy).recover()
                XCTAssertEqual(entries.filter { !$0.cutOff }.count, runs, "second \(s)")
                XCTAssertGreaterThanOrEqual(entries.last { $0.cutOff }?.run.track.count ?? 0, safePoints > 1 ? safePoints : 0, "second \(s)")
            }
        }
        XCTAssertEqual(runs, 2)
    }

    // MARK: a database that is damaged

    func testRebuildWillNotCreateOrReplaceHistory() throws {
        XCTAssertThrowsError(try RunJournal(url, rebuilding: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let broken = Data([1, 2, 3])
        try broken.write(to: url)
        XCTAssertThrowsError(try RunJournal(url, rebuilding: true))
        XCTAssertEqual(try Data(contentsOf: url), broken)
    }

    func testEveryRunOfTheSeasonIsStillInTheJournal() throws {
        let ids = (0..<30).map { _ in UUID() }
        do {
            for d in 0..<6 {
                let j = try RunJournal(url)
                try j.begin(epoch: day.addingTimeInterval(Double(d) * 86_400), phone: false)
                for r in 0..<5 {
                    for i in 0..<8 { try j.append(.init(turn: turn(r * 20 + i))) }
                    try j.flush(run: finished((0..<8).map { turn(r * 20 + $0) }), epoch: day.addingTimeInterval(Double(d) * 86_400), id: ids[d * 5 + r])
                }
                try j.flush(end: true)
            }
            // cut off, found at the next start, stored, and only then closed
            let j = try RunJournal(url)
            try j.begin(epoch: day.addingTimeInterval(6 * 86_400), phone: false)
            for i in 0..<10 { try j.append(.init(point: point(i))); try j.append(.init(turn: turn(i))) }
            try j.flush()
        }
        let next = try RunJournal(url), found = try next.recover()
        XCTAssertEqual(found.count, 1)
        try next.flush(end: true)
        XCTAssertTrue(try RunJournal(url).recover().isEmpty)
        // the rider has deleted two of them, one with its ID and the one that was cut off with the ID it got in the database
        try next.forget(RunMark(id: ids[7], start: day, end: day))
        let j = try RunJournal(url)
        let records = try j.finishedRuns()
        XCTAssertEqual(Dictionary(grouping: records, by: \.recording).values.map(\.count).sorted(), [1, 5, 5, 5, 5, 5, 5], "runs of one recording belong together")
        let all = try records.compactMap { try j.finishedRun($0.record) }
        XCTAssertEqual(all.compactMap(\.id), ids.filter { $0 != ids[7] })
        XCTAssertEqual(all.map(\.mark.start), all.map(\.mark.start).sorted())
        XCTAssertEqual(all.last?.cutOff, true)
        XCTAssertEqual(all.last?.run.turns.count, 10)
        XCTAssertEqual(all.last?.mark.start, found[0].mark.start)
        try next.forget(RunMark(id: UUID(), start: found[0].mark.start, end: found[0].mark.end))
        XCTAssertEqual(try j.finishedRuns().compactMap { try j.finishedRun($0.record) }.count, 29)
        let history = try RunJournal(reading: url)
        let deleted = try history.deletedRuns()
        let strict = try history.finishedRuns(strict: true)
        XCTAssertEqual(try strict.compactMap { try history.rebuilding($0.record, excluding: deleted) }.count, 29)
        XCTAssertThrowsError(try history.rebuilding(-1, excluding: deleted))
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "UPDATE log SET payload=x'01' WHERE kind='gone'", nil, nil, nil), SQLITE_OK)
        XCTAssertThrowsError(try history.deletedRuns())
        XCTAssertThrowsError(try RunJournal.historyForRebuild(url))
        XCTAssertThrowsError(try RunJournal(url, rebuilding: true))
        XCTAssertThrowsError(try j.recover(strict: true))
    }

    /// Found again before the end mark was written: no second record of the same run.
    func testCutOffRunIsWrittenOnce() throws {
        do {
            let j = try RunJournal(url)
            try j.begin(epoch: day, phone: false)
            for i in 0..<10 { try j.append(.init(point: point(i))); try j.append(.init(turn: turn(i))) }
            try j.flush()
        }
        XCTAssertEqual(try RunJournal(url).recover().count, 1)
        let j = try RunJournal(url)
        XCTAssertEqual(try j.recover().count, 1)
        XCTAssertEqual(try j.recover().count, 1)
        try j.flush(end: true)
        try j.flush(end: true)
        XCTAssertEqual(try j.finishedRuns().count, 1)
    }

    func testOnlyRealDamageCountsAsDamage() throws {
        let file = folder.appendingPathComponent("default.store")
        XCTAssertFalse(StoreFile.isDamaged(file), "no file")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "PRAGMA journal_mode=WAL; CREATE TABLE ZRUN(id INTEGER PRIMARY KEY, a BLOB); CREATE INDEX i ON ZRUN(a);", nil, nil, nil), SQLITE_OK)
        for _ in 0..<200 { XCTAssertEqual(sqlite3_exec(db, "INSERT INTO ZRUN(a) VALUES(randomblob(500));", nil, nil, nil), SQLITE_OK) }
        XCTAssertFalse(StoreFile.isDamaged(file), "open in the app")
        XCTAssertEqual(sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        XCTAssertFalse(StoreFile.isDamaged(file), "being written")
        sqlite3_exec(db, "COMMIT; PRAGMA wal_checkpoint(TRUNCATE);", nil, nil, nil)
        sqlite3_close(db)
        XCTAssertFalse(StoreFile.isDamaged(file))
        let good = try Data(contentsOf: file)
        // pages in the middle, the beginning, and a file that is none
        for bad in [good.prefix(20_480) + Data(repeating: 0xFF, count: 8192) + good.dropFirst(28_672), Data(repeating: 0x5A, count: 9000), good.prefix(good.count / 2)] {
            try Data(bad).write(to: file)
            XCTAssertTrue(StoreFile.isDamaged(file))
        }
        // iOS does not give the file out before the first unlock
        if geteuid() != 0 {
            try good.write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
            XCTAssertFalse(StoreFile.isDamaged(file))
        }
    }

    func testDamagedDatabaseIsKeptWithAllItsParts() throws {
        let file = folder.appendingPathComponent("default.store"), support = folder.appendingPathComponent(".default_SUPPORT/_EXTERNAL_DATA")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try Data("track".utf8).write(to: support.appendingPathComponent("A"))
        for part in ["", "-wal", "-shm"] { try Data(("x" + part).utf8).write(to: URL(fileURLWithPath: file.path + part)) }
        try Data("other".utf8).write(to: folder.appendingPathComponent("SkiDays.json"))
        let target = try StoreFile.setAside(file)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(names.filter { $0.hasPrefix("default.store") || $0 == ".default_SUPPORT" }, [])
        XCTAssertEqual(try Data(contentsOf: target), Data("x".utf8))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: target.path + "-wal")), Data("x-wal".utf8))
        let kept = try XCTUnwrap(names.first { $0.hasSuffix("_SUPPORT") })
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(kept + "/_EXTERNAL_DATA/A")), Data("track".utf8))
        XCTAssertTrue(names.contains("SkiDays.json"))
        XCTAssertNoThrow(try StoreFile.setAside(file), "nothing left to move")
    }
}
#endif
