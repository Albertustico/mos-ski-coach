import Foundation

public struct PairedSample: Sendable {
    public var t: Double
    public var left: BodySample
    public var right: BodySample
    public var rms: Double?
    public var zcr: Double?
    public var beta: Double         // cross slope, deg
    public var slopePitch: Double   // slope along the direction of travel, deg
    /// Estimated steepness of the piste in deg, nil if unknown. It says nothing about the edges.
    public var grade: Double?
    public init(t: Double, left: BodySample, right: BodySample, beta: Double = 0, slopePitch: Double = 0) {
        self.t = t; self.left = left; self.right = right; self.beta = beta; self.slopePitch = slopePitch
    }
    public var meanRoll: Double { (left.roll + right.roll) / 2 }
    public var edgeLeft: Double { abs(left.roll - beta) }
    public var edgeRight: Double { abs(right.roll - beta) }
    public var g: Double { (left.g + right.g) / 2 }
}

public struct TurnSpan: Equatable, Sendable {
    public var start, end: Double
    public var sign: Int            // +1 right turn, -1 left turn
}

/// Splits the mean roll angle into turns. Boundaries are interpolated zero crossings.
public struct TurnSegmenter: Sendable {
    private let cfg: FusionConfig
    private var lastT: Double?
    private var lastPhi = 0.0
    private var zero: Double?
    private var start = 0.0
    private var sign = 0
    private var candidate: (sign: Int, since: Double, boundary: Double)?
    /// Time of the most recent confirmed edge change.
    public private(set) var lastEdgeChange: Double?

    public init(config: FusionConfig = FusionConfig()) { cfg = config }

    /// Forgets the open turn. Called for angles that are no skiing and when the clock jumps back.
    public mutating func reset() {
        lastT = nil; lastPhi = 0; zero = nil; sign = 0; candidate = nil
    }

    public mutating func push(t: Double, phi: Double) -> TurnSpan? {
        // Passing from +179 to -179 is not a way through neutral, and no edge change happens lying down.
        guard phi.isFinite, abs(phi) <= cfg.maxRoll else { reset(); return nil }
        if let lt = lastT, t <= lt { reset() }
        if let lt = lastT, (lastPhi <= 0 && phi > 0) || (lastPhi >= 0 && phi < 0) {
            zero = lt + (t - lt) * abs(lastPhi) / (abs(lastPhi) + abs(phi))
        }
        lastT = t
        lastPhi = phi
        let s = phi > cfg.hysteresis ? 1 : phi < -cfg.hysteresis ? -1 : 0
        guard s != 0, s != sign else { candidate = nil; return nil }
        if candidate?.sign != s { candidate = (s, t, zero ?? t) }
        // A single knock must not cut a turn in two. The boundary stays the crossing itself.
        guard let c = candidate, t - c.since >= cfg.edgeDwell else { return nil }
        candidate = nil
        let boundary = c.boundary
        let turn = close(boundary)
        sign = s
        start = boundary
        lastEdgeChange = boundary
        return turn
    }

    public mutating func finish() -> TurnSpan? {
        guard let t = lastT else { return nil }
        let turn = close(t)
        reset()
        return turn
    }

    private func close(_ end: Double) -> TurnSpan? {
        guard sign != 0, (cfg.minTurn...cfg.maxTurn).contains(end - start) else { return nil }
        return TurnSpan(start: start, end: end, sign: sign)
    }
}

