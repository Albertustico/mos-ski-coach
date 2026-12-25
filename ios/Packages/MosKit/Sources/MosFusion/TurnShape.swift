import Foundation

/// Two estimates about the course of one turn. They are Alto's own, have no part in any score, no goal and no level.
/// Both describe the boots, not the skis on the snow.
public enum TurnShape {
    /// Degrees of tilt. Below this the share says nothing, as in `EdgingSmoothness`.
    static let least = EdgingSmoothness.least

    /// Middle tilt of the outside boot between 10 and 80 % of the turn, as a share of its own highest tilt. So a high edge
    /// angle does not raise it. Late or short edging lowers it, about 85 is one even rise and fall.
    /// `phase`: 0...1 for each value of `tilt`.
    static func heldEdge(_ tilt: [Double], at phase: [Double]) -> Double? {
        guard tilt.count == phase.count, tilt.allSatisfy(\.isFinite), let top = tilt.max(), top >= least else { return nil }
        let middle = zip(tilt, phase).filter { (0.1...0.8).contains($0.1) }.map(\.0)
        guard middle.count >= 5 else { return nil }
        return 100 * clamp(median(middle) / top)
    }

    /// Degrees by which both boots turned about the vertical from edge change to edge change, mean of the two.
    /// The rate is added up only over one turn, so a slow drift of the sensor hardly counts. It says nothing about where the
    /// skis pointed to the fall line, and a skidded turn has the same angle as a carved one.
    static func bootTurn(_ rows: [PairedSample]) -> Double? {
        guard rows.count > 1 else { return nil }
        var sum = 0.0
        func rate(_ s: PairedSample) -> Double { ((s.left.yawMeasured ?? s.left.yawRate) + (s.right.yawMeasured ?? s.right.yawRate)) / 2 }
        for (a, b) in zip(rows, rows.dropFirst()) { sum += (rate(a) + rate(b)) / 2 * (b.t - a.t) }
        return sum.isFinite ? abs(sum) : nil
    }
}

public extension TurnMetrics {
    /// Both boots stood mostly on their inside edges. nil: not looked for, or saved when Alto still told it from the rotation of the
    /// boots, which was wrong too often. Those turns have no `bootTurn`. Never a width of the wedge.
    var suspectsSnowplow: Bool? { reliable == true && bootTurn != nil ? wedge : nil }
    /// Metres skied during the turn, from the GPS speed known at its end. Neither a radius nor the width of the track.
    var distance: Double? { reliable == true && duration > 0 ? knownSpeed.map { $0 * duration } : nil }
}
