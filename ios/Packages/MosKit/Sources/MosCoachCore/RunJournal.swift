#if canImport(SQLite3)
import Foundation
import MosFusion
import MosMapCore
import SQLite3

/// Single writer on the sensor queue. A commit record and its last samples share a transaction.
public final class RunJournal {
    public struct Row: Codable {
        public var point: TrackPoint?
        public var turn: TurnMetrics?
        public var side: Side?
        public var packet: Data?
        public var phone: [Double]?
        /// When the packet reached the phone, in seconds on the session clock. nil in journals written before it was recorded.
        public var arrival: Double?
        /// Many raw rows in one. nil in journals up to 0aa8d76, which have only single rows.
        public var pack: RawPack?
        public init(point: TrackPoint? = nil, turn: TurnMetrics? = nil, side: Side? = nil, packet: Data? = nil, phone: [Double]? = nil,
                    arrival: Double? = nil, pack: RawPack? = nil) {
            self.point = point; self.turn = turn; self.side = side; self.packet = packet; self.phone = phone
            self.arrival = arrival; self.pack = pack
        }
    }
    public struct Entry: Codable {
        public let epoch: Date
        public let run: FinishedRun
        /// nil in journals written before runs had one, and for runs rebuilt from single rows.
        public var id: UUID?
        public init(epoch: Date, run: FinishedRun, id: UUID? = nil) { self.epoch = epoch; self.run = run; self.id = id }
        public var mark: RunMark {
            RunMark(id: id, start: epoch.addingTimeInterval(run.summary.start), end: epoch.addingTimeInterval(run.summary.end))
        }
        public var cutOff: Bool { run.summary.interrupted == true }
    }
    /// Raw data waiting for free space, about an hour of phone motion.
    private static let rawLimit = 16 << 20
    private static let retrySeconds = 5.0
    /// Seconds of an open descent that a sudden loss of power may cost. Everything that was written outlives the end of the app at any
    /// moment, because the system has it. Handing it on to the flash each time was the largest part of the work, several thousand times
    /// an hour. Finished runs, starts, pauses and deletions always go to the flash at once.
    static let syncSeconds = 5.0

    private let file: URL
    private var db: OpaquePointer?
    private var runRows = [Row](), rawRows = [Row]()
    /// Records in the order they happened. They stay here until the disk has taken them.
    private var waiting = [(kind: String, payload: Data)]()
    /// Seconds. Another one only in tests.
    var clock: () -> Double = { ProcessInfo.processInfo.systemUptime }
    /// Told after each commit and checkpoint whether everything is on the flash now. Only for tests.
    var wrote: ((Bool) -> Void)?
    private lazy var last = clock()
    private var failedAt: Double?
    /// When everything was on the flash the last time, and whether something was written since.
    private lazy var synced = clock()
    private var unsynced = false
    /// The setting of the connection, `PRAGMA synchronous`.
    private var syncs = true
    /// Runs that the last `recover()` has put together from single rows.
    private var rebuilt = [Entry]()
    private let encoder = PropertyListEncoder()

    /// Raw records given up because the disk stayed full. Turns, points and runs are never given up.
    public private(set) var droppedRaw = 0
    /// Records the last `recover()` could not read. They stay in the file.
    public private(set) var unreadable = 0

