/// What the ski screen says while the boot sensors are not ready, so that a rider without sound knows to stand still.
public enum CalibrationHint {
    /// One line for each boot that has not finished, with the words of its calibration. Empty once both have.
    public static func lines(_ calibration: [Side: CalibrationStatus]) -> [String] {
        [(Side.left, "Left"), (.right, "Right")].compactMap { side, name in
            guard let status = calibration[side], status.progress < 1 else { return nil }
            return "\(name): \(status.text)"
        }
    }
}
