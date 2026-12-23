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
    private var db: OpaquePointer?
    private var pending = [Row]()
    private var last = ProcessInfo.processInfo.systemUptime
    private let encode = PropertyListEncoder()
    public static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Piste-v1.sqlite")
    }
    public init(_ url: URL = RunJournal.url) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),withIntermediateDirectories:true)
        guard sqlite3_open(url.path,&db) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        sqlite3_busy_timeout(db,500)
        try sql("PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; CREATE TABLE IF NOT EXISTS log(id INTEGER PRIMARY KEY, kind TEXT, payload BLOB);")
    }
    deinit { sqlite3_close(db) }
    private func sql(_ s: String) throws {
        guard sqlite3_exec(db,s,nil,nil,nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
    }
    private func insert(_ kind: String,_ data: Data) throws {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db,"INSERT INTO log(kind,payload) VALUES('\(kind)',?)",-1,&stmt,nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        try data.withUnsafeBytes { b in
            guard sqlite3_bind_blob(stmt,1,b.baseAddress,Int32(b.count),unsafeBitCast(-1,to:sqlite3_destructor_type.self)) == SQLITE_OK,
                  sqlite3_step(stmt) == SQLITE_DONE else { throw CocoaError(.fileWriteUnknown) }
        }
    }
    /// Consistent snapshot, including WAL pages. Never copy a live SQLite main file by itself.
    public func snapshot() throws -> URL {
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("Mos-\(UUID().uuidString).sqlite")
        let path = target.path.replacingOccurrences(of:"'",with:"''")
        try sql("VACUUM INTO '\(path)'")
        return target
    }
    public func begin(epoch: Date, phone: Bool) throws {
        try insert(phone ? "phone" : "boots",encode.encode([epoch]))
    }
    public func append(_ row: Row) throws {
        pending.append(row)
        if ProcessInfo.processInfo.systemUptime-last >= 0.75 || pending.count >= 128 { try flush() }
    }
    public func flush(run: FinishedRun? = nil, epoch: Date = Date(), end: Bool = false) throws {
        try sql("BEGIN IMMEDIATE")
        do {
            if !pending.isEmpty { try insert("data",encode.encode(pending)) }
            if let run { try insert("run",encode.encode(Entry(epoch:epoch,run:run))) }
            if end { try insert("end",Data([1])) }
            try sql("COMMIT")
            pending.removeAll(keepingCapacity:true)
            last = ProcessInfo.processInfo.systemUptime
        } catch { try? sql("ROLLBACK"); throw error }
    }
    /// Return the unindexed tail. An interrupted recording never receives a technique score.
    public func recover() throws -> [Entry] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let query = "SELECT kind,payload FROM log WHERE id>COALESCE((SELECT max(id) FROM log WHERE kind='end'),0) ORDER BY id"
        guard sqlite3_prepare_v2(db,query,-1,&stmt,nil) == SQLITE_OK else { throw CocoaError(.fileReadCorruptFile) }
        var entries = [Entry](), points = [TrackPoint](), turns = [TurnMetrics]()
        var epoch = Date()
        let decoder = PropertyListDecoder()
        func partial() {
            guard !points.isEmpty || !turns.isEmpty else { return }
            var s = RunSummary()
            s.start = points.first?.t ?? turns.first?.start ?? 0
            s.end = points.last?.t ?? turns.last?.end ?? s.start
            s.turnCount = turns.count
            s.interrupted = true
            entries.append(Entry(epoch:epoch,run:FinishedRun(summary:s,turns:turns,jumps:[],track:points)))
            points = []; turns = []
        }
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW,let b = sqlite3_column_blob(stmt,1) else { throw CocoaError(.fileReadCorruptFile) }
            let data = Data(bytes:b,count:Int(sqlite3_column_bytes(stmt,1)))
            switch String(cString:sqlite3_column_text(stmt,0)) {
            case "data":
                for row in try decoder.decode([Row].self,from:data) {
                    if let p = row.point { points.append(p) }
                    if let t = row.turn { turns.append(t) }
                }
            case "run":
                entries.append(try decoder.decode(Entry.self,from:data))
                points = []; turns = []
            default:
                partial()
                epoch = try decoder.decode([Date].self,from:data)[0]
            }
        }
        partial()
        return entries
    }
}
#endif