    public static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Piste-v1.sqlite")
    }

    public init(_ url: URL = RunJournal.url) throws {
        file = url
        encoder.outputFormat = .binary
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try open() } catch let e as SQLError where e.isDamage {
            try setAside()
            try open()
        }
    }

    deinit { sqlite3_close(db) }

    // MARK: SQLite

    private struct SQLError: LocalizedError {
        let code: Int32, text: String
        var isDamage: Bool { code & 0xFF == SQLITE_CORRUPT || code & 0xFF == SQLITE_NOTADB }
        var errorDescription: String? { "Journal: \(text) (\(code))" }
    }

    private func check(_ code: Int32, _ expected: Int32 = SQLITE_OK) throws {
        guard code != expected else { return }
        throw SQLError(code: code, text: db.map { String(cString: sqlite3_errmsg($0)) } ?? "SQLite")
    }

    private func open() throws {
        try check(sqlite3_open(file.path, &db))
        sqlite3_busy_timeout(db, 500)
        try sql("PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; CREATE TABLE IF NOT EXISTS log(id INTEGER PRIMARY KEY, kind TEXT, payload BLOB);")
        syncs = true
        // the start of the app asks for them, and without this it would go through all records of the season. Only a help: if it cannot
        // be made, for example on a full disk, the question takes longer
        try? sql("CREATE INDEX IF NOT EXISTS gone ON log(id) WHERE kind='gone';")
    }

    /// Renames a file that SQLite cannot use, together with its log. Nothing is deleted.
    private func setAside() throws {
        sqlite3_close(db)
        db = nil
        let stamp = "\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8))"
        let target = file.deletingPathExtension().path + ".damaged-\(stamp).sqlite"
        for part in ["", "-wal", "-shm"] where FileManager.default.fileExists(atPath: file.path + part) {
            try FileManager.default.moveItem(atPath: file.path + part, toPath: target + part)
        }
    }

    private func sql(_ s: String) throws { try check(sqlite3_exec(db, s, nil, nil, nil)) }

    private func query(_ text: String, id: Int64? = nil, _ row: (OpaquePointer) throws -> Void) throws {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        try check(sqlite3_prepare_v2(db, text, -1, &stmt, nil))
        if let id { try check(sqlite3_bind_int64(stmt, 1, id)) }
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { return }
            try check(code, SQLITE_ROW)
            if let stmt { try row(stmt) }
        }
    }

    private func insert(_ kind: String, _ data: Data) throws {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        try check(sqlite3_prepare_v2(db, "INSERT INTO log(kind,payload) VALUES('\(kind)',?)", -1, &stmt, nil))
        try data.withUnsafeBytes { b in
            try check(sqlite3_bind_blob(stmt, 1, b.baseAddress, Int32(b.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)))
            try check(sqlite3_step(stmt), SQLITE_DONE)
        }
    }

    private func payload(_ id: Int64) throws -> Data {
        var data = Data()
        try query("SELECT payload FROM log WHERE id=?", id: id) { s in
            if let b = sqlite3_column_blob(s, 0) { data = Data(bytes: b, count: Int(sqlite3_column_bytes(s, 0))) }
        }
        return data
    }

    // MARK: writing

    /// Snapshots and deleting raw data never run at the same time: a copy either holds no deleted data or goes with it.
    private static let copies = NSLock()

    /// Consistent snapshot, including WAL pages. Never copy a live SQLite main file by itself.
    /// The earlier copy goes only when the new one is complete: it is as large as the journal and contains the location.
    public func snapshot(into files: ExportFiles = .shared) throws -> URL {
        Self.copies.lock()
        defer { Self.copies.unlock() }
        let target = try files.reserve("alto-journal", extension: "sqlite", kind: .journal)
        do { try sql("VACUUM INTO '\(target.path.replacingOccurrences(of: "'", with: "''"))'") } catch {
            try? files.remove(target)
            throw error
        }
        try files.removeAll([.journal], keeping: target)
        return target
    }

    /// If this throws, the start is kept and written together with the first rows.
    public func begin(epoch: Date, phone: Bool) throws {
        try seal()
        waiting.append((phone ? "phone" : "boots", try encoder.encode([epoch])))
        try write()
    }

    public func append(_ row: Row) throws {
        if row.point != nil || row.turn != nil { runRows.append(row) } else { rawRows.append(row) }
        let now = clock()
        // only if nobody calls `keepUp`, or if it comes late
        guard now - last >= 1.5 || runRows.count + rawRows.count >= 256 else { return }
        try seal()
        if let failedAt, now - failedAt < Self.retrySeconds { return }     // reported by the call that failed
        try write(durable: now - synced >= Self.syncSeconds)
    }

    /// Once a second while recording: what has come in is written, and at least every `syncSeconds` it is on the flash.
    /// If this throws, everything is kept and written by a later call.
    public func keepUp() throws {
        try seal()
        try write(durable: clock() - synced >= Self.syncSeconds)
    }

    /// Afterwards everything is on the flash. If this throws, everything except the end mark is kept and written by a later call.
    public func flush(run: FinishedRun? = nil, epoch: Date = Date(), id: UUID? = nil, end: Bool = false) throws {
        try seal()
        if end {
            // The database has them now. After the end mark their single rows are not read again, so `finishedRuns` needs them as a whole.
            for e in rebuilt { waiting.append(("run", try encoder.encode(e))) }
            rebuilt = []
        }
        if let run { waiting.append(("run", try encoder.encode(Entry(epoch: epoch, run: run, id: id)))) }
        try write(end: end)
    }

    /// The rider has paused by hand. Points and turns since the last finished run were too few for a run and do not belong to the
    /// next one. They stay in the file, but `recover()` passes over them. Written by the next `flush`.
    public func cut() throws {
        try seal()
        waiting.append(("cut", Data([1])))
    }

    /// Raw data is a record of its own, so that recovery can pass over it.
    private func seal() throws {
        last = clock()
        if !rawRows.isEmpty { waiting.append(("raw", try encoder.encode(RawPack.make(rawRows)))); rawRows.removeAll(keepingCapacity: true) }
        if !runRows.isEmpty { waiting.append(("data", try encoder.encode(runRows))); runRows.removeAll(keepingCapacity: true) }
        guard failedAt != nil else { return }
        var size = waiting.reduce(0) { $0 + ($1.kind == "raw" ? $1.payload.count : 0) }
        while size > Self.rawLimit, let i = waiting.firstIndex(where: { $0.kind == "raw" }) {
            size -= waiting.remove(at: i).payload.count
            droppedRaw += 1
        }
    }

    /// `durable`: afterwards everything is on the flash, also what earlier calls have written.
    private func write(end: Bool = false, durable: Bool = true) throws {
        let now = clock()
        guard !waiting.isEmpty || end else {
            // the sensors have become silent
            if durable, unsynced { try sql("PRAGMA wal_checkpoint(PASSIVE)"); synced = now; unsynced = false; wrote?(true) }
            return
        }
        let durable = durable || end || waiting.contains { $0.kind != "raw" && $0.kind != "data" }
        do {
            // with the write-ahead log, NORMAL leaves a commit to the system, and the next FULL one takes all before it along
            if durable != syncs { try sql("PRAGMA synchronous=\(durable ? "FULL" : "NORMAL")"); syncs = durable }
            try sql("BEGIN IMMEDIATE")
            do {
                for r in waiting { try insert(r.kind, r.payload) }
                if end { try insert("end", Data([1])) }
                try sql("COMMIT")
            } catch { try? sql("ROLLBACK"); throw error }
        } catch {
            failedAt = now
            throw error
        }
        waiting.removeAll(keepingCapacity: true)
        failedAt = nil
        unsynced = !durable
        if durable { synced = now }
        wrote?(durable)
    }

    // MARK: deleted runs

    /// Notes that the rider has deleted a run, so that `recover()` never brings it back. Call it before the run leaves the database.
    /// The recorded data stays. If this throws, nothing was noted and the run must not be deleted.
    @discardableResult public func forget(_ run: RunMark) throws -> Int64 {
        if !syncs { try sql("PRAGMA synchronous=FULL"); syncs = true }
        try insert("gone", encoder.encode(run))
        return sqlite3_last_insert_rowid(db)
    }

    /// Takes a note of `forget` back, for a deletion that did not happen.
    public func withdraw(_ note: Int64) throws { try sql("DELETE FROM log WHERE id=\(note) AND kind='gone'") }

    // MARK: deleting raw data

    /// Raw data up to the last end mark, which is written only after every run before it is in the database.
    /// Up to version 2.9 raw rows shared a record with points and turns; only those records contain the two names.
    private static let closedRaw = """
        id<=(SELECT COALESCE(max(id),0) FROM log WHERE kind='end') AND (kind='raw' OR (kind='data' AND
        (instr(payload,CAST('packet' AS BLOB))>0 OR instr(payload,CAST('phone' AS BLOB))>0)))
        """

    /// About how many bytes `deleteRawData()` can free: raw data of closed recordings and space left over by an interrupted deletion.
    /// Reads the file, so do not call it on the main thread.
    public func rawDataSize() throws -> Int {
        var size: Int64 = 0
        try query("SELECT COALESCE(sum(length(payload)),0) FROM log WHERE \(Self.closedRaw)") { size += sqlite3_column_int64($0, 0) }
        var free: Int64 = 0, page: Int64 = 0
        try query("PRAGMA freelist_count") { free = sqlite3_column_int64($0, 0) }
        try query("PRAGMA page_size") { page = sqlite3_column_int64($0, 0) }
        return Int(size + free * page)
    }

    /// Deletes the raw data of closed recordings for good. Runs, turns, points and everything after the last end mark stay.
    /// It can be interrupted at any time and called again. Only for a tap of the user, not during a recording and not on the main thread.
    /// If this throws, nothing but raw data is gone, and `rawDataSize()` tells what is left. A copy that could not be deleted
    /// is reported after the raw data itself is gone.
    public func deleteRawData(copies files: ExportFiles = .shared) throws {
        Self.copies.lock()
        defer { Self.copies.unlock() }
        try removeRawRecords()
        // hands the space back to the system
        try sql("VACUUM; PRAGMA wal_checkpoint(TRUNCATE);")
        try files.removeAll([.journal])
    }

    /// Small transactions: each one is either complete or did not happen.
    func removeRawRecords(batch: Int = 200) throws {
        var ids = [Int64]()
        try query("SELECT id FROM log WHERE \(Self.closedRaw) ORDER BY id") { ids.append(sqlite3_column_int64($0, 0)) }
        let decoder = PropertyListDecoder()
        for start in stride(from: 0, to: ids.count, by: batch) {
            try sql("BEGIN IMMEDIATE")
            do {
                for id in ids[start..<min(start + batch, ids.count)] {
                    var kind = ""
                    try query("SELECT kind FROM log WHERE id=?", id: id) { kind = sqlite3_column_text($0, 0).map { String(cString: $0) } ?? "" }
                    var kept = [Row]()
                    if kind == "data" {
                        // what cannot be read may hold a turn, so it stays
                        guard let rows = try? decoder.decode([Row].self, from: payload(id)) else { continue }
                        kept = rows.filter { $0.point != nil || $0.turn != nil }.map { Row(point: $0.point, turn: $0.turn) }
                    }
                    if kept.isEmpty { try sql("DELETE FROM log WHERE id=\(id)") } else { try replace(id, encoder.encode(kept)) }
                }
                try sql("COMMIT")
            } catch { try? sql("ROLLBACK"); throw error }
        }
    }

    private func replace(_ id: Int64, _ data: Data) throws {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        try check(sqlite3_prepare_v2(db, "UPDATE log SET payload=? WHERE id=\(id)", -1, &stmt, nil))
        try data.withUnsafeBytes { b in
            try check(sqlite3_bind_blob(stmt, 1, b.baseAddress, Int32(b.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)))
            try check(sqlite3_step(stmt), SQLITE_DONE)
        }
    }

    // MARK: reading

    /// Return the unindexed tail. An interrupted recording never receives a technique score.
    /// Damaged records are passed over and counted in `unreadable`.
    public func recover() throws -> [Entry] {
        unreadable = 0
        var records = [(id: Int64, kind: String)](), damaged = false
        /// nil if the pages of the file are damaged; any other error, for example a locked file, is passed on.
        func reading<T>(_ f: () throws -> T) throws -> T? {
            do { return try f() } catch let e as SQLError where e.isDamage { damaged = true; return nil }
        }
        var after: Int64 = 0
        try reading { try query("SELECT COALESCE(max(id),0) FROM log WHERE kind='end'") { after = sqlite3_column_int64($0, 0) } }
        try reading {
            try query("SELECT id,kind FROM log WHERE id>? ORDER BY id", id: after) { s in
                records.append((sqlite3_column_int64(s, 0), sqlite3_column_text(s, 1).map { String(cString: $0) } ?? ""))
            }
        }

        let decoder = PropertyListDecoder()
        func read<T: Decodable>(_ type: T.Type, _ id: Int64) throws -> T? {
            if let data = try reading({ try payload(id) }), let value = try? decoder.decode(type, from: data) { return value }
            unreadable += 1
            return nil
        }
        var entries = [Entry](), tail = [Int64](), phone = false
        /// Runs that have no record of their own yet.
        var loose = [Entry]()
        // only used if the record of the start is damaged
        var epoch = (try? FileManager.default.attributesOfItem(atPath: file.path)[.creationDate] as? Date) ?? Date(timeIntervalSince1970: 0)
        func partial() throws {
            var points = [TrackPoint](), turns = [TurnMetrics](), latest: Double?
            for id in tail {
                for row in try read([Row].self, id) ?? [] {
                    guard let t = row.point?.t ?? row.turn?.start else { continue }
                    // a descent without turns was dropped by the engine, its points do not belong to the next one
                    if let latest, t - latest > 300, turns.isEmpty { points = [] }
                    latest = max(latest ?? t, t)
                    if let p = row.point { points.append(p) }
                    if let m = row.turn { turns.append(m) }
                }
            }
            tail = []
            // a single point has no duration and is no run
            guard points.contains(where: { $0.t > points[0].t }) || !turns.isEmpty else { return }
            loose.append(Entry(epoch: epoch, run: FinishedRun(interrupted: turns, track: points, phone: phone)))
            entries.append(loose[loose.count - 1])
        }
        for r in records {
            switch r.kind {
            case "raw", "gone": break
            case "data": tail.append(r.id)
            case "cut": tail = []
            case "run":
                // its turns were also written one by one, they are only needed if this record is damaged
                if let e = try read(Entry.self, r.id) { entries.append(e); tail = [] } else { try partial() }
            case "phone", "boots":
                try partial()
                phone = r.kind == "phone"
                if let e = try read([Date].self, r.id)?.first { epoch = e }
            default: unreadable += 1
            }
        }
        try partial()

        var gone = [Int64]()
        try reading { try query("SELECT id FROM log WHERE kind='gone'") { gone.append(sqlite3_column_int64($0, 0)) } }
        let deleted = try gone.compactMap { try read(RunMark.self, $0) }
        func isDeleted(_ e: Entry) -> Bool { deleted.contains { $0.covers(e.mark, cutOff: e.cutOff) } }
        entries.removeAll(where: isDeleted)
        rebuilt = damaged ? [] : loose.filter { !isDeleted($0) }

        if damaged {
            // the file cannot be continued: start a new one with what was readable
            try setAside()
            try open()
            for d in deleted { waiting.append(("gone", try encoder.encode(d))) }
            for e in entries {
                waiting.append(("boots", try encoder.encode([e.epoch])))
                waiting.append(("run", try encoder.encode(e)))
            }
            try write()
        }
        return entries
    }

    /// The records of all finished runs of all days, the oldest first, for a database that has to be made again. Read them one after
    /// the other with `finishedRun`: a season does not fit into memory. `recording` is the same for the runs between START and STOP.
    public func finishedRuns() throws -> [(recording: Int64, record: Int64)] {
        var found = [(recording: Int64, record: Int64)](), recording: Int64 = 0
        do {
            try query("SELECT id,kind FROM log WHERE kind IN ('run','boots','phone') ORDER BY id") { s in
                let id = sqlite3_column_int64(s, 0)
                if sqlite3_column_text(s, 1).map({ String(cString: $0) }) == "run" { found.append((recording, id)) } else { recording = id }
            }
        } catch let e as SQLError where e.isDamage {}
        return found
    }

    /// nil if the record is damaged or the rider has deleted the run.
    public func finishedRun(_ record: Int64) throws -> Entry? {
        let decoder = PropertyListDecoder()
        func read<T: Decodable>(_ type: T.Type, _ id: Int64) throws -> T? {
            do {
                let data = try payload(id)
                return try? decoder.decode(type, from: data)
            } catch let e as SQLError where e.isDamage { return nil }
        }
        guard let e = try read(Entry.self, record) else { return nil }
        var gone = [Int64]()
        do { try query("SELECT id FROM log WHERE kind='gone'") { gone.append(sqlite3_column_int64($0, 0)) } } catch let e as SQLError where e.isDamage {}
        return try gone.contains { try read(RunMark.self, $0)?.covers(e.mark, cutOff: e.cutOff) == true } ? nil : e
    }
}

