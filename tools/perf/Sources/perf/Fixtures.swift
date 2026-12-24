import Foundation
import MosFusion

/// The same numbers on every computer and in every version. All data is made up.
struct Noise {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ z >> 30) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ z >> 27) &* 0x94D0_49BB_1331_11EB
        return z ^ z >> 31
    }
    /// -1...1
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) * 2 - 1 }
}

enum Fixture {
    static let turnLength = 1.8
    /// The type has no public initialiser.
    private static let blank = try! JSONDecoder().decode(TurnQuality.self, from: Data(#"{"balance":0,"edging":0,"rotary":0,"rhythm":0}"#.utf8))

    /// A descent with both boots: 10 rows per second, one position per second.
    static func track(run: Int, seconds: Int) -> [TrackPoint] {
        var n = Noise(UInt64(run + 1))
        let begin: Double = 1000 + Double(run) * 1100
        var fix = (t: begin, lat: 47.49, lon: 12.19, speed: 11.0)
        var out: [TrackPoint] = []
        for i in 0..<seconds * 10 {
            let s = Double(i) / 10, t = begin + s
            if i % 10 == 0 {
                let swing = sin(.pi * s / turnLength)
                fix.t = t
                fix.lat = 47.49 - s * 8e-5 + n.unit() * 1e-6
                fix.lon = 12.19 + 6e-5 * swing + Double(run % 7) * 1e-3
                fix.speed = 11 + 3 * sin(s / 40) + n.unit() * 0.3
            }
            let phase: Double = .pi * s / turnLength
            let edge: Double = 42 * sin(phase), heading: Double = 35 * cos(phase)
            func pose(_ shift: Double) -> BootPose {
                let roll = edge + shift + n.unit(), pitch = 4 + n.unit(), turned = heading + shift + n.unit()
                return BootPose(roll: roll, pitch: pitch, heading: turned, quality: i % 97 == 0 ? .filled : .measured)
            }
            let left = pose(0), right = pose(2)
            let boots = BootPoses(left: left, right: right, crossSlope: 1.5)
            var p = TrackPoint(t: t, lat: fix.lat, lon: fix.lon, speed: fix.speed, alt: 1900 - s * 1.6, edgeLeft: 0, edgeRight: 0, g: 0)
            p.edgeLeft = abs(left.roll - 1.5); p.edgeRight = abs(right.roll - 1.5)
            p.g = 1.2 + 0.4 * abs(sin(phase))
            p.fixTime = fix.t; p.accuracy = 4 + n.unit(); p.boots = boots
            out.append(p)
        }
        return out
    }

    static func turns(run: Int, seconds: Int) -> [TurnMetrics] {
        var n = Noise(UInt64(run + 1) &* 7919)
        let begin: Double = 1000 + Double(run) * 1100
        var out: [TurnMetrics] = []
        for i in 0..<Int(Double(seconds) / turnLength) {
            var m = TurnMetrics()
            m.start = begin + Double(i) * turnLength
            m.duration = turnLength
            m.isRight = i % 2 == 0
            m.maxEdge = 42 + 4 * n.unit(); m.maxEdgeInside = 38 + 4 * n.unit(); m.edgeDifference = m.maxEdge - m.maxEdgeInside
            m.edgeReversal = 2 + n.unit(); m.timeTo80 = 0.5 + 0.1 * n.unit(); m.earlyEdging = 60 + 10 * n.unit()
            m.edgeSimilarity = 85 + 5 * n.unit(); m.parallelism = 90 + 5 * n.unit(); m.rollRate = 90 + 20 * n.unit()
            m.gPeak = 1.6 + 0.2 * n.unit(); m.gIntegral = 2 + 0.2 * n.unit(); m.lean = 2 * n.unit(); m.speed = 11 + 2 * n.unit()
            let parts = [60.0, 65, 62, 70].map { $0 + 20 * n.unit() }
            var q = blank
            q.balance = parts[0]; q.edging = parts[1]; q.rotary = parts[2]; q.rhythm = parts[3]
            m.quality = q
            m.reliable = i % 31 != 0
            m.syncMS = 12; m.syncRMS = 4 + n.unit(); m.rotationDPS = 30 + 5 * n.unit(); m.transitionMS = 280; m.engagementMS = 120
            m.consistency = 80 + 10 * n.unit(); m.outsideLoadShare = 0.6; m.pitchScatter = 2 + 0.5 * n.unit(); m.lateralJerk = 3 + n.unit()
            m.wedge = false; m.drift = false
            out.append(m)
        }
        return out
    }

    static func summary(_ turns: [TurnMetrics], seconds: Int) -> RunSummary {
        var s = RunSummary(turns: turns)
        s.start = turns.first?.start ?? 0; s.end = s.start + Double(seconds)
        s.topSpeed = 15.2; s.distance = 5100; s.descent = 760
        return s
    }

    static func run(_ i: Int, seconds: Int) -> FinishedRun {
        let turns = turns(run: i, seconds: seconds)
        return FinishedRun(summary: summary(turns, seconds: seconds), turns: turns, jumps: [], track: track(run: i, seconds: seconds))
    }
}

/// FNV-1a over the exact bits of everything that was calculated. Two versions with the same results have the same sum.
struct Sum {
    private(set) var value: UInt64 = 0xCBF2_9CE4_8422_2325
    mutating func add(_ v: UInt64) { for i in 0..<8 { value = (value ^ (v >> UInt64(8 * i) & 0xFF)) &* 0x100_0000_01B3 } }
    mutating func add(_ v: Double) { add(v.bitPattern) }
    mutating func add(_ v: Double?) { if let v { add(v) } else { add(UInt64(7)) } }
    mutating func add(_ v: Int) { add(UInt64(bitPattern: Int64(v))) }
    mutating func add(_ d: Data) { add(d.count); for b in d { value = (value ^ UInt64(b)) &* 0x100_0000_01B3 } }
    mutating func add(_ p: TrackPoint) {
        for v in [p.t, p.lat, p.lon, p.speed, p.alt, p.edgeLeft, p.edgeRight, p.g] { add(v) }
        add(p.fixTime); add(p.accuracy)
        for b in [p.boots?.left, p.boots?.right] { add(b?.roll); add(b?.pitch); add(b?.heading); add(b?.quality.rawValue.count ?? 0) }
        add(p.boots?.crossSlope)
    }
}
