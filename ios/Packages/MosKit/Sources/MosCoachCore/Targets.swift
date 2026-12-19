import Foundation
import MosFusion

/// The one thing the coach works on during a run.
public enum Focus: String, Codable, Sendable, CaseIterable {
    case edges, balance, parallel, rhythm
    public var title: String {
        switch self {
        case .edges: return "Kanten"
        case .balance: return "Balance"
        case .parallel: return "Parallelität"
        case .rhythm: return "Rhythmus"
        }
    }
}

/// Target value of one metric. `step` is the change towards "harder".
public struct Target: Codable, Equatable, Sendable {
    public var value, step, low, high: Double
    public var goodRuns = 0
    public init(_ value: Double, step: Double, low: Double, high: Double) {
        self.value = value; self.step = step; self.low = low; self.high = high
    }

    /// Two runs in a row with a hit rate of 70 % make it harder, below 30 % makes it easier by half a step.
    public mutating func record(hitRate h: Double) {
        if h >= 0.7 {
            goodRuns += 1
            if goodRuns >= 2 {
                value = clamp(value + step, low, high)
                goodRuns = 0
            }
        } else {
            goodRuns = 0
            if h < 0.3 { value = clamp(value - step / 2, low, high) }
        }
    }
}

public struct CoachTargets: Codable, Equatable, Sendable {
    public var edge = Target(25, step: 2, low: 15, high: 65)
    public var early = Target(50, step: 5, low: 20, high: 95)
    public var similarity = Target(80, step: 3, low: 50, high: 97)
    public var rollRate = Target(120, step: 10, low: 60, high: 300)
    /// Allowed backward lean in degrees. Harder means smaller.
    public var backseat = Target(3, step: -0.5, low: 1, high: 8)

    public init() {}

    /// Start values by index.
    public init(msi: Int) {
        edge.value = msi < 100 ? 25 : msi <= 125 ? 35 : 45
    }

    public func edgeInZone(_ t: TurnMetrics) -> Bool { t.maxEdge >= edge.value }

    public mutating func record(_ turns: [TurnMetrics]) {
        guard !turns.isEmpty else { return }
        func rate(_ hit: (TurnMetrics) -> Bool) -> Double { Double(turns.filter(hit).count) / Double(turns.count) }
        let now = self
        edge.record(hitRate: rate { $0.maxEdge >= now.edge.value })
        early.record(hitRate: rate { $0.earlyEdging >= now.early.value })
        similarity.record(hitRate: rate { $0.edgeSimilarity >= now.similarity.value })
        rollRate.record(hitRate: rate { $0.rollRate >= now.rollRate.value })
        backseat.record(hitRate: rate { $0.lean >= -now.backseat.value })
    }
}

/// Slowly moving averages of the skier, separately for short and long turns.
public struct SkierProfile: Codable, Equatable, Sendable {
    public struct Averages: Codable, Equatable, Sendable {
        public var edge = 0.0, early = 0.0, similarity = 0.0, rollRate = 0.0, lean = 0.0
        public var count = 0
        mutating func add(_ t: TurnMetrics) {
            let a = count == 0 ? 1.0 : 0.2
            edge += a * (t.maxEdge - edge)
            early += a * (t.earlyEdging - early)
            similarity += a * (t.edgeSimilarity - similarity)
            rollRate += a * (t.rollRate - rollRate)
            lean += a * (t.lean - lean)
            count += 1
        }
    }
    public var short = Averages()   // below 1.2 s
    public var long = Averages()
    public init() {}
    public mutating func add(_ t: TurnMetrics) {
        if t.duration < 1.2 { short.add(t) } else { long.add(t) }
    }
}

/// Chooses the focus: weakest weighted metric, kept until learned or stuck.
public struct FocusPlan: Codable, Equatable, Sendable {
    public private(set) var focus = Focus.balance
    private var started = false
    private var runs = 0, learned = 0
    private var bestRate = 0.0, sinceProgress = 0

    public init() {}

    static func ranking(_ s: SkiIndex.SubScores) -> [Focus] {
        let w = SkiIndex.weights
        let loss: [Focus: Double] = [
            .edges: w.edge * (100 - s.edge) + w.early * (100 - s.early),
            .balance: w.balance * (100 - s.balance),
            .parallel: w.parallel * (100 - s.parallel) + w.similarity * (100 - s.similarity),
            .rhythm: w.rhythm * (100 - s.rhythm),
        ]
        return Focus.allCases.sorted { loss[$0]! > loss[$1]! }
    }

    /// Feed after each run with the hit rate of the focus metric.
    public mutating func record(hitRate h: Double, sub: SkiIndex.SubScores) {
        let order = Self.ranking(sub)
        guard started else {
            started = true
            select(order[0])
            return
        }
        runs += 1
        learned = h >= 0.7 ? learned + 1 : 0
        if h > bestRate + 0.05 {
            bestRate = h
            sinceProgress = 0
        } else {
            sinceProgress += 1
        }
        if learned >= 3 || sinceProgress >= 4 { select(order.first { $0 != focus }!) }
    }

    private mutating func select(_ f: Focus) {
        focus = f
        runs = 0; learned = 0; bestRate = 0; sinceProgress = 0
    }
}
