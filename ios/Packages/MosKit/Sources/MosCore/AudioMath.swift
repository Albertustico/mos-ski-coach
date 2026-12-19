import Foundation

public enum AudioMath {
    /// dB relative to full scale. This is no calibrated sound pressure level.
    public static func dbfs(_ v: Double) -> Double { v > 1e-7 ? 20 * log10(v) : -140 }

    /// YIN pitch detection. nil when there is no clear tone.
    public static func pitch(_ x: [Float], rate: Double, low: Double = 60, high: Double = 1200, threshold: Double = 0.15) -> Double? {
        let maxLag = min(Int(rate / low), x.count / 2), minLag = max(Int(rate / high), 2)
        guard maxLag > minLag + 2 else { return nil }
        let n = x.count - maxLag
        var energy = 0.0
        for v in x { energy += Double(v * v) }
        guard (energy / Double(x.count)).squareRoot() > 0.003 else { return nil }
        var d = [Double](repeating: 1, count: maxLag + 1), sum = 0.0
        for lag in 1...maxLag {
            var s: Float = 0
            for i in 0..<n { let e = x[i] - x[i + lag]; s += e * e }
            sum += Double(s)
            d[lag] = sum > 0 ? Double(s) * Double(lag) / sum : 1
        }
        var lag = minLag
        while lag < maxLag {
            if d[lag] < threshold {
                while lag + 1 < maxLag, d[lag + 1] < d[lag] { lag += 1 }
                let a = d[lag - 1], b = d[lag], c = d[lag + 1], den = a - 2 * b + c
                return rate / (Double(lag) + (abs(den) > 1e-12 ? 0.5 * (a - c) / den : 0))
            }
            lag += 1
        }
        return nil
    }

    public static func note(_ f: Double, a4: Double = 440) -> (name: String, cents: Double) {
        let n = 69 + 12 * log2(f / a4), r = n.rounded()
        let names = ["C", "Cis", "D", "Dis", "E", "F", "Fis", "G", "Gis", "A", "Ais", "H"]
        let i = Int(r)
        return (names[((i % 12) + 12) % 12] + "\(Int((Double(i) / 12).rounded(.down)) - 1)", (n - r) * 100)
    }

    /// Tap tempo from the last taps.
    public static func tempo(taps: [Double]) -> Double? {
        let g = zip(taps, taps.dropFirst()).map { $1 - $0 }.filter { $0 > 0.2 && $0 < 2 }.sorted()
        return g.count >= 2 ? 60 / g[g.count / 2] : nil
    }
}

/// Theft alarm: reacts to clear, lasting movement, not to a knock on the table.
public struct MotionAlarmLogic: Sendable {
    public enum State: Equatable, Sendable { case off, arming(until: Double), armed, warning(until: Double), alarm }
    public private(set) var state = State.off
    public var sensitivity: Double      // 0 = calm, 1 = sensitive
    private var rest: (Double, Double, Double)?
    private var hits: [Double] = []
    public init(sensitivity: Double = 0.3) { self.sensitivity = sensitivity }

    public mutating func arm(at t: Double, delay: Double = 10) { state = .arming(until: t + delay); hits = []; rest = nil }
    public mutating func disarm() { state = .off; hits = []; rest = nil }

    /// gravity as unit vector, user acceleration in g. Returns true when the state changed.
    public mutating func add(t: Double, gravity g: (Double, Double, Double), acceleration: Double) -> Bool {
        let old = state
        switch state {
        case .off, .alarm: break
        case .arming(let until): if t >= until { state = .armed; rest = g }
        case .armed:
            let r = rest ?? g
            let tilt = acos(max(-1, min(1, g.0 * r.0 + g.1 * r.1 + g.2 * r.2))) * 180 / .pi
            let limit = 35 - 20 * sensitivity, shake = 0.5 - 0.35 * sensitivity
            if tilt > limit || acceleration > shake { hits.append(t) }
            hits.removeAll { t - $0 > 3 }
            // several hits over at least one second: a single bump is ignored
            if hits.count >= 8, let f = hits.first, t - f >= 1 { state = .warning(until: t + 5); hits = [] }
        case .warning(let until): if t >= until { state = .alarm }
        }
        return old != state
    }
}
