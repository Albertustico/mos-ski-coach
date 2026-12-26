import Foundation
import MosMapCore

/// The file for the move to another iPhone: small records one after the other, so that a season never has to fit into memory.
///
/// `ALTOBAK1`, then for each record its kind (1 byte), the length (4 bytes, little endian), the payload and the checksum of all that. The
/// last record holds the number of records and a checksum of their checksums, and nothing may follow it. So a file that was cut off, or in
/// which a byte has changed or a record is missing, is recognised before anything of it is used.
public enum BackupFile {
    public enum Problem: Error, Equatable, LocalizedError {
        case notABackup, damaged, newerVersion
        public var errorDescription: String? {
            switch self {
            case .notABackup: "This is no file that Alto can take over."
            case .damaged: "The file is damaged or not complete. Nothing was changed. Copy it from the old iPhone again."
            case .newerVersion: "The file was made by a newer version of Alto. Update Alto on this iPhone first."
            }
        }
    }

    public enum Kind: UInt8, Sendable { case header = 1, run = 2, settings = 3, coach = 4, notes = 5, photo = 6, track = 7, end = 255 }

    static let magic = Data("ALTOBAK1".utf8)
    /// A damaged length must not ask for gigabytes.
    static let limit = 256 << 20

    static func bytes(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    static func number(_ d: Data) -> UInt32 { d.reversed().reduce(0) { $0 << 8 | UInt32($1) } }

    public static func isBackup(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        return (try? h.read(upToCount: magic.count)) == magic
    }

    /// Writes a new file. Without `finish` it stays recognisable as incomplete.
    public final class Writer {
        private let handle: FileHandle
        private var count: UInt32 = 0, sums = Data()

        public init(_ url: URL) throws {
            try BackupFile.magic.write(to: url)
            handle = try FileHandle(forWritingTo: url)
            try handle.seekToEnd()
        }
        deinit { try? handle.close() }

        public func add(_ kind: Kind, _ payload: Data) throws {
            guard payload.count <= BackupFile.limit else { throw CocoaError(.fileWriteUnknown) }
            let head = Data([kind.rawValue]) + BackupFile.bytes(UInt32(payload.count)), sum = BackupFile.bytes(CRC32.of(head + payload))
            try handle.write(contentsOf: head)
            try handle.write(contentsOf: payload)
            try handle.write(contentsOf: sum)
            if kind != .end { count += 1; sums += sum }
        }

        public func finish() throws {
            try add(.end, BackupFile.bytes(count) + BackupFile.bytes(CRC32.of(sums)))
            try handle.synchronize()
            try handle.close()
        }
    }

    /// Goes through the whole file and checks every byte. `use` gets the records before the end is known, so nothing may be changed on
    /// the first way through.
    public static func read(_ url: URL, _ use: (Kind, Data) throws -> Void) throws {
        let reader = try Reader(url)
        while let (kind, payload) = try reader.next() { try use(kind, payload) }
    }

    public final class Reader {
        private let handle: FileHandle
        private var count: UInt32 = 0, sums = Data(), ended = false

        public init(_ url: URL) throws {
            handle = try FileHandle(forReadingFrom: url)
            guard try handle.read(upToCount: BackupFile.magic.count) == BackupFile.magic else { throw Problem.notABackup }
        }
        deinit { try? handle.close() }

        private func take(_ n: Int) throws -> Data {
            guard n > 0 else { return Data() }
            guard let d = try handle.read(upToCount: n), d.count == n else { throw Problem.damaged }
            return d
        }

        /// nil after the last record.
        public func next() throws -> (Kind, Data)? {
            guard !ended else { return nil }
            let head = try take(5), length = Int(BackupFile.number(head.dropFirst()))
            guard length <= BackupFile.limit else { throw Problem.damaged }
            let payload = try take(length), sum = try take(4)
            guard BackupFile.number(sum) == CRC32.of(head + payload), let kind = Kind(rawValue: head[head.startIndex]) else { throw Problem.damaged }
            guard kind == .end else {
                count += 1; sums += sum
                return (kind, payload)
            }
            guard payload == BackupFile.bytes(count) + BackupFile.bytes(CRC32.of(sums)),
                  try handle.read(upToCount: 1)?.isEmpty ?? true else { throw Problem.damaged }
            ended = true
            return nil
        }
    }
}
