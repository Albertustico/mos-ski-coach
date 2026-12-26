import Foundation

/// Local training model. IMUs estimate motion, not contact pressure or slip angle.
public struct TurnQuality: Codable, Equatable, Sendable {
    public var balance, edging, rotary, rhythm: Double
    /// false: neither turns to compare with nor the time of the edge change was known, so `rhythm` is only a neutral 50 and no measurement.
    /// nil in everything else and in older runs.
    public var rhythmKnown: Bool?
    /// With the standard weights, whatever the style. The Alto:IQ of a run is `AltoScore.value`.
    public var iq: Int { ScoreContract.standard.value(self) }

    /// Every part lies where the calculation can put it.
    var isPossible: Bool { [balance, edging, rotary, rhythm].allSatisfy { (0...100.5).contains($0) } }

    /// `previous`: the turns it may be compared with, see `AltoScore.row`. Only for the turn itself, a run is timed by `window`.
    mutating func time(_ m: TurnMetrics, previous: some Collection<TurnMetrics>) {
        rhythm = Self.rhythm(m, reference: median(previous.map(\.duration)))
        rhythmKnown = previous.isEmpty && m.transitionMS == nil ? false : nil
    }
    /// 60 parts for a turn as long as the others, 40 for the time of the edge change. What is unknown leaves its place to the other one.
    private static func rhythm(_ m: TurnMetrics, reference: Double) -> Double {
        let cadence: Double? = reference > 0 ? clamp(1 - abs(m.duration/reference - 1)/0.5) : nil
        let change = m.transitionMS.map { clamp((550 - Double($0))/400) }
        switch (cadence, change) {
        case let (a?, b?): return 60*a + 40*b
        case let (a?, nil): return 100*a
        case let (nil, b?): return 100*b
        default: return 50 // no previous turn or observed crossing yet
        }
    }

    /// The four parts of turns that belong together. Their evenness is measured among themselves. The turns before them do not count,
    /// so that a stop, a second recording or a lost turn cannot make the same turns look better.
    static func window(_ turns: ArraySlice<TurnMetrics>) -> TurnQuality? {
        let known = turns.compactMap(\.quality)
        guard known.count == turns.count, var all = average(known) else { return nil }
        let reference = median(turns.map(\.duration))
        all.rhythm = mean(turns.map { rhythm($0, reference: reference) })
        all.rhythmKnown = nil
        return all
    }

    /// Edging and rotary are harder to keep clean on ice, soft and uneven snow. The steepness of the slope never counts,
    /// because nobody should look for a steeper slope to get a better score.
    mutating func allow(for prediction: SwingPrediction?) {
        guard let p = prediction, let snow = p.snow, p.chopped == true || snow == .ice || snow == .soft else { return }
        edging += (100 - edging) * 0.08
        rotary += (100 - rotary) * 0.08
    }

    static func evaluate(_ m: inout TurnMetrics, _ rows: [PairedSample], apex: Int,
                         config: FusionConfig) -> TurnQuality {
        let apexTime = rows[apex].t
        var mid = [Double](), exit = [Double](), longitudinal = [Double]()
        var lateral = 0.0, sumSquared = 0.0, elapsed = 0.0
        var heading = 0.0, spread = 0.0, earlyLoad = 0.0, earlyAngle = 0.0
        // Interpolate the cross-slope sign change when available. With no
        // terrain fix, use half of the integrated steering arc as a proxy.
        var arc = [0.0], crossing: Double?
        for i in 1..<rows.count {
            let a = rows[i-1], b = rows[i]
            let dt = b.t-a.t
            arc.append(arc[i-1] + abs(b.left.yawRate+b.right.yawRate)*0.5*dt)
            if a.beta*b.beta < 0 && crossing == nil {
                crossing = a.t + dt*abs(a.beta)/(abs(a.beta)+abs(b.beta))
            }
        }
        let total = arc.last ?? 0
        let half = total > 3 ? arc.firstIndex { $0 >= total/2 } : nil
        let fall = crossing ?? half.map { rows[$0].t } ?? (m.start + m.duration/2)
        var engagement: Double?
        let sway = Self.unrest(rows, m)
        for (i,p) in rows.enumerated() {
            let phase = (p.t - m.start) / m.duration
            let pitch = (p.left.pitch + p.right.pitch)/2 - (config.compensatePitchForSlope ? p.slopePitch : 0)
            if abs(p.t - apexTime) <= 0.1*m.duration {
                mid.append(pitch)
                longitudinal.append((p.left.linX + p.right.linX)/2)
            }
            if phase >= 0.8 { exit.append(pitch) }
            let edge = m.isRight ? p.edgeLeft : p.edgeRight
            if engagement == nil && edge >= max(10, m.maxEdge*0.55) && p.g >= 1.08 {
                engagement = p.t
                m.engagementMS = Int(((p.t-fall)*1000).rounded())
            }
            if p.t <= fall {
                earlyLoad = max(earlyLoad, p.g - 1)
                earlyAngle = max(earlyAngle, m.isRight ? p.edgeLeft : p.edgeRight)
            }
            let y = sway[i]
            if i == 0 { lateral = y; continue }
            let dt = p.t - rows[i-1].t
            guard dt > 0 else { continue }
            heading += (p.left.yawRate - p.right.yawRate)*dt
            spread = max(spread, abs(heading))
            let jerk = (y-lateral)/(0.055+dt)
            lateral += jerk*dt
            if phase > 0.15 && phase < 0.85 {
                sumSquared += jerk*jerk*dt
                elapsed += dt
            }
        }
        let pitches = rows.map { ($0.left.pitch + $0.right.pitch) / 2 }
        let avg = mean(pitches)
        m.pitchScatter = sqrt(mean(pitches.map { ($0-avg)*($0-avg) }))
        // Relative share of dynamic boot acceleration near the apex, never force.
        let apexRows = rows.filter { abs($0.t-apexTime) <= 0.1*m.duration }
        let l = apexRows.reduce(0.0) { $0 + max(0, $1.left.g-1) }
        let r = apexRows.reduce(0.0) { $0 + max(0, $1.right.g-1) }
        if l+r > 0.05*Double(apexRows.count) { m.outsideLoadShare = 100*(m.isRight ? l : r)/(l+r) }
        let jerk = sqrt(sumSquared/max(elapsed, 0.001))
        m.lateralJerk = jerk
        m.wedge = m.maxEdge < 30 && Self.standsOnInsideEdges(rows, m, by: config.aFrameDiff)
        if m.wedge == true { m.aFrame = false }     // the boots differ because of the snowplough, not because of the knees
        m.apartAtChange = Self.changesOnInsideEdges(rows, m, by: config.aFrameDiff)
        m.drift = jerk > 24 || spread > 12
        let center = mean(mid), tail = exit.isEmpty ? center : mean(exit)
        m.backseat = m.backseat || tail < config.backseatAngle
        let pitchError = max(0, abs(center-1)-3) + max(0, center-tail-2)
        let instability = max(0, abs(mean(longitudinal))-1)
        let balance = clamp(100 - 5*pitchError - 6*instability - (m.backseat ? 24 : 0), 0, 100)
        let build = clamp(earlyAngle/max(1,m.maxEdge)) * 20 + clamp(earlyLoad/0.55)*15
        let smooth = 15*clamp(1 - (m.edgeReversal ?? 0)/25)
        let timing = engagement.map { clamp(0.7 + (fall-$0)/m.duration) } ?? 0
        let edging = build + smooth + 0.15*m.earlyEdging + 10*timing + 25*clamp(m.maxEdge/50)
        let steering = 0.45*m.parallelism + 0.25*m.edgeSimilarity + 30*clamp(1-jerk/45)
        let penalty = (m.aFrame ? 15.0 : 0) + min(25,spread) + (m.wedge == true ? 15 : 0)
        var q = TurnQuality(balance: balance, edging: clamp(edging,0,100),
                            rotary: clamp(steering-penalty,0,100), rhythm: 50)
        q.time(m, previous: [])
        return q
    }

