import Foundation

/// Compact binary form of a track: version byte, start values as Double, then Float32 values per point, little endian.
/// Version 1 has 8 values per point, version 2 also the time and accuracy of the position, NaN where unknown.
/// Version 3 is version 2 followed by 15 bytes per point for the boots: one byte with the quality of the left (low) and right
/// half, 0 for no pose, then roll, pitch, heading of the left and right boot and the cross slope as Int16 in 0.01 degrees.
public enum TrackCodec {
    public static func encode(_ track: [TrackPoint]) -> Data {
        let position = track.contains { $0.fixTime != nil || $0.accuracy != nil }
        let boots = track.contains { $0.boots != nil }
        var d = Data([boots ? 3 : position ? 2 : 1])
        guard let f = track.first else { return d }
        d.reserveCapacity(25 + track.count * (boots ? 55 : position ? 40 : 32))
        for v in [f.t, f.lat, f.lon] { withUnsafeBytes(of: v.bitPattern.littleEndian) { d.append(contentsOf: $0) } }
        for p in track {
            var values = [p.t - f.t, p.lat - f.lat, p.lon - f.lon, p.speed, p.alt, p.edgeLeft, p.edgeRight, p.g]
            if position || boots { values += [p.fixTime.map { $0 - f.t } ?? .nan, p.accuracy ?? .nan] }
            for v in values {
                withUnsafeBytes(of: Float(v).bitPattern.littleEndian) { d.append(contentsOf: $0) }
            }
        }
        if boots { for p in track { append(p.boots, to: &d) } }
        return d
    }

    private static let unknown = Int16.min
    private static let qualities: [BootPose.Quality] = [.measured, .filled, .doubtful]      // the order is part of the format

    private static func append(_ b: BootPoses?, to d: inout Data) {
        /// A pose with a broken angle is no pose.
        func usable(_ p: BootPose?) -> BootPose? { p.flatMap { $0.roll.isFinite && $0.pitch.isFinite ? $0 : nil } }
        func code(_ v: Double?) -> Int16 { v.flatMap { $0.isFinite ? Int16(clamp(($0 * 100).rounded(), -32767, 32767)) : nil } ?? unknown }
        let sides = [usable(b?.left), usable(b?.right)]
        let quality = sides.map { p in p.flatMap { qualities.firstIndex(of: $0.quality) }.map { UInt8($0 + 1) } ?? 0 }
        d.append(quality[0] | quality[1] << 4)
        for v in sides.flatMap({ [$0?.roll, $0?.pitch, $0?.heading] }) + [b?.crossSlope] {
            withUnsafeBytes(of: code(v).littleEndian) { d.append(contentsOf: $0) }
        }
    }

    /// `o`: start of the 15 bytes. A quality that this version does not know counts as doubtful.
    private static func boots(_ b: [UInt8], _ o: Int) -> BootPoses? {
        func value(_ i: Int) -> Double? {
            let v = Int16(bitPattern: UInt16(b[o + 1 + 2 * i]) | UInt16(b[o + 2 + 2 * i]) << 8)
            return v == unknown ? nil : Double(v) / 100
        }
        func pose(_ quality: UInt8, _ i: Int) -> BootPose? {
            guard quality > 0, let roll = value(i), let pitch = value(i + 1) else { return nil }
            let known = Int(quality) <= qualities.count ? qualities[Int(quality) - 1] : .doubtful
            return BootPose(roll: roll, pitch: pitch, heading: value(i + 2), quality: known)
        }
        let left = pose(b[o] & 15, 0), right = pose(b[o] >> 4, 3)
        return left == nil && right == nil ? nil : BootPoses(left: left, right: right, crossSlope: value(6) ?? 0)
    }

    /// nil for damaged data. A whole row that is missing at the end cannot be seen here, `StoredTrack` knows the number of points.
    public static func decode(_ data: Data) -> [TrackPoint]? {
        let b = [UInt8](data)
        guard let version = b.first, (1...3).contains(version) else { return nil }
        if b.count == 1 { return [] }
        let count = version == 1 ? 8 : 10
        let size = count * 4 + (version == 3 ? 15 : 0)
        guard b.count > 25, (b.count - 25) % size == 0 else { return nil }
        let points = (b.count - 25) / size, poses = 25 + points * count * 4
        func raw(_ o: Int, _ n: Int) -> UInt64 { (0..<n).reduce(0) { $0 | UInt64(b[o + $1]) << UInt64(8 * $1) } }
        let start = (0..<3).map { Double(bitPattern: raw(1 + $0 * 8, 8)) }
        return (0..<points).map { i in
            let o = 25 + i * count * 4
            let v = (0..<count).map { Double(Float(bitPattern: UInt32(raw(o + $0 * 4, 4)))) }
            var p = TrackPoint(t: start[0] + v[0], lat: start[1] + v[1], lon: start[2] + v[2], speed: v[3], alt: v[4],
                               edgeLeft: v[5], edgeRight: v[6], g: v[7])
            if version >= 2 {
                p.fixTime = v[8].isNaN ? nil : start[0] + v[8]
                p.accuracy = v[9].isNaN ? nil : v[9]
            }
            if version == 3 { p.boots = boots(b, poses + i * 15) }
            return p
        }
    }
}
