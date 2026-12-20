import Foundation

/// Differential minimum transport latency estimates residual clock skew.
/// It cannot disambiguate a persistent one-sided radio delay from clock drift.
public struct LinkHealth {
    private struct Frame { let t, delay: Double; let valid: Bool }
    private var frames = [Side:[Frame]]()
    public init() {}
    public mutating func add(_ samples: [SensorSample], side: Side, arrival: Double) {
        guard let last = samples.last else { return }
        if last.lowRate { frames[side] = []; return }
        var a = frames.removeValue(forKey:side) ?? []
        for s in samples where s.t > (a.last?.t ?? -.infinity) {
            let valid = !s.reconstructed && s.acc.norm < 15.9*9.81 && s.gyro.norm < 34.8
            a.append(Frame(t:s.t,delay:arrival-last.t,valid:valid))
        }
        if let n = a.firstIndex(where:{ $0.t >= last.t-10 }), n > 0 { a.removeFirst(n) }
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
