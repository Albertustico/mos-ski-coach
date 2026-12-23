import Foundation

/// How one boot was oriented at one moment, in degrees. It comes from the gyroscope and accelerometer of its sensor, there is no magnetometer.
public struct BootPose: Codable, Equatable, Sendable {
    public enum Quality: String, Codable, Sendable, CaseIterable {
        /// Calculated from received samples.
        case measured
        /// Interpolated across a short radio gap.
        case filled
        /// Received, but the mounting, the side, the clock or the radio link is in doubt. Not for display as a measurement.
        case doubtful
    }
    /// Against gravity, positive leaning to the skier's right. The edge angle with its side is `BootPoses.edge`.
    public var roll: Double
    /// Against gravity, 0 as while standing during the calibration, positive with the shaft further forward.
    public var pitch: Double
    /// Relative only, positive turning to the right, -180...180. The zero is arbitrary and different for each boot, and it drifts.
    /// So this is no compass direction, and left minus right is not the angle between the skis. Use `headingChange`.
    /// nil if the boot points almost straight up or down.
    public var heading: Double?
    public var quality: Quality
    public init(roll: Double, pitch: Double, heading: Double? = nil, quality: Quality = .measured) {
        self.roll = roll; self.pitch = pitch; self.heading = heading; self.quality = quality
    }

    /// Rotation from the boot (x forward, y left, z up) to a level world with z up. `turned` is the rotation about the
    /// vertical to show, positive to the right, for example a `headingChange`. It is not taken from `heading`, because that has no usable zero.
    public func rotation(turned: Double = 0) -> Quat {
        let r = roll * rad / 2, p = pitch * rad / 2, y = -turned * rad / 2
        return Quat(cos(r) * cos(p) * cos(y) + sin(r) * sin(p) * sin(y),
                    sin(r) * cos(p) * cos(y) - cos(r) * sin(p) * sin(y),
                    cos(r) * sin(p) * cos(y) + sin(r) * cos(p) * sin(y),
                    cos(r) * cos(p) * sin(y) - sin(r) * sin(p) * cos(y))
    }
}

/// Both boots at one track point.
public struct BootPoses: Codable, Equatable, Sendable {
    public var left, right: BootPose?
    /// Estimated slope across the direction of travel in degrees, as used for the edge angles of the same point. 0 also if unknown.
    public var crossSlope: Double
    public init(left: BootPose?, right: BootPose?, crossSlope: Double = 0) {
        self.left = left; self.right = right; self.crossSlope = crossSlope
    }
    public subscript(side: Side) -> BootPose? { side == .left ? left : right }
    /// Edge angle with its side, positive on the edge to the skier's right. Each boot has its own sign: at the start of a turn the
    /// inside boot may still be on the old edge.
    public func edge(_ side: Side) -> Double? { self[side].map { $0.roll - crossSlope } }
}

public extension TrackPoint {
    /// The pose to show, nil if it was not measured or is in doubt. Pass `RunSummary.measured` as for `edges`.
    func pose(_ side: Side, measured: Bool = true) -> BootPose? {
        guard measured, let p = boots?[side], p.quality != .doubtful else { return nil }
        return p
    }

    /// Like `edges`, with the side: positive on the edge to the skier's right. nil also for runs saved before the side was stored.
    func signedEdge(_ side: Side, measured: Bool = true) -> Double? {
        pose(side, measured: measured) == nil ? nil : boots?.edge(side)
    }
}

public extension Array where Element == TrackPoint {
    /// How far one boot turned about the vertical between two times, in degrees, positive to the right. It follows every point,
    /// so more than half a turn is counted as well. nil across a gap and beyond 10 s, because the error of the gyroscope grows with time.
    /// The points have to be sorted by time.
    func headingChange(_ side: Side, from start: Double, to end: Double) -> Double? {
        guard end > start, end - start <= 10 else { return nil }
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if self[middle].t < start { low = middle + 1 } else { high = middle }
        }
        var sum = 0.0, last: (t: Double, heading: Double)?
        for p in self[low...].prefix(while: { $0.t <= end }) {
            guard let h = p.pose(side)?.heading else { continue }
            guard p.t - (last?.t ?? start) <= 0.35 else { return nil }
            if let last { sum += remainder(h - last.heading, 360) }
            last = (p.t, h)
        }
        guard let last, end - last.t <= 0.35 else { return nil }
        return sum
    }
}