public struct TurnMetrics: Codable, Equatable, Sendable {
    public var start = 0.0
    public var duration = 0.0
    public var isRight = true
    public var maxEdge = 0.0            // outside ski, deg
    public var edgeReversal: Double?  // extra travel beyond a single rise and fall, degrees
    public var maxEdgeInside = 0.0
    public var edgeDifference = 0.0     // outside minus inside at the apex, deg
    public var timeTo80 = 0.0
    public var earlyEdging = 0.0
    public var edgeSimilarity = 0.0
    public var parallelism = 0.0
    public var rollRate = 0.0           // deg/s
    public var aFrame = false
    public var gPeak = 1.0
    public var gIntegral = 0.0          // g * s
    public var lean = 0.0               // mean pitch offset in the steering phase, deg
    public var backseat = false
    public var forwardMove = false
    public var speed = 0.0              // m/s, 0 or negative if unknown, see `knownSpeed`
    /// Largest estimated inclination of the body, only with the phone in the pocket. Then all edge values are 0.
    public var inclination: Double?
    public var prediction: SwingPrediction?
    public var quality: TurnQuality?
    public var syncRMS: Double?
    public var syncMS: Int?
    public var rotationDPS: Double?
    public var reliable: Bool?
    public var pitchScatter: Double?
    public var outsideLoadShare: Double?
    public var separationChange: Double?
    public var consistency: Double?
    public var transitionMS: Int?
    public var engagementMS: Int?  // relative to estimated fall line
    public var lateralJerk: Double?
    public var wedge: Bool?
    public var drift: Bool?
    /// Both boots on their inside edges at both edge changes, see `isClearAFrame`. nil in older turns.
    public var apartAtChange: Bool?
    /// Only for display, nil for turns saved before it existed, for rejected ones and with little edge.
    public var edgingSmoothness: EdgingSmoothness?
    /// See `TurnShape`. Only for display, nil like `edgingSmoothness`.
    public var heldEdge: Double?        // %
    public var bootTurn: Double?        // deg
    public init() {}
    public var end: Double { start + duration }
    /// An A-frame that cannot as well be a snowplough. Only this may be called one: "both skis on the same edge" would take the brake
    /// from somebody who skis in a wedge. The score uses `aFrame`, because both cost the same.
    public var isClearAFrame: Bool { aFrame && wedge != true && apartAtChange != true }
    /// Everything that is only shown and goes with the rating of the turn.
    mutating func withdrawEstimates() { edgingSmoothness = nil; heldEdge = nil; bootTurn = nil; apartAtChange = nil }
}

