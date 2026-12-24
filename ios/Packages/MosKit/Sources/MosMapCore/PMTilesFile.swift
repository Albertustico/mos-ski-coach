import Foundation

/// Header of a PMTiles v3 archive. A file that was cut off or is not a map must never replace a working one,
/// and MapLibre must not be pointed at it. Loading and importing use this one check. It reads the header and the start of
/// the root directory, not the tiles, so it does not prove that every tile can be drawn.
public struct PMTilesFile: Equatable, Sendable {
    public enum Problem: Error, Equatable, Sendable { case unreadable, notAMap, version(Int), cutOff, wrongTiles, compression }

    public static let headerLength = 127
    /// The specification keeps the root directory inside the first 16 KiB.
    static let rootLimit: UInt64 = 16384
    public let minZoom, maxZoom: Int
    public let west, south, east, north: Double
    let rootOffset: Int, rootIsGzip: Bool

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
        rootOffset = Int(number(8, 8)); rootIsGzip = b[97] == 2
        func degrees(_ at: Int) -> Double { Double(Int32(bitPattern: UInt32(number(at, 4)))) / 1e7 }
        minZoom = Int(b[100]); maxZoom = Int(b[101])
        west = degrees(102); south = degrees(106); east = degrees(110); north = degrees(114)
        guard minZoom <= maxZoom, maxZoom <= 30, west <= east, south <= north,
              west >= -180, east <= 180, south >= -90, north <= 90 else { throw Problem.notAMap }
    }

    public init(contentsOf url: URL) throws {
        guard let file = try? FileHandle(forReadingFrom: url), let size = try? file.seekToEnd() else { throw Problem.unreadable }
        defer { try? file.close() }
        try file.seek(toOffset: 0)
        try self.init(header: file.read(upToCount: Self.headerLength) ?? Data(), size: Int(size))
        guard rootIsGzip else { return }
        try file.seek(toOffset: UInt64(rootOffset))
        guard try file.read(upToCount: 2) == Data([0x1F, 0x8B]) else { throw Problem.notAMap }
    }

    public func covers(lat: Double, lon: Double) -> Bool { (south...north).contains(lat) && (west...east).contains(lon) }
}
