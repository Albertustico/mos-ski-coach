import Foundation

public enum Snow: String, Sendable {
    case unknown = "–", hard = "Eis / hart", grip = "Griffig", soft = "Tief / Sulz"
    /// Shown in the app.
    public var title: String {
        switch self {
        case .unknown: return "–"
        case .hard: return "Ice / hard"
        case .grip: return "Grippy"
        case .soft: return "Powder / slush"
        }
    }
}

public struct MotionAnalyzer: Sendable {
    public private(set) var snow = Snow.unknown
    public private(set) var transitionMS: Int?
    public private(set) var symmetry: Int?
    private(set) var energyMG: Double?
    private(set) var crossings: Double?
    private var normalizer = SnowNormalizer()
    private var candidate = Snow.unknown
    private var since = 0.0
    private var previous: Double?
    private var sign = 0
    private var departure = 0.0
    private var peaks: [(Bool, Double)] = []

    /// `sensitivity`: a choice of the rider for the hints on ice. It never changes what was measured, because the classifier and with it
    /// the score use `energyMG`.
    mutating func sample(_ t: Double, _ angle: Double, _ l: UInt16?, _ r: UInt16?, sensitivity: Double = 1) {
        if let previous, t <= previous || t - previous > 0.06 {
            sign = 0
            transitionMS = nil
            candidate = .unknown
            snow = .unknown
        }
        previous = t
        // Duration between leaving one 10° edge and reaching the opposite 10° edge.
        let side = angle >= 10 ? 1 : (angle <= -10 ? -1 : 0)
        if side != 0 {
            if sign == -side {
                let dt = t - departure
                transitionMS = dt <= 1.5 ? Int((dt * 1000).rounded()) : nil
            }
            sign = side
            departure = t
        }
        energyMG = nil; crossings = nil
        // 255 is the end of the range of both numbers: at least that much, how much nobody knows
        guard let l, let r, [l, r].allSatisfy({ $0 & 255 < 255 && $0 >> 8 < 255 }) else { candidate = .unknown; snow = .unknown; return }
        let rms = (Int(l & 255) + Int(r & 255)) * 2 // mg, 4 mg/LSB
        let zcr = (Int(l >> 8) + Int(r >> 8)) / 2 // crossings/s
        normalizer.update(t, rms: Double(rms))
        let scaled = Double(rms)/normalizer.scale
        energyMG = scaled
        crossings = Double(zcr)
        let next: Snow = scaled * clamp(sensitivity,0.6,1.4) >= 120 && zcr >= 110 ? .hard :
            (rms < 8 ? .unknown : (scaled < 60 && zcr < 75 ? .soft : .grip))
        if next != candidate { candidate = next; since = t }
        if t - since >= 0.5 { snow = next }
    }

    mutating func turn(_ m: TurnMetrics) {
        peaks.append((m.isRight, m.maxEdge))
        if peaks.count > 8 { peaks.removeFirst() }
        let left = peaks.filter { !$0.0 }.map { $0.1 }
        let right = peaks.filter { $0.0 }.map { $0.1 }
        guard !left.isEmpty, !right.isEmpty else { symmetry = nil; return }
        let a = left.reduce(0,+) / Double(left.count)
        let b = right.reduce(0,+) / Double(right.count)
        symmetry = max(a,b) > 0 ? Int((100 * min(a,b) / max(a,b)).rounded()) : nil
    }
}
