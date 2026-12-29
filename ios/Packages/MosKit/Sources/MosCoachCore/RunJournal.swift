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
        /// Turns written before with `end >= withdrawn` were none, see `SessionEngine.Event.withdrawn`. Earlier versions pass over it.
        public var withdrawn: Double?
        /// The boot sensors of the run so far, all of them each time. nil in earlier journals, and earlier versions pass over it.
        public var sensors: [SensorUsed]?
        /// nil in earlier journals, and earlier versions pass over it.
        public var note: JournalNote?
        public init(point: TrackPoint? = nil, turn: TurnMetrics? = nil, side: Side? = nil, packet: Data? = nil, phone: [Double]? = nil,
                    arrival: Double? = nil, pack: RawPack? = nil, withdrawn: Double? = nil, sensors: [SensorUsed]? = nil,
                    note: JournalNote? = nil) {
            self.point = point; self.turn = turn; self.side = side; self.packet = packet; self.phone = phone
            self.arrival = arrival; self.pack = pack; self.withdrawn = withdrawn; self.sensors = sensors
            self.note = note
        }
        /// Stays when raw data is given up or deleted.
        var isKept: Bool { point != nil || turn != nil || withdrawn != nil || sensors != nil || note != nil }
    }
    public struct Entry: Codable {
        public let epoch: Date
        public let run: FinishedRun
        /// nil in journals written before runs had one, and for runs rebuilt from single rows.
        public var id: UUID?
        /// Identifier of the time zone at START. nil in journals written before it was recorded.
        public var zone: String?
        public init(epoch: Date, run: FinishedRun, id: UUID? = nil, zone: String? = nil) {
            self.epoch = epoch; self.run = run; self.id = id; self.zone = zone
        }
        public var mark: RunMark {
            RunMark(id: id, start: epoch.addingTimeInterval(run.summary.start), end: epoch.addingTimeInterval(run.summary.end), dayUnknown: run.summary.dayUnknown)
        }
        public var cutOff: Bool { run.summary.interrupted == true }
        /// Whether one of these runs is this one.
        public func isAmong(_ marks: [RunMark]) -> Bool { marks.contains { $0.covers(mark, cutOff: cutOff) } }
    }
    /// Raw data waiting for free space, about an hour of phone motion.
    private static let rawLimit = 16 << 20
    private static let retrySeconds = 5.0
    /// Seconds of an open descent that the end of the app or a sudden loss of power may cost: a phone in the cold switches off without
    /// warning. While recording, `flush` is called this often, and every commit is handed to the flash.
    public static let flushSeconds = 0.75

    private let file: URL
    private var db: OpaquePointer?
    private var runRows = [Row](), rawRows = [Row]()
    /// Records in the order they happened. They stay here until the disk has taken them.
    private var waiting = [(kind: String, payload: Data)]()
    /// Seconds. Another one only in tests.
    var clock: () -> Double = { ProcessInfo.processInfo.systemUptime }
    /// Told after each commit. Only for tests.
    var wrote: (() -> Void)?
    private lazy var last = clock()
    private var failedAt: Double?
    /// Runs that the last `recover()` has put together from single rows.
    private var rebuilt = [Entry]()
    /// The same with the record of their START, 0 if there is none. See `unfinishedRuns`.
    private var unfinished = [(recording: Int64, entry: Entry)]()
    private let isCopy: Bool
    private let encoder = PropertyListEncoder()
    private var zone: String?

    /// Raw records given up because the disk stayed full. Turns, points and runs are never given up.
    public private(set) var droppedRaw = 0
    /// Those that the file does not mention yet.
    private var unnoted = 0
    /// Whether points, turns or runs still wait for the disk. Whoever lets go of the journal now loses them.
    public var holdsRecords: Bool { !runRows.isEmpty || waiting.contains { $0.kind != "raw" } }
    /// Records the last `recover()` could not read. They stay in the file.
    public private(set) var unreadable = 0

    public static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Piste-v1.sqlite")
    }

    public init(_ url: URL = RunJournal.url, rebuilding: Bool = false) throws {
        file = url
        isCopy = false
        encoder.outputFormat = .binary
        if rebuilding {
            // Validate before opening a writer. Damaged or missing history must never
            // become an empty substitute, including if the path disappears after validation.
            _ = try Self.historyForRebuild(url)
            try check(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil))
            sqlite3_busy_timeout(db, 500)
            try sql("PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL;")
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try open() } catch let e as SQLError where e.isDamage {
            try setAside()
            try open()
        }
    }

    /// Database reconstruction must never replace a missing or damaged history with a new file.
    public static func historyForRebuild(_ url: URL = RunJournal.url) throws -> RunJournal {
        try check(url)
        let journal = try RunJournal(reading: url)
        var found = false
        try journal.query("SELECT 1 FROM log WHERE kind IN ('phone','boots','run') LIMIT 1") { _ in found = true }
        if !found { found = try !journal.timelineIDs().isEmpty }
        guard found else { throw CocoaError(.fileReadCorruptFile) }
        _ = try journal.deletedRuns()
        return journal
    }

    /// A copy from another iPhone, only for reading: no table is made in it, and a damaged one is not set aside.
    init(reading url: URL) throws {
        file = url
        isCopy = true
        try check(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil))
    }

    deinit { sqlite3_close(db) }

    // MARK: SQLite

    private struct SQLError: LocalizedError {
        let code: Int32, text: String
        var isDamage: Bool { code & 0xFF == SQLITE_CORRUPT || code & 0xFF == SQLITE_NOTADB }
        var isBusy: Bool { code & 0xFF == SQLITE_BUSY || code & 0xFF == SQLITE_LOCKED }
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

    // One current snapshot per phone source. Kept apart from raw retention and open-run boundaries.
    // Includes original track and turns, including for runs that arrived solely via import.
    public func timelineIDs() throws -> [UUID] {
        var exists = false, ids = [UUID]()
        try query("SELECT 1 FROM sqlite_master WHERE type='table' AND name='phoneTimeline'") { _ in exists = true }
        guard exists else { return [] }
        try query("SELECT source FROM phoneTimeline ORDER BY source") { s in
            guard let text = sqlite3_column_text(s,0), let id = UUID(uuidString:String(cString:text)) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            ids.append(id)
        }
        return ids
    }

    public func timeline(_ id: UUID) throws -> TransferRun? {
        var found: TransferRun?
        try query("SELECT payload FROM phoneTimeline WHERE source='\(id.uuidString)'") { s in
            guard let bytes = sqlite3_column_blob(s,0) else { throw CocoaError(.fileReadCorruptFile) }
            let data = Data(bytes:bytes,count:Int(sqlite3_column_bytes(s,0)))
            let snapshot = try PropertyListDecoder().decode(TransferRun.self,from:data)
            guard snapshot.validPhoneSource, snapshot.mark.id == id else { throw CocoaError(.fileReadCorruptFile) }
            found = snapshot
        }
        return found
    }

    public func saveTimeline(_ snapshot: TransferRun) throws {
        guard !isCopy, snapshot.validPhoneSource, let id = snapshot.mark.id else { throw CocoaError(.fileWriteUnknown) }
        let bytes = try encoder.encode(snapshot)
        guard bytes.count <= Int(Int32.max) else { throw CocoaError(.fileWriteOutOfSpace) }
        try sql("CREATE TABLE IF NOT EXISTS phoneTimeline(source TEXT PRIMARY KEY, payload BLOB NOT NULL)")
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        try check(sqlite3_prepare_v2(db,"INSERT OR REPLACE INTO phoneTimeline(source,payload) VALUES('\(id.uuidString)',?)",-1,&stmt,nil))
        try bytes.withUnsafeBytes { b in
            try check(sqlite3_bind_blob(stmt,1,b.baseAddress,Int32(b.count),unsafeBitCast(-1,to:sqlite3_destructor_type.self)))
            try check(sqlite3_step(stmt),SQLITE_DONE)
        }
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
    public func begin(epoch: Date, phone: Bool, zone: String? = nil) throws {
        try seal()
        self.zone = zone
        waiting.append((phone ? "phone" : "boots", try encoder.encode([epoch])))
        if let zone { waiting.append(("zone", try encoder.encode([zone]))) }
        try write()
    }

    public func append(_ row: Row) throws {
        if row.isKept { runRows.append(row) } else { rawRows.append(row) }
        let now = clock()
        // only if nobody calls `flush`, or if it comes late: two clocks at the same pace would write twice as often
        guard now - last >= 2 * Self.flushSeconds || runRows.count + rawRows.count >= 256 else { return }
        try seal()
        if let failedAt, now - failedAt < Self.retrySeconds { return }     // reported by the call that failed
        try write()
    }

    /// Afterwards everything is on the flash. If this throws, everything except the end mark is kept and written by a later call.
    public func flush(run: FinishedRun? = nil, epoch: Date = Date(), id: UUID? = nil, end: Bool = false) throws {
        try seal()
        if end {
            // The database has them now. After the end mark their single rows are not read again, so `finishedRuns` needs them as a whole.
            for e in rebuilt { waiting.append(("run", try encoder.encode(e))) }
            rebuilt = []
        }
        if let run { waiting.append(("run", try encoder.encode(Entry(epoch: epoch, run: run, id: id, zone: zone)))) }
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
            unnoted += 1
        }
    }

    private func write(end: Bool = false) throws {
        guard !waiting.isEmpty || end else { return }
        do { try commit(waiting, end: end) } catch {
            failedAt = clock()
            // Raw data is by far the most. A disk that is full for all of it often still has room for what must not get lost, and the
            // app may be ended before there is more. Raw data has no place in the order, so it can follow later.
            let records = waiting.filter { $0.kind != "raw" }
            if !end, !records.isEmpty, records.count < waiting.count, (error as? SQLError)?.isBusy != true, (try? commit(records)) != nil {
                waiting.removeAll { $0.kind != "raw" }
            }
            throw error
        }
        waiting.removeAll(keepingCapacity: true)
        failedAt = nil
        wrote?()
    }

    /// All of them or none.
    private func commit(_ records: [(kind: String, payload: Data)], end: Bool = false) throws {
        let lost = unnoted == 0 ? nil : try encoder.encode([Row(note: JournalNote(.droppedRaw, count: unnoted))])
        try sql("BEGIN IMMEDIATE")
        do {
            for r in records { try insert(r.kind, r.payload) }
            if let lost { try insert("data", lost) }        // last: a START may be among the others
            if end { try insert("end", Data([1])) }
            try sql("COMMIT")
        } catch { try? sql("ROLLBACK"); throw error }
        unnoted = 0
    }

    // MARK: deleted runs

    /// Notes that the rider has deleted a run, so that `recover()` never brings it back. Call it before the run leaves the database.
    /// The recorded data stays. If this throws, nothing was noted and the run must not be deleted.
    @discardableResult public func forget(_ run: RunMark) throws -> Int64 {
        try insert("gone", encoder.encode(run))
        return sqlite3_last_insert_rowid(db)
    }

    /// Takes a note of `forget` back, for a deletion that did not happen.
    public func withdraw(_ note: Int64) throws { try sql("DELETE FROM log WHERE id=\(note) AND kind='gone'") }

    /// The runs the rider has deleted.
    public func deletedRuns() throws -> [RunMark] {
        let decoder = PropertyListDecoder()
        var gone = [RunMark]()
        try query("SELECT payload FROM log WHERE kind='gone'") { s in
            guard let bytes = sqlite3_column_blob(s, 0) else { throw CocoaError(.fileReadCorruptFile) }
            gone.append(try decoder.decode(RunMark.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(s, 0)))))
        }
        return gone
    }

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
    /// Returns how many old records had to stay because nobody can read them: they may hold turns, and perhaps raw data.
    @discardableResult public func deleteRawData(copies files: ExportFiles = .shared) throws -> Int {
        Self.copies.lock()
        defer { Self.copies.unlock() }
        let kept = try removeRawRecords()
        // hands the space back to the system
        try sql("VACUUM; PRAGMA wal_checkpoint(TRUNCATE);")
        try files.removeAll([.journal])
        return kept
    }

    /// Small transactions: each one is either complete or did not happen.
    @discardableResult func removeRawRecords(batch: Int = 200) throws -> Int {
        var ids = [Int64](), unread = 0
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
                        guard let rows = try? decoder.decode([Row].self, from: payload(id)) else { unread += 1; continue }
                        kept = rows.filter(\.isKept)
                            .map { Row(point: $0.point, turn: $0.turn, withdrawn: $0.withdrawn, sensors: $0.sensors, note: $0.note) }
                    }
                    if kept.isEmpty { try sql("DELETE FROM log WHERE id=\(id)") } else { try replace(id, encoder.encode(kept)) }
                }
                try sql("COMMIT")
            } catch { try? sql("ROLLBACK"); throw error }
        }
        return unread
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
    public func recover(strict: Bool = false) throws -> [Entry] {
        unreadable = 0
        unfinished = []
        var records = [(id: Int64, kind: String)](), damaged = false
        /// nil if the pages of the file are damaged; any other error, for example a locked file, is passed on.
        func reading<T>(_ f: () throws -> T) throws -> T? {
            do { return try f() } catch let e as SQLError where e.isDamage && !strict { damaged = true; return nil }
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
        var entries = [Entry](), tail = [Int64](), phone = false, zone: String?
        /// Runs that have no record of their own yet.
        var loose = [Entry]()
        // The times in the rows count from the start of the app, so they say nothing without the record of START. If that is damaged,
        // the day is unknown, and `epoch` is only a place holder: the start before, or the file.
        var start: Int64 = 0, dayKnown = true
        var epoch = (try? FileManager.default.attributesOfItem(atPath: file.path)[.creationDate] as? Date) ?? Date(timeIntervalSince1970: 0)
        func partial() throws {
            var points = [TrackPoint](), turns = [TurnMetrics](), latest: Double?, sensors: [SensorUsed]?
            for id in tail {
                for row in try read([Row].self, id) ?? [] {
                    if let used = row.sensors { sensors = used }
                    if let from = row.withdrawn { turns.removeAll { $0.end >= from } }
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
            var run = FinishedRun(interrupted: turns, track: points, phone: phone)
            if !phone { run.summary.sensors = sensors }
            if !dayKnown {
                run.summary.dayUnknown = true
                // the same each time the journal is read, so that it arrives in the database once
                let id = Self.id(start, run.summary.start)
                loose.append(Entry(epoch: epoch, run: run, id: id, zone: zone))
            } else { loose.append(Entry(epoch: epoch, run: run, zone: zone)) }
            entries.append(loose[loose.count - 1])
            unfinished.append((start, loose[loose.count - 1]))
        }
        /// START as a finished run of the same recording has it, for a damaged record at `index`.
        func began(before index: Int) -> Date? {
            for r in records[(index + 1)...] {
                if r.kind == "phone" || r.kind == "boots" { return nil }
                if r.kind == "run", let e = try? decoder.decode(Entry.self, from: payload(r.id)), e.run.summary.dayUnknown != true { return e.epoch }
            }
            return nil
        }
        for (index, r) in records.enumerated() {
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
                zone = nil
                start = r.id
                let known = try read([Date].self, r.id)?.first ?? began(before: index)
                dayKnown = known != nil
                if let known { epoch = known }
            case "zone": zone = try read([String].self, r.id)?.first
            default: unreadable += 1
            }
        }
        try partial()

        var gone = [Int64]()
        try reading { try query("SELECT id FROM log WHERE kind='gone'") { gone.append(sqlite3_column_int64($0, 0)) } }
        let deleted = try gone.map { id -> RunMark in
            guard let mark = try read(RunMark.self, id) else { throw CocoaError(.fileReadCorruptFile) }
            return mark
        }
        func isDeleted(_ e: Entry) -> Bool { e.isAmong(deleted) }
        entries.removeAll(where: isDeleted)
        rebuilt = damaged ? [] : loose.filter { !isDeleted($0) }
        unfinished.removeAll { isDeleted($0.entry) }

        if damaged, !isCopy {
            // the file cannot be continued: start a new one with what was readable
            try setAside()
            try open()
            for d in deleted { waiting.append(("gone", try encoder.encode(d))) }
            for e in entries {
                waiting.append((e.run.summary.phone == nil ? "boots" : "phone", try encoder.encode([e.epoch])))
                waiting.append(("run", try encoder.encode(e)))
            }
            try write()
        }
        return entries
    }

    private static func id(_ record: Int64, _ t: Double) -> UUID {
        let b = withUnsafeBytes(of: (record.bigEndian, t.bitPattern.bigEndian)) { Array($0) }
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    /// The records of all finished runs of all days, the oldest first, for a database that has to be made again. Read them one after
    /// the other with `finishedRun`: a season does not fit into memory. `recording` is the same for the runs between START and STOP.
    public func finishedRuns(strict: Bool = false) throws -> [(recording: Int64, record: Int64)] {
        var found = [(recording: Int64, record: Int64)](), recording: Int64 = 0
        do {
            try query("SELECT id,kind FROM log WHERE kind IN ('run','boots','phone') ORDER BY id") { s in
                let id = sqlite3_column_int64(s, 0)
                if sqlite3_column_text(s, 1).map({ String(cString: $0) }) == "run" { found.append((recording, id)) } else { recording = id }
            }
        } catch let e as SQLError where e.isDamage && !strict {}
        return found
    }

    /// Runs that were cut off and that a copy has only as single rows, because Alto had not been started again when it was made. Reads only.
    /// Without the record of START nothing says when they were.
    func unfinishedRuns() throws -> [(recording: Int64, entry: Entry)] {
        _ = try recover()
        return unfinished.filter { $0.recording != 0 }
    }

    /// Whether the record of a finished run can be read, also if the rider has deleted it.
    func isReadable(_ record: Int64) throws -> Bool { (try? PropertyListDecoder().decode(Entry.self, from: payload(record))) != nil }

    // MARK: a copy from another iPhone

    static func isDatabase(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        return (try? h.read(upToCount: 15)) == Data("SQLite format 3".utf8)
    }

    /// Whether the file was taken from an app at work instead of "Export journal". The last runs may still have been in a file beside it.
    static func isInUse(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        return (try? h.read(upToCount: 20)).map { $0.count == 20 && $0[18] == 2 } ?? false       // WAL, an export never has it
    }

    /// Throws if the file is damaged, cut off or no journal. Opened as a journal it would be set aside and begun again.
    static func check(_ url: URL) throws {
        var db: OpaquePointer?, stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt); sqlite3_close(db) }
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, "PRAGMA integrity_check(1)", -1, &stmt, nil) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_ROW,
              sqlite3_column_text(stmt, 0).map({ String(cString: $0) }) == "ok" else { throw BackupFile.Problem.damaged }
        sqlite3_finalize(stmt)
        stmt = nil
        guard sqlite3_prepare_v2(db, "SELECT 1 FROM sqlite_master WHERE type='table' AND name='log'", -1, &stmt, nil) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_ROW
        else { throw BackupFile.Problem.notABackup }
        sqlite3_finalize(stmt)
        stmt = nil
        guard sqlite3_prepare_v2(db, "SELECT id,kind,payload FROM log LIMIT 1", -1, &stmt, nil) == SQLITE_OK else { throw BackupFile.Problem.notABackup }
    }

    /// For rebuilding the database. Only a verified deletion can be skipped as success.
    /// Load deletedRuns first. A broken deletion history must stop the entire rebuild.
    public func rebuilding(_ record: Int64, excluding deleted: [RunMark]) throws -> Entry? {
        let entry = try PropertyListDecoder().decode(Entry.self, from: payload(record))
        return entry.isAmong(deleted) ? nil : entry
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
        return try gone.contains { try read(RunMark.self, $0).map { e.isAmong([$0]) } == true } ? nil : e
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
            p.lean(turns)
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
