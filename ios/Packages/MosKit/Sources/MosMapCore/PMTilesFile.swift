import Foundation

/// Header of a PMTiles v3 archive. A file that was cut off or is not a map must never replace a working one,
/// and MapLibre must not be pointed at it.
public struct PMTilesFile: Equatable, Sendable {
    public enum Problem: Error, Equatable, Sendable { case unreadable, notAMap, version(Int), cutOff, wrongTiles }

    public static let headerLength = 127
    public let minZoom, maxZoom: Int
    public let west, south, east, north: Double

    /// `size` is the length of the complete file.
    public init(header: Data, size: Int) throws {
        let b = [UInt8](header.prefix(Self.headerLength))
        guard b.count == Self.headerLength else { throw b.starts(with: Array("PMTiles".utf8)) ? Problem.cutOff : .notAMap }
        guard b.starts(with: Array("PMTiles".utf8)) else { throw Problem.notAMap }
        guard b[7] == 3 else { throw Problem.version(Int(b[7])) }
        func number(_ at: Int, _ bytes: Int) -> UInt64 { (0..<bytes).reduce(0) { $0 | UInt64(b[at + $1]) << UInt64(8 * $1) } }
        let total = UInt64(max(size, 0))
        // root directory, metadata, leaf directories, tiles
        for at in [8, 24, 40, 56] {
            let offset = number(at, 8), length = number(at + 8, 8)
            guard offset <= total, length <= total - offset else { throw Problem.cutOff }
        }
        guard number(16, 8) > 0, number(64, 8) > 0 else { throw Problem.cutOff }
        guard b[99] == 1 else { throw Problem.wrongTiles }      // 1 = vector tiles, the style has only those
        func degrees(_ at: Int) -> Double { Double(Int32(bitPattern: UInt32(number(at, 4)))) / 1e7 }
        minZoom = Int(b[100]); maxZoom = Int(b[101])
        west = degrees(102); south = degrees(106); east = degrees(110); north = degrees(114)
        guard minZoom <= maxZoom, west <= east, south <= north else { throw Problem.notAMap }
    }

    public init(contentsOf url: URL) throws {
        guard let file = try? FileHandle(forReadingFrom: url), let size = try? file.seekToEnd() else { throw Problem.unreadable }
        defer { try? file.close() }
        try file.seek(toOffset: 0)
        try self.init(header: file.read(upToCount: Self.headerLength) ?? Data(), size: Int(size))
    }

    public func covers(lat: Double, lon: Double) -> Bool { (south...north).contains(lat) && (west...east).contains(lon) }
}
