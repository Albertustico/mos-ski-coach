#if canImport(SQLite3)
import Foundation
import SQLite3

/// The file of the database, for the case that it cannot be opened any more. The journal still has every run then.
public enum StoreFile {
    /// True only if SQLite itself says that the content is damaged. A locked phone, a full disk or a database of another version are no
    /// damage: there the file has to stay where it is.
    public static func isDamaged(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        var db: OpaquePointer?, stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt); sqlite3_close(db) }
        func damaged(_ code: Int32) -> Bool { code & 0xFF == SQLITE_CORRUPT || code & 0xFF == SQLITE_NOTADB }
        var code = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil)
        guard code == SQLITE_OK else { return damaged(code) }
        sqlite3_busy_timeout(db, 500)
        code = sqlite3_prepare_v2(db, "PRAGMA quick_check(1)", -1, &stmt, nil)
        guard code == SQLITE_OK else { return damaged(code) }
        code = sqlite3_step(stmt)
        guard code == SQLITE_ROW else { return damaged(code) }
        return sqlite3_column_text(stmt, 0).map { String(cString: $0) } != "ok"
    }

    /// Renames the file with everything that belongs to it. Nothing is deleted. Returns the new place.
    @discardableResult public static func setAside(_ url: URL, now: Date = Date()) throws -> URL {
        let files = FileManager.default, folder = url.deletingLastPathComponent(), name = url.deletingPathExtension().lastPathComponent
        let mark = "damaged-\(Int(now.timeIntervalSince1970))-\(UUID().uuidString.prefix(8))"
        let target = folder.appendingPathComponent("\(name).\(mark).\(url.pathExtension)")
        // large values lie in a hidden folder next to the file, which has its name
        let support = (from: folder.appendingPathComponent(".\(name)_SUPPORT"), to: folder.appendingPathComponent(".\(name).\(mark)_SUPPORT"))
        // the file itself goes last: if this is interrupted, the next start finds the damage again
        for (from, to) in [support] + ["-wal", "-shm", ""].map({ (from: URL(fileURLWithPath: url.path + $0), to: URL(fileURLWithPath: target.path + $0)) })
        where files.fileExists(atPath: from.path) {
            try files.moveItem(at: from, to: to)
        }
        return target
    }
}
#endif
