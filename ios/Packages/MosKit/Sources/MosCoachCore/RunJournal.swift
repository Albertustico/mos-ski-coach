#if canImport(SQLite3)
import Foundation
import MosFusion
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
        public init(point: TrackPoint? = nil, turn: TurnMetrics? = nil, side: Side? = nil, packet: Data? = nil, phone: [Double]? = nil,
                    arrival: Double? = nil) {
            self.point = point; self.turn = turn; self.side = side; self.packet = packet; self.phone = phone
            self.arrival = arrival
        }
    }
    public struct Entry: Codable {
        public let epoch: Date
        public let run: FinishedRun
    }
    /// Raw data waiting for free space, about half an hour of phone motion.
    private static let rawLimit = 16 << 20
    private static let retrySeconds = 5.0

    private let file: URL
    private var db: OpaquePointer?
    private var runRows = [Row](), rawRows = [Row]()
    /// Records in the order they happened. They stay here until the disk has taken them.
    private var waiting = [(kind: String, payload: Data)]()
    private var last = ProcessInfo.processInfo.systemUptime
    private var failedAt: Double?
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

    /// Consistent snapshot, including WAL pages. Never copy a live SQLite main file by itself.
    public func snapshot() throws -> URL {
        let files = FileManager.default, folder = files.temporaryDirectory
        // earlier copies are as large as the journal and contain the location
        for old in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent.hasPrefix("Mos-") && old.pathExtension == "sqlite" { try? files.removeItem(at: old) }
        let target = folder.appendingPathComponent("Mos-\(UUID().uuidString).sqlite")
        do { try sql("VACUUM INTO '\(target.path.replacingOccurrences(of: "'", with: "''"))'") } catch {
            try? files.removeItem(at: target)
            throw error
        }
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
        let now = ProcessInfo.processInfo.systemUptime
        guard now - last >= 0.75 || runRows.count + rawRows.count >= 128 else { return }
        try seal()
        if let failedAt, now - failedAt < Self.retrySeconds { return }     // reported by the call that failed
        try write()
    }

    /// If this throws, everything except the end mark is kept and written by a later call.
    public func flush(run: FinishedRun? = nil, epoch: Date = Date(), end: Bool = false) throws {
        try seal()
        if let run { waiting.append(("run", try encoder.encode(Entry(epoch: epoch, run: run)))) }
        try write(end: end)
    }

    /// Raw data is a record of its own, so that recovery can pass over it.
    private func seal() throws {
        last = ProcessInfo.processInfo.systemUptime
        if !rawRows.isEmpty { waiting.append(("raw", try encoder.encode(rawRows))); rawRows.removeAll(keepingCapacity: true) }
        if !runRows.isEmpty { waiting.append(("data", try encoder.encode(runRows))); runRows.removeAll(keepingCapacity: true) }
        guard failedAt != nil else { return }
        var size = waiting.reduce(0) { $0 + ($1.kind == "raw" ? $1.payload.count : 0) }
        while size > Self.rawLimit, let i = waiting.firstIndex(where: { $0.kind == "raw" }) {
            size -= waiting.remove(at: i).payload.count
            droppedRaw += 1
        }
    }

    private func write(end: Bool = false) throws {
        guard !waiting.isEmpty || end else { return }
        do {
            try sql("BEGIN IMMEDIATE")
            do {
                for r in waiting { try insert(r.kind, r.payload) }
                if end { try insert("end", Data([1])) }
                try sql("COMMIT")
            } catch { try? sql("ROLLBACK"); throw error }
        } catch {
            failedAt = ProcessInfo.processInfo.systemUptime
            throw error
        }
        waiting.removeAll(keepingCapacity: true)
        failedAt = nil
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
            guard !points.isEmpty || !turns.isEmpty else { return }
            entries.append(Entry(epoch: epoch, run: FinishedRun(interrupted: turns, track: points, phone: phone)))
        }
        for r in records {
            switch r.kind {
            case "raw": break
            case "data": tail.append(r.id)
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

        if damaged {
            // the file cannot be continued: start a new one with what was readable
            try setAside()
            try open()
            for e in entries {
                waiting.append(("boots", try encoder.encode([e.epoch])))
                waiting.append(("run", try encoder.encode(e)))
            }
            try write()
        }
        return entries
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

        // an unknown speed is negative, an unknown height is 0
        var speeds = [Double](), lowest: Double?, old: LocationFix?
        for p in track {
            let fix = LocationFix(t: p.t, lat: p.lat, lon: p.lon, speed: p.speed, course: -1)
            if let old { s.distance += Geo.distance(old, fix) }
            old = fix
            if p.speed >= 0 {
                speeds = speeds.suffix(2) + [p.speed]
                s.topSpeed = max(s.topSpeed, median(speeds))
            }
            if p.alt != 0 {
                if let lowest, p.alt < lowest { s.descent += lowest - p.alt }
                lowest = min(lowest ?? p.alt, p.alt)
            }
        }
        self.init(summary: s, turns: turns, jumps: [], track: track)
    }
}
#endif