extension FinishedRun {
    /// What can be said about a recording that was cut off: measured totals, no score.
    init(interrupted turns: [TurnMetrics], track: [TrackPoint], phone: Bool) {
        var s: RunSummary
        if phone {
            s = RunSummary()
            s.turnCount = turns.count
            var p = PhoneSummary()
            let lean = turns.compactMap(\.inclination)
            p.inclination = median(lean)
            p.maxInclination = lean.max() ?? 0
            let l = turns.filter { !$0.isRight }.map(\.duration), r = turns.filter(\.isRight).map(\.duration)
            if !l.isEmpty { p.leftSeconds = median(l) }
            if !r.isEmpty { p.rightSeconds = median(r) }
            if !turns.isEmpty { s.gPeak = median(turns.map(\.gPeak)) }
            s.phone = p
        } else {
            s = RunSummary(turns: turns)
            s.quality = nil
            s.msi = nil
        }
        s.hasGap = true
        s.interrupted = true
        s.start = min(track.first?.t ?? .infinity, turns.first?.start ?? .infinity)
        s.end = max(track.last?.t ?? s.start, turns.last?.end ?? s.start)

        // The same rules as for the replay of a stored run: unknown positions, gaps and GPS jumps add nothing.
        let replay = TrackReplay(track)
        if let range = replay.range { s.distance = TrackSection(replay, range).distance ?? 0 }
        var speeds = [Double](), last: Double?
        for fix in replay.fixes {
            if let last, fix.t - last > TrackReplay.maxGap { speeds = [] }
            last = fix.t
            guard let v = fix.knownSpeed, v <= FusionConfig().maxPlausibleSpeed else { speeds = []; continue }
            speeds = speeds.suffix(2) + [v]
            s.topSpeed = max(s.topSpeed, median(speeds))
        }
        var lowest: Double?
        last = nil
        for p in replay.points {
            guard let height = p.height else { continue }
            if let last, p.t - last > TrackReplay.maxGap { lowest = nil }
            last = p.t
            if let lowest, height < lowest { s.descent += lowest - height }
            lowest = min(lowest ?? height, height)
        }
        self.init(summary: s, turns: turns, jumps: [], track: track)
    }
}
#endif
