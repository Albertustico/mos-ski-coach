import Foundation

/// Compact binary form of a track: version byte, start values as Double, then 8 Float32 per point, little endian.
public enum TrackCodec {
    public static func encode(_ track: [TrackPoint]) -> Data {
        var d = Data([1])
        guard let f = track.first else { return d }
        d.reserveCapacity(25 + track.count * 32)
        for v in [f.t, f.lat, f.lon] { withUnsafeBytes(of: v.bitPattern.littleEndian) { d.append(contentsOf: $0) } }
        for p in track {
            for v in [p.t - f.t, p.lat - f.lat, p.lon - f.lon, p.speed, p.alt, p.edgeLeft, p.edgeRight, p.g] {
                withUnsafeBytes(of: Float(v).bitPattern.littleEndian) { d.append(contentsOf: $0) }
            }
        }
        return d
    }

    /// nil for damaged data.
    public static func decode(_ data: Data) -> [TrackPoint]? {
        let b = [UInt8](data)
        guard b.first == 1 else { return nil }
        if b.count == 1 { return [] }
        guard b.count >= 25, (b.count - 25) % 32 == 0 else { return nil }
        func raw(_ o: Int, _ n: Int) -> UInt64 { (0..<n).reduce(0) { $0 | UInt64(b[o + $1]) << UInt64(8 * $1) } }
        let start = (0..<3).map { Double(bitPattern: raw(1 + $0 * 8, 8)) }
        return stride(from: 25, to: b.count, by: 32).map { o in
            let v = (0..<8).map { Double(Float(bitPattern: UInt32(raw(o + $0 * 4, 4)))) }
            return TrackPoint(t: start[0] + v[0], lat: start[1] + v[1], lon: start[2] + v[2], speed: v[3], alt: v[4],
                              edgeLeft: v[5], edgeRight: v[6], g: v[7])
        }
    }
}