    /// A snowplough as far as the boots show it: for most of the turn both stand on their inside edges, so the inside one is tipped away
    /// from the turn. That the boots turn at a different rate is no sign of it, because in a steady snowplough they do not.
    /// How far the skis point towards each other is not known: there is no compass, and no sensor sits on a ski.
    private static func standsOnInsideEdges(_ rows: [PairedSample], _ m: TurnMetrics, by least: Double) -> Bool {
        let toward = m.isRight ? 1.0 : -1.0
        let middle = rows.filter { (0.1...0.9).contains(($0.t - m.start)/m.duration) }
        let apart = middle.filter {
            let outside = toward*((m.isRight ? $0.left : $0.right).roll - $0.beta), inside = toward*((m.isRight ? $0.right : $0.left).roll - $0.beta)
            return outside > 0 && inside < 0 && outside - inside > least
        }
        return 2*apart.count > middle.count
    }

    /// Both boots tipped to the inside at both ends of the turn, where knees that fall in do not show yet. In a snowplough with more edge
    /// the inside boot comes over in between, which looks like an A-frame. A small error of the mounting looks the same, so this names nothing.
    private static func changesOnInsideEdges(_ rows: [PairedSample], _ m: TurnMetrics, by least: Double) -> Bool {
        [0.0...0.1, 0.9...1.0].allSatisfy { end in
            let part = rows.filter { end.contains(($0.t - m.start)/m.duration) }
            guard !part.isEmpty else { return false }
            let left = mean(part.map(\.left.roll)), right = mean(part.map(\.right.roll))
            return left > 0 && right < 0 && left - right > least
        }
    }

    /// Acceleration to the side without the part that belongs to the turn itself, m/s^2. The load to the inside grows and fades in every
    /// turn, the faster the shorter it is, so without this a short turn would always look less steady than a long one.
    private static func unrest(_ rows: [PairedSample], _ m: TurnMetrics) -> [Double] {
        var y = rows.map { ($0.left.linY + $0.right.linY)/2 }
        for k in 0...4 {
            let wave = rows.map { cos(Double(k) * .pi * ($0.t - m.start)/m.duration) }
            let share = zip(y, wave).reduce(0.0) { $0 + $1.0*$1.1 } / wave.reduce(0.0) { $0 + $1*$1 }
            for i in y.indices { y[i] -= share*wave[i] }
        }
        return y
    }

    public static func average(_ values: [TurnQuality]) -> TurnQuality? {
        guard !values.isEmpty else { return nil }
        let timed = values.filter { $0.rhythmKnown != false }
        return TurnQuality(balance: mean(values.map(\.balance)), edging: mean(values.map(\.edging)),
                           rotary: mean(values.map(\.rotary)), rhythm: timed.isEmpty ? 50 : mean(timed.map(\.rhythm)),
                           rhythmKnown: timed.isEmpty ? false : nil)
    }
}
