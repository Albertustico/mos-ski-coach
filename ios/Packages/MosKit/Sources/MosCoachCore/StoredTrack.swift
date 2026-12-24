import Foundation
import MosFusion
#if canImport(Compression)
import Compression
#endif

/// What the database has for the track of a run. A lost row or a changed byte must not look like a complete route, and a damaged track
/// must not look like a run without GPS.
public enum StoredTrack: Equatable, Sendable {
    /// The number of points and the checksum written with them agree.
    case verified([TrackPoint])
    /// Readable, but stored before there was a checksum, so nobody can say whether something is missing.
    case unverified([TrackPoint])
    /// The run was recorded without a position.
    case empty
    /// Nothing is stored, not even that there was no position.
    case missing
    case damaged
    /// Written by a newer version of the app.
    case unsupported

    public enum Status: String, Codable, Sendable {
        case verified, unverified, empty, missing, damaged, unsupported
        /// Why there is no track. nil if there is one.
        public var note: String? {
            switch self {
            case .verified, .unverified: return nil
            case .empty: return "No track. There was no GPS signal during this run."
            case .missing: return "The saved track of this run is missing. Its turns and score are not affected."
            case .damaged: return "The saved track of this run is damaged. Its turns and score are not affected."
            case .unsupported: return "The track of this run was saved by a newer version of Alto."
            }
        }
        /// For two runs in one file: the worse of both.
        static func joined(_ a: Status?, _ b: Status?) -> Status? {
            guard let a, let b else { return nil }
            let order: [Status] = [.verified, .empty, .unverified, .unsupported, .missing, .damaged]
            return order.last { $0 == a || $0 == b }
        }
    }
    public var status: Status {
        switch self {
        case .verified: return .verified
        case .unverified: return .unverified
        case .empty: return .empty
        case .missing: return .missing
        case .damaged: return .damaged
        case .unsupported: return .unsupported
        }
    }
    /// Empty if there is no point that can be relied on.
    public var points: [TrackPoint] {
        switch self {
        case .verified(let p), .unverified(let p): return p
        case .empty, .missing, .damaged, .unsupported: return []
        }
    }

    // MARK: format
    // byte 0: `mark`, then little endian the number of points, the length of the codec data and the checksum of all that, 4 bytes each,
    // then the codec data, LZFSE compressed where the system can do it. Data without the mark is from before.

    private static let mark: UInt8 = 16, head = 13
    /// More than a day at 10 Hz. A damaged length must not ask for gigabytes.
    private static let limit = 64 << 20

    static func data(_ track: [TrackPoint]) -> Data {
        let raw = TrackCodec.encode(track)
        let sizes = bytes(UInt32(track.count)) + bytes(UInt32(raw.count))
        return Data([mark]) + sizes + bytes(CRC32.of(sizes + raw)) + (deflated(raw) ?? raw)
    }

    public init(_ data: Data) {
        let data = Data(data)           // indices from 0
        guard let first = data.first else { self = .missing; return }
        guard first == Self.mark else {
            guard let raw = Self.isCompressed(data) ? Self.inflated(data, limit: Self.limit) : data, let version = raw.first else { self = .damaged; return }
            guard let track = TrackCodec.decode(raw) else { self = Self.isNewer(version) ? .unsupported : .damaged; return }
            self = track.isEmpty ? .empty : .unverified(track)
            return
        }
        guard data.count > Self.head else { self = .damaged; return }
        let count = Self.number(data, 1), length = Self.number(data, 5), body = data.dropFirst(Self.head)
        guard length <= Self.limit, let raw = Self.isCompressed(body) ? Self.inflated(Data(body), limit: length) : Data(body),
              raw.count == length, Int(CRC32.of(data[1..<9] + raw)) == Self.number(data, 9) else { self = .damaged; return }
        guard let track = TrackCodec.decode(raw) else { self = raw.first.map(Self.isNewer) == true ? .unsupported : .damaged; return }
        guard track.count == count else { self = .damaged; return }
        self = track.isEmpty ? .empty : .verified(track)
    }

    /// Versions of the codec or of this format that may come. The mark itself and "b" of compressed data are not among them.
    private static func isNewer(_ version: UInt8) -> Bool { (4..<32).contains(version) }

    private static func bytes(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    private static func number(_ d: Data, _ at: Int) -> Int { (0..<4).reduce(0) { $0 | Int(d[at + $1]) << (8 * $1) } }

    // MARK: compression

    /// Compressed data starts with "bvx", the codec with its version.
    private static func isCompressed(_ d: Data) -> Bool { d.starts(with: Data("bvx".utf8)) }

    private static func deflated(_ raw: Data) -> Data? {
        #if canImport(Compression)
        return try? (raw as NSData).compressed(using: .lzfse) as Data
        #else
        return nil
        #endif
    }

    /// nil if the data is damaged or longer than `limit`. Never takes more memory than that.
    private static func inflated(_ data: Data, limit: Int) -> Data? {
        #if canImport(Compression)
        let room = limit + 1            // a full buffer means that something was cut off
        let target = UnsafeMutablePointer<UInt8>.allocate(capacity: room)
        defer { target.deallocate() }
        let count = data.withUnsafeBytes { source -> Int in
            guard let start = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_decode_buffer(target, room, start, data.count, nil, COMPRESSION_LZFSE)
        }
        return count > 0 && count < room ? Data(bytes: target, count: count) : nil
        #else
        return nil
        #endif
    }
}

/// The usual checksum of zip and png. It finds accidental damage, it is no protection against somebody who wants to deceive.
enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { i in (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 } }
    static func of(_ data: Data) -> UInt32 {
        let table = table
        return ~data.withUnsafeBytes { $0.reduce(~UInt32(0)) { table[Int(UInt8(truncatingIfNeeded: $0) ^ $1)] ^ ($0 >> 8) } }
    }
}