public enum TurnAnalyzer {
    /// `samples` must also contain 0.3 s before the turn start.
    public static func analyze(_ samples: [PairedSample], span: TurnSpan,
                               config cfg: FusionConfig = FusionConfig()) -> TurnMetrics? {
        let T = span.end - span.start
        guard let i0 = samples.firstIndex(where: { $0.t >= span.start }),
              let i1 = samples.lastIndex(where: { $0.t <= span.end }), i1 - i0 > 10 else { return nil }
        let s = Array(samples[i0...i1])
        let right = span.sign > 0
        // Signed towards the turn: in a snowplough the inside ski stands on the opposite edge, which is no similar edge.
        let toward = Double(span.sign)
        let outside: [Double] = s.map { toward * ((right ? $0.left.roll : $0.right.roll) - $0.beta) }
        let inside: [Double] = s.map { toward * ((right ? $0.right.roll : $0.left.roll) - $0.beta) }
        let rel: [Double] = s.map { $0.t - span.start }

        var m = TurnMetrics()
        m.start = span.start
        m.duration = T
        m.isRight = right
        let top = outside.max() ?? 0
        m.maxEdge = max(0, top)
        m.maxEdgeInside = max(0, inside.max() ?? 0)
        var travel = 0.0
        for i in 1..<outside.count { travel += abs(outside[i] - outside[i-1]) }
        let smoothTravel = 2 * top - outside[0] - outside[outside.count-1]
        m.edgeReversal = max(0, travel - smoothTravel)
        let tilt = s.map { toward * (right ? $0.left.roll : $0.right.roll) }
        m.edgingSmoothness = EdgingSmoothness.evaluate(tilt)
        m.heldEdge = TurnShape.heldEdge(tilt, at: rel.map { $0 / T })
        m.bootTurn = TurnShape.bootTurn(s)
        let apex = outside.firstIndex(of: top) ?? 0
        m.edgeDifference = outside[apex] - inside[apex]

        m.timeTo80 = rel[outside.firstIndex { $0 >= 0.8 * m.maxEdge } ?? 0]
        m.earlyEdging = 100 * clamp(1 - (m.timeTo80 / T - 0.15) / 0.5)

        var diffSum = 0.0, diffCount = 0.0
        var yawDiff = 0.0, yawSum = 0.0, rollDiff = 0.0, maxRoll = 0.0
        var leanSum = 0.0, leanCount = 0.0, aFrameCount = 0
        for i in s.indices {
            let p = s[i]
            if rel[i] >= 0.1 * T && rel[i] <= 0.9 * T {
                diffSum += abs(outside[i] - inside[i])
                diffCount += 1
            }
            yawDiff += abs(p.left.yawRate - p.right.yawRate)
            yawSum += (abs(p.left.yawRate) + abs(p.right.yawRate)) / 2
            rollDiff += abs(p.left.roll - p.right.roll)
            maxRoll = max(maxRoll, abs(p.meanRoll))
            if outside[i] - inside[i] > cfg.aFrameDiff { aFrameCount += 1 }
            if rel[i] >= 0.2 * T && rel[i] <= 0.8 * T {
                leanSum += (p.left.pitch + p.right.pitch) / 2 - (cfg.compensatePitchForSlope ? p.slopePitch : 0)
                leanCount += 1
            }
            m.gPeak = i == 0 ? p.g : max(m.gPeak, p.g)
        }
        m.rotationDPS = yawSum / Double(s.count)
        let squared = s.map { pow($0.left.roll - $0.right.roll, 2) }
        m.syncRMS = sqrt(squared.reduce(0,+) / Double(s.count))
        func crossing(_ key: KeyPath<PairedSample,BodySample>) -> Double? {
            let sign = Double(span.sign)
            let near = samples.filter { abs($0.t - span.start) < 0.35 }
            return zip(near, near.dropFirst()).compactMap { a,b -> Double? in
                let x = sign * (a[keyPath:key].roll - a.beta)
                let y = sign * (b[keyPath:key].roll - b.beta)
                guard x <= 0, y > 0 else { return nil }
                return a.t - x * (b.t-a.t)/(y-x)
            }.min { abs($0-span.start) < abs($1-span.start) }
        }
        if let l = crossing(\.left), let r = crossing(\.right) {
            m.syncMS = Int((abs(l-r)*1000).rounded())
        }
        m.edgeSimilarity = 100 * clamp(1 - diffSum / max(diffCount, 1) / max(m.maxEdge, 1e-9))
        let pYaw = 100 * clamp(1 - yawDiff / (yawSum + 1e-9))
        let pRoll = 100 * clamp(1 - rollDiff / Double(s.count) / max(maxRoll, 15))
        m.parallelism = 0.6 * pYaw + 0.4 * pRoll
        m.aFrame = Double(aFrameCount) >= cfg.aFrameShare * Double(s.count) && m.maxEdge > cfg.aFrameMinEdge
        m.lean = leanSum / max(leanCount, 1)
        m.backseat = m.lean < cfg.backseatAngle

        for i in 1..<(samples.count - 1) where abs(samples[i].t - span.start) <= 0.3 {
            let dt = samples[i + 1].t - samples[i - 1].t
            if dt > 0 { m.rollRate = max(m.rollRate, abs(samples[i + 1].meanRoll - samples[i - 1].meanRoll) / dt) }
        }

        var impulse = 0.0
        for i in 1..<s.count {
            let dt = s[i].t - s[i - 1].t
            m.gIntegral += s[i].g * dt
            if rel[i] >= 0.1 && rel[i] <= 0.3 { impulse += (s[i].left.linX + s[i].right.linX) / 2 * dt }
        }
        m.forwardMove = impulse < cfg.forwardImpulse
        let direction = Double(span.sign)
        if let before = samples[..<i0].last(where: { ($0.meanRoll - $0.beta) * direction <= -10 }),
           let after = s.first(where: { ($0.meanRoll - $0.beta) * direction >= 10 }),
           after.t - before.t <= 1.5 {
            m.transitionMS = Int(((after.t - before.t) * 1000).rounded())
        }
        m.quality = TurnQuality.evaluate(&m, s, apex: apex, config: cfg)
        return m
    }
}

public extension TurnMetrics {
    /// Time interpolation for a pin at mid-turn. No extrapolation across GPS gaps.
    func position(on points: [TrackPoint]) -> (Double,Double)? {
        let t = start + duration/2
        var lo = 0, hi = points.count
        while lo < hi {
            let mid = (lo+hi)/2
            if points[mid].t < t { lo = mid+1 } else { hi = mid }
        }
        guard lo < points.count else { return nil }
        let b = points[lo]
        if b.t == t { return (b.lat,b.lon) }
        guard lo > 0 else { return nil }
        let a = points[lo-1]
        guard b.t-a.t <= 3, b.t>a.t else { return nil }
        let f = (t-a.t)/(b.t-a.t)
        return (a.lat+f*(b.lat-a.lat),a.lon+f*(b.lon-a.lon))
    }
}
