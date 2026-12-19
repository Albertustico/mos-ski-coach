import Foundation

/// Repeatable random numbers, so that tests and replays see the same tasks.
public struct SeededRandom: RandomNumberGenerator, Sendable {
    private var s: UInt64
    public init(_ seed: UInt64) { s = seed &+ 0x9E3779B97F4A7C15 }
    public mutating func next() -> UInt64 {
        s = s &+ 0x9E3779B97F4A7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

public struct ReactionSummary: Equatable, Sendable {
    public var valid: [Double]          // ms
    public var falseStarts: Int, misses: Int
    public init(times: [Double]) {
        // below 100 ms nobody reacts, that was a guess; above 1500 ms the attention was elsewhere
        valid = times.filter { $0 >= 100 && $0 <= 1500 }
        falseStarts = times.filter { $0 < 100 }.count
        misses = times.filter { $0 > 1500 }.count
    }
    public var median: Double? {
        guard !valid.isEmpty else { return nil }
        let s = valid.sorted(), n = s.count
        return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
    }
    public var best: Double? { valid.min() }
    public var spread: Double? {
        guard valid.count >= 2 else { return nil }
        let m = valid.reduce(0, +) / Double(valid.count)
        return (valid.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(valid.count - 1)).squareRoot()
    }
}

/// Two right answers in a row: harder. One wrong answer: easier.
public struct AdaptiveLevel: Codable, Equatable, Sendable {
    public var level: Int, lowest: Int, highest: Int
    private var streak = 0
    public init(level: Int, in range: ClosedRange<Int>) { self.level = level; lowest = range.lowerBound; highest = range.upperBound }
    public mutating func answer(_ right: Bool) {
        if right {
            streak += 1
            if streak >= 2 { level = min(level + 1, highest); streak = 0 }
        } else { level = max(level - 1, lowest); streak = 0 }
    }
}

public struct MathTask: Equatable, Sendable {
    public enum Operation: String, Codable, Sendable, CaseIterable, Identifiable {
        case add = "+", subtract = "−", multiply = "×", divide = "÷"
        public var id: String { rawValue }
    }
    public var a: Int, b: Int, operation: Operation
    public var result: Int {
        switch operation {
        case .add: a + b
        case .subtract: a - b
        case .multiply: a * b
        case .divide: a / b
        }
    }
    public var text: String { "\(a) \(operation.rawValue) \(b)" }
    public static func make<R: RandomNumberGenerator>(_ op: Operation, level: Int, using r: inout R) -> MathTask {
        let l = max(level, 1), big = [10, 20, 50, 100, 200, 500, 1000][min(l - 1, 6)], small = min(9 + (l - 1) * 2, 25)
        switch op {
        case .add: return MathTask(a: .random(in: 1...big, using: &r), b: .random(in: 1...big, using: &r), operation: op)
        case .subtract:
            let a = Int.random(in: 2...big, using: &r)
            return MathTask(a: a, b: .random(in: 1...a, using: &r), operation: op)
        case .multiply: return MathTask(a: .random(in: 2...small, using: &r), b: .random(in: 2...max(9, small / 2), using: &r), operation: op)
        case .divide:
            let b = Int.random(in: 2...max(9, small / 2), using: &r)
            return MathTask(a: b * .random(in: 2...small, using: &r), b: b, operation: op)
        }
    }
}
