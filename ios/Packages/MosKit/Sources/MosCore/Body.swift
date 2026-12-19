import Foundation

public struct JointPoint: Codable, Equatable, Sendable {
    public var x, y, confidence: Double     // image coordinates, y up
    public init(_ x: Double, _ y: Double, _ confidence: Double = 1) { self.x = x; self.y = y; self.confidence = confidence }
}

public enum BodyMath {
    /// Angle at `b` in degrees, nil if a point is not reliable. `aspect` = image width / height.
    public static func angle(_ a: JointPoint?, _ b: JointPoint?, _ c: JointPoint?, aspect: Double = 1, minimum: Double = 0.3) -> Double? {
        guard let a, let b, let c, min(a.confidence, b.confidence, c.confidence) >= minimum else { return nil }
        let u = ((a.x - b.x) * aspect, a.y - b.y), v = ((c.x - b.x) * aspect, c.y - b.y)
        let n = hypot(u.0, u.1) * hypot(v.0, v.1)
        guard n > 0 else { return nil }
        return acos(max(-1, min(1, (u.0 * v.0 + u.1 * v.1) / n))) * 180 / .pi
    }
    /// h = g t² / 8. Assumes the same body posture at take-off and landing, so it is an estimate.
    public static func jumpHeight(flightTime t: Double) -> Double? { t > 0.1 && t < 1.2 ? 9.81 * t * t / 8 : nil }
    /// Uncertainty from the frame rate: take-off and landing are each known to one frame.
    public static func jumpError(flightTime t: Double, fps: Double) -> Double { fps > 0 ? 9.81 * t / 4 * (2 / fps) : 0 }
}

/// Counts repetitions from a joint angle (elbow for push-ups, knee for squats).
public struct RepCounter: Sendable {
    public enum Exercise: String, Codable, Sendable, CaseIterable, Identifiable {
        case pushup, squat
        public var id: String { rawValue }
        public var title: String { self == .pushup ? "Liegestütze" : "Kniebeugen" }
        var bent: Double { self == .pushup ? 100 : 110 }
        var straight: Double { self == .pushup ? 150 : 160 }
        var deep: Double { self == .pushup ? 90 : 95 }
    }
    public enum Phase: Equatable, Sendable { case unknown, up, down }
    public struct Rep: Codable, Equatable, Sendable { public var duration: Double; public var minAngle: Double; public var quality: Double }

    public let exercise: Exercise
    public private(set) var phase = Phase.unknown
    public private(set) var reps: [Rep] = []
    public private(set) var correction = 0
    private var smooth: Double?, lowest = 180.0, start = 0.0, lastT: Double?
    public init(_ e: Exercise) { exercise = e }
    public var count: Int { max(reps.count + correction, 0) }
    public mutating func correct(by n: Int) { correction = max(correction + n, -reps.count) }

    /// Returns true when a repetition was completed. nil angle = body not visible.
    public mutating func add(angle: Double?, t: Double) -> Bool {
        guard let angle else {
            if let l = lastT, t - l > 2 { phase = .unknown; smooth = nil }     // lost for too long, start over
            return false
        }
        lastT = t
        let a = smooth.map { $0 + 0.5 * (angle - $0) } ?? angle
        smooth = a
        switch phase {
        case .unknown:
            if a >= exercise.straight { phase = .up }
        case .up:
            if a > exercise.straight { start = t }
            if a <= exercise.bent { phase = .down; lowest = a }
        case .down:
            lowest = min(lowest, a)
            if a >= exercise.straight {
                phase = .up
                let d = t - start
                guard d >= 0.5, d <= 12 else { return false }
                let depth = max(0, min(1, 1 - (lowest - exercise.deep) / 30)), tempo = max(0, min(1, (d - 0.4) / 1.1))
                reps.append(Rep(duration: d, minAngle: lowest, quality: 0.7 * depth + 0.3 * tempo))
                start = t
                return true
            }
        }
        return false
    }
}

/// Finds jumps in the height of the ankles over time (video analysis).
public enum JumpFinder {
    public struct Jump: Codable, Equatable, Sendable { public var takeoff: Double; public var landing: Double; public var flight: Double { landing - takeoff } }
    /// `samples`: time and mean ankle height in body heights, y up. The ground level is the 20th percentile.
    public static func find(_ samples: [(t: Double, y: Double)], threshold: Double = 0.035) -> [Jump] {
        guard samples.count >= 10 else { return [] }
        let sorted = samples.map(\.y).sorted()
        let limit = sorted[sorted.count / 5] + threshold
        var out: [Jump] = [], up: Double?
        for (a, b) in zip(samples, samples.dropFirst()) {
            func cross() -> Double { b.y == a.y ? b.t : a.t + (b.t - a.t) * (limit - a.y) / (b.y - a.y) }
            if a.y <= limit, b.y > limit { up = cross() }
            if a.y > limit, b.y <= limit, let u = up {
                let j = Jump(takeoff: u, landing: cross())
                if (0.15...1.1).contains(j.flight) { out.append(j) }
                up = nil
            }
        }
        return out
    }
}

/// Voluntary time budget: exercise earns minutes, nothing is locked.
public struct CreditRule: Codable, Equatable, Sendable {
    public var minutesPerRep: Double, dailyLimit: Int
    public init(minutesPerRep: Double = 1, dailyLimit: Int = 60) { self.minutesPerRep = minutesPerRep; self.dailyLimit = dailyLimit }
    public func credit(reps: Int, earnedToday: Int) -> Int {
        min(Int((Double(max(reps, 0)) * minutesPerRep).rounded(.down)), max(dailyLimit - earnedToday, 0))
    }
}

public struct IntervalPlan: Codable, Equatable, Sendable {
    public struct Step: Equatable, Sendable { public var title: String; public var start: Double; public var end: Double }
    public var warmup, work, rest, rounds, cooldown: Int    // seconds, count
    public init(warmup: Int = 300, work: Int = 60, rest: Int = 90, rounds: Int = 6, cooldown: Int = 300) {
        self.warmup = warmup; self.work = work; self.rest = rest; self.rounds = rounds; self.cooldown = cooldown
    }
    public var steps: [Step] {
        var t = 0.0, out: [Step] = []
        func add(_ name: String, _ s: Int) { if s > 0 { out.append(Step(title: name, start: t, end: t + Double(s))); t += Double(s) } }
        add("Einlaufen", warmup)
        for i in 0..<max(rounds, 0) {
            add("Schnell \(i + 1) von \(rounds)", work)
            if i < rounds - 1 { add("Locker", rest) }
        }
        add("Auslaufen", cooldown)
        return out
    }
    public func step(at t: Double) -> Step? { steps.first { $0.start <= t && t < $0.end } }
}
