import Foundation

/// Differential minimum transport latency estimates residual clock skew.
/// It cannot disambiguate a persistent one-sided radio delay from clock drift.
public struct LinkHealth {
    private struct Frame { let t, delay: Double; var valid: Bool }
    private var frames = [Side:[Frame]]()
    public init() {}
    public mutating func add(_ samples: [SensorSample], side: Side, arrival: Double) {
        guard let last = samples.last else { return }
        if last.lowRate || last.clockUncertain { frames[side] = []; return }
        var a = frames.removeValue(forKey:side) ?? []
        if let old = a.last, last.t < old.t - 1 { a = [] }     // one wrong time stamp must not block the side for good
        for s in samples where s.t > (a.last?.t ?? -.infinity) {
            let valid = !s.reconstructed && !s.clipped && s.q.isUnit && s.acc.norm < 15.9*9.81 && s.gyro.norm < 34.8
            a.append(Frame(t:s.t,delay:arrival-last.t,valid:valid))
        }
        if let n = a.firstIndex(where:{ $0.t >= last.t-10 }), n > 0 { a.removeFirst(n) }
        frames[side] = a
    }
    /// The packets came in time, but they contain no new measurement.
    mutating func discard(_ side: Side, from t: Double) {
        guard var a = frames.removeValue(forKey: side) else { return }
        for i in a.indices.reversed() { if a[i].t < t { break }; a[i].valid = false }
        frames[side] = a
    }
    public var skew: Double? {
        guard let l = frames[.left]?.map(\.delay).min(), let r = frames[.right]?.map(\.delay).min() else { return nil }
        return abs(l-r)
    }
    public func permits(_ t: Double) -> Bool {
        guard (skew ?? 1) <= 0.030 else { return false }
        return Side.allCases.allSatisfy { side in
            guard let a = frames[side], let first = a.first, let last = a.last,
                  abs(last.t-t) < 0.3, last.t-first.t >= 0.4 else { return false }
            return Double(a.filter(\.valid).count) >= 0.95 * (last.t-first.t)*104
        }
    }
}

public enum SideCheck: String, Sendable {
    case unknown = "Nicht eindeutig. Seitenprüfung wiederholen."
    case correct = "Linker Sensor bestätigt."
    case swapped = "Seiten vertauscht. Sensoren tauschen und erneut prüfen. Coaching pausiert."
    /// Shown in the app.
    public var title: String {
        switch self {
        case .unknown: return "Not clear. Repeat the side check."
        case .correct: return "Left sensor confirmed."
        case .swapped: return "Sides are swapped. Swap the sensors and check again. Coaching is paused."
        }
    }
    public static func resolve(left: Double, right: Double) -> Self {
        guard max(left,right) > 0.45, max(left,right) > 2.5*min(left,right) else { return .unknown }
        return left > right ? .correct : .swapped
    }
}
