import Foundation

/// Header of a PMTiles v3 archive. A file that was cut off or is not a map must never replace a working one,
/// and MapLibre must not be pointed at it. Loading and importing use this one check. It reads the header and the
/// whole root directory, not the other directories and the tiles, so it does not prove that every tile can be drawn.
public struct PMTilesFile: Equatable, Sendable {
    public enum Problem: Error, Equatable, Sendable { case unreadable, notAMap, version(Int), cutOff, wrongTiles, compression, damaged }

    public static let headerLength = 127
    /// The specification keeps the root directory inside the first 16 KiB.
    static let rootLimit: UInt64 = 16384
    public let minZoom, maxZoom: Int
    public let west, south, east, north: Double
    /// More than this is not unpacked. A limit of this check, not of the format: 16 KiB of real directories make far less.
    static let rootRoom = 4 << 20
    let root: Range<Int>, rootIsGzip: Bool
    let leafLength, tilesLength: UInt64

    /// `size` is the length of the complete file.
    public init(header: Data, size: Int) throws {
        let b = [UInt8](header.prefix(Self.headerLength))
        guard b.count == Self.headerLength else { throw b.starts(with: Array("PMTiles".utf8)) ? Problem.cutOff : .notAMap }
        guard b.starts(with: Array("PMTiles".utf8)) else { throw Problem.notAMap }
        guard b[7] == 3 else { throw Problem.version(Int(b[7])) }
        func number(_ at: Int, _ bytes: Int) -> UInt64 { (0..<bytes).reduce(0) { $0 | UInt64(b[at + $1]) << UInt64(8 * $1) } }
        let total = UInt64(max(size, 0))
        // root directory, metadata, leaf directories, tiles
        var sections: [Range<UInt64>] = []
        for at in [8, 24, 40, 56] {
            let offset = number(at, 8), length = number(at + 8, 8)
            guard offset <= total, length <= total - offset else { throw Problem.cutOff }
            if length > 0 { sections.append(offset..<offset + length) }
        }
        guard number(16, 8) > 0, number(64, 8) > 0 else { throw Problem.cutOff }
        // the sections may come in any order, but not inside the header or each other
        sections.sort { $0.lowerBound < $1.lowerBound }
        guard sections[0].lowerBound >= UInt64(Self.headerLength), number(8, 8) + number(16, 8) <= Self.rootLimit,
              zip(sections, sections.dropFirst()).allSatisfy({ $0.upperBound <= $1.lowerBound }) else { throw Problem.notAMap }
        guard b[99] == 1 else { throw Problem.wrongTiles }      // 1 = vector tiles, the style has only those
        // 1 = none, 2 = gzip. The directories must say which, an unknown one cannot be read.
        guard b[97] == 1 || b[97] == 2, b[98] <= 2 else { throw Problem.compression }
        root = Int(number(8, 8))..<Int(number(8, 8) + number(16, 8)); leafLength = number(48, 8); tilesLength = number(64, 8); rootIsGzip = b[97] == 2
        func degrees(_ at: Int) -> Double { Double(Int32(bitPattern: UInt32(number(at, 4)))) / 1e7 }
        minZoom = Int(b[100]); maxZoom = Int(b[101])
        west = degrees(102); south = degrees(106); east = degrees(110); north = degrees(114)
        guard minZoom <= maxZoom, maxZoom <= 30, west <= east, south <= north,
              west >= -180, east <= 180, south >= -90, north <= 90 else { throw Problem.notAMap }
    }

    // Layer names used by maps/mos_style.json. A valid vector archive can still serve the wrong role.
    static func fits(_ role: String, _ layers: Set<String>) -> Bool {
        let needed: Set<String>
        switch role {
        case "ski_at.pmtiles", "ski_alps.pmtiles": needed = ["runs", "lifts", "ski_areas"]
        case "contours_at.pmtiles", "contours_skiwelt.pmtiles": needed = ["contours"]
        case "at_base.pmtiles", "skiwelt_base.pmtiles": needed = ["landcover", "landuse", "places", "water", "roads", "boundaries", "pois", "buildings"]
        default: return false
        }
        return needed.isSubset(of: layers)
    }

    public init(contentsOf url: URL, role: String? = nil) throws {
        guard let file = try? FileHandle(forReadingFrom: url), let size = try? file.seekToEnd() else { throw Problem.unreadable }
        defer { try? file.close() }
        try file.seek(toOffset: 0)
        let header = try file.read(upToCount: Self.headerLength) ?? Data()
        try self.init(header: header, size: Int(size))
        if let role {
            func u64(_ i: Int) -> UInt64 { header.dropFirst(i).prefix(8).reversed().reduce(0) { ($0 << 8) | UInt64($1) } }
            let count = u64(32)
            guard count > 0, count <= UInt64(Self.rootRoom) else { throw Problem.damaged }
            try file.seek(toOffset: u64(24))
            struct Metadata: Decodable {
                struct Layer: Decodable { let id: String }
                let vector_layers: [Layer]
            }
            guard let stored = try file.read(upToCount: Int(count)), stored.count == Int(count),
                  let bytes = rootIsGzip ? Gzip.unpack(stored, limit: Self.rootRoom) : stored,
                  let info = try? JSONDecoder().decode(Metadata.self, from: bytes),
                  Self.fits(role, Set(info.vector_layers.map(\.id))) else { throw Problem.wrongTiles }
        }
        try file.seek(toOffset: UInt64(root.lowerBound))
        guard let stored = try file.read(upToCount: root.count), stored.count == root.count,
              let directory = rootIsGzip ? Gzip.unpack(stored, limit: Self.rootRoom) : stored, isDirectory([UInt8](directory)) else { throw Problem.damaged }
    }

    /// Whether the entries can be read, are in order and point into the file.
    private func isDirectory(_ b: [UInt8]) -> Bool {
        var at = 0
        func next() -> UInt64? {
            var v: UInt64 = 0
            for shift in stride(from: UInt64(0), to: 64, by: 7) {
                guard at < b.count else { return nil }
                let byte = b[at]
                at += 1
                if shift == 63, byte > 1 { return nil }
                v |= UInt64(byte & 0x7F) << shift
                if byte < 0x80 { return v }
            }
            return nil
        }
        // every entry takes at least 4 bytes
        guard let n = next(), n > 0, n <= UInt64(b.count / 4) else { return false }
        func column() -> [UInt64]? {
            var all: [UInt64] = []
            for _ in 0..<n { guard let v = next() else { return nil }; all.append(v) }
            return all
        }
        guard let steps = column(), let runs = column(), let lengths = column(), let offsets = column(), at == b.count else { return false }
        var id: UInt64 = 0, end: UInt64 = 0
        for i in steps.indices {
            let (sum, over) = id.addingReportingOverflow(steps[i])
            guard !over, i == 0 || steps[i] > 0, lengths[i] > 0, offsets[i] > 0 || i > 0 else { return false }
            id = sum
            // 0 means right after the entry before
            let offset = offsets[i] == 0 ? end : offsets[i] - 1, room = runs[i] == 0 ? leafLength : tilesLength
            guard offset <= room, lengths[i] <= room - offset else { return false }
            end = offset + lengths[i]
        }
        return true
    }

    public func covers(lat: Double, lon: Double) -> Bool { (south...north).contains(lat) && (west...east).contains(lon) }
}
