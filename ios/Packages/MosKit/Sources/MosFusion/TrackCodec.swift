import Foundation

/// Compact binary form of a track: version byte, start values as Double, then Float32 values per point, little endian.
/// Version 1 has 8 values per point, version 2 also the time and accuracy of the position, NaN where unknown.
public enum TrackCodec {
    public static func encode(_ track: [TrackPoint]) -> Data {
        let position = track.contains { $0.fixTime != nil || $0.accuracy != nil }
        var d = Data([position ? 2 : 1])
        guard let f = track.first else { return d }
        d.reserveCapacity(25 + track.count * (position ? 40 : 32))
        for v in [f.t, f.lat, f.lon] { withUnsafeBytes(of: v.bitPattern.littleEndian) { d.append(contentsOf: $0) } }
        for p in track {
            var values = [p.t - f.t, p.lat - f.lat, p.lon - f.lon, p.speed, p.alt, p.edgeLeft, p.edgeRight, p.g]
            if position { values += [p.fixTime.map { $0 - f.t } ?? .nan, p.accuracy ?? .nan] }
            for v in values {
                withUnsafeBytes(of: Float(v).bitPattern.littleEndian) { d.append(contentsOf: $0) }
            }
        }
        return d
    }

    /// nil for damaged data.
    public static func decode(_ data: Data) -> [TrackPoint]? {
        let b = [UInt8](data)
        guard let version = b.first, version == 1 || version == 2 else { return nil }
        if b.count == 1 { return [] }
        let count = version == 1 ? 8 : 10
        guard b.count >= 25, (b.count - 25) % (count * 4) == 0 else { return nil }
        func raw(_ o: Int, _ n: Int) -> UInt64 { (0..<n).reduce(0) { $0 | UInt64(b[o + $1]) << UInt64(8 * $1) } }
        let start = (0..<3).map { Double(bitPattern: raw(1 + $0 * 8, 8)) }
        return stride(from: 25, to: b.count, by: count * 4).map { o in
            let v = (0..<count).map { Double(Float(bitPattern: UInt32(raw(o + $0 * 4, 4)))) }
            var p = TrackPoint(t: start[0] + v[0], lat: start[1] + v[1], lon: start[2] + v[2], speed: v[3], alt: v[4],
                               edgeLeft: v[5], edgeRight: v[6], g: v[7])
            if version == 2 {
                p.fixTime = v[8].isNaN ? nil : start[0] + v[8]
                p.accuracy = v[9].isNaN ? nil : v[9]
            }
            return p
        }
    }
}
