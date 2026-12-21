import Foundation

// Research reference; no dependency on UI, GPS, or previously stored scores.
enum ContextScore {
    static let version = "mos.context-score.experimental.1"
    enum Snow: String, Codable { case firm, grippy, soft }
    enum Task: String, Codable { case shortTurns, mediumTurns, longTurns }
    enum Grade: String, Codable { case below10, from10to20, above20 } // directional DEGREES, not piste colour
    struct Context: Codable, Equatable {
        let task: Task
        let grade: Grade
        let snow: Snow // manually recorded over full segment
        let equipmentProfile: String // skis, boots, mount pose, calibration version
        let targetProfile: String // version of the coach-approved targets
    }
    struct Interval {
        let low, center, high: Double
        var grade: Grade? {
            if low >= 0 && high < 10 { return .below10 }
            if low >= 10 && high < 20 { return .from10to20 }
            if low >= 20 { return .above20 }
            return nil
        }
    }
    // Inputs already synchronized/selected on a downhill moving, contiguous segment.
    // errH and errZ are combined endpoint allowances in metres, not statistical CI.
    static func grade(drop d: Double, distanceH h: Double, errH: Double, errZ: Double) -> Interval? {
        guard [d,h,errH,errZ].allSatisfy({ $0.isFinite }),
              h >= 50, errH >= 0, errH <= 0.2 * h, errZ >= 0, d > errZ,
              (h + errH).isFinite, (d + errZ).isFinite else { return nil }
        let k = 180.0 / Double.pi
        return Interval(low: atan2(d-errZ,h+errH)*k, center: atan2(d,h)*k,
                        high: atan2(d+errZ,h-errH)*k)
    }

    struct Features { // explicitly overridden by missing evidence, not by zero
        var pitchExcursion: Double?  // |median late boot pitch - median mid boot pitch|, deg
        var edgeGap: Double?         // median abs(L-R same direction boot angle), deg
        var steeringMismatch: Double? // abs integral of (signed left-right roll/pitch-compensated vertical gyro), deg
        var periodError: Double?     // abs(T/Tref - 1), unitless; real previous same-mode turns only
    }
    struct Quality {
        let pairCoverage: Double // genuine paired time / segment duration
        let maxPairGapMS: Double
        let clockUncertaintyMS: Double
        let mountValid: Bool
    }
    struct Targets {
        let aim, tolerance: Features
    }
    struct ProfileResult: Codable, Equatable {
        let model: String
        let value: Double
        let balance, edging, rotary, rhythm: Double
        let context: Context
        func change(from base: Self) -> Double? {
            guard model == base.model, context == base.context else { return nil }
            return value - base.value
        }
    }
    // Similarity to declared targets: 100 at target, 0 at or beyond tolerance.
    private static func metric(_ x: Double?, _ target: Double?, _ tolerance: Double?) -> Double? {
        guard let x, let target, let tolerance, x.isFinite, target.isFinite, tolerance.isFinite,
              x >= 0, target >= 0, tolerance > 0 else { return nil }
        return 100 * max(0, 1 - abs(x-target)/tolerance)
    }
    static func score(_ f: Features, q: Quality, targets: Targets, context: Context?) -> ProfileResult? {
        guard q.mountValid, (0.95...1.0).contains(q.pairCoverage), (0...40).contains(q.maxPairGapMS),
              (0...15).contains(q.clockUncertaintyMS), let context,
              !context.equipmentProfile.isEmpty, !context.targetProfile.isEmpty else { return nil }
        let a = targets.aim, t = targets.tolerance
        guard let b = metric(f.pitchExcursion,a.pitchExcursion,t.pitchExcursion),
              let e = metric(f.edgeGap,a.edgeGap,t.edgeGap),
              let r = metric(f.steeringMismatch,a.steeringMismatch,t.steeringMismatch),
              let y = metric(f.periodError,a.periodError,t.periodError) else { return nil }
        return ProfileResult(model: version, value: 1.6*(0.30*b+0.30*e+0.25*r+0.15*y),
                             balance: b, edging: e, rotary: r, rhythm: y, context: context)
    }
}
