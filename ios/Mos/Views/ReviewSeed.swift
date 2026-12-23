#if DEBUG
import Foundation
import MosFusion
import MosStore
import SwiftData

/// Made-up ski days for the simulator pictures. Not part of release builds, so no measured value can come from here.
@MainActor enum ReviewSeed {
    private struct Style {
        var kind: SwingKind; var turns: Int; var duration: Double; var edge: Double; var speed: Double
        var surface = Surface.grip; var grade = 17.0; var chopped = false; var score = 72.0
    }
    private static let carve = Style(kind: .gs, turns: 14, duration: 2.5, edge: 52, speed: 17, score: 80)
    private static let medium = Style(kind: .medium, turns: 12, duration: 1.9, edge: 41, speed: 13, score: 74)
    private static let short = Style(kind: .short, turns: 16, duration: 1.1, edge: 36, speed: 9, surface: .hard, grade: 22, score: 70)
    private static let bumps = Style(kind: .short, turns: 12, duration: 1.2, edge: 27, speed: 6, surface: .soft, grade: 23, chopped: true, score: 61)

    static func fill(_ store: MosStore) {
        guard ((try? store.context.fetchCount(FetchDescriptor<Run>())) ?? 0) == 0 else { return }
        let today = Calendar.current.startOfDay(for: Date())
        let days: [(ago: Int, runs: [[Style]])] = [
            (24, [[medium], [short]]),
            (17, [[medium, carve], [bumps]]),
            (9, [[carve], [short, medium], [medium]]),
            (2, [[medium, carve], [short, bumps], [carve, short, medium]]),
        ]
        var random = SplitMix(state: 7)
        for (n, day) in days.enumerated() {
            let morning = today.addingTimeInterval(Double(-day.ago) * 86_400 + 9.4 * 3600)
            let session = store.beginSession(at: morning)
            var clock = 0.0
            for (i, styles) in day.runs.enumerated() {
                let run = make(styles, start: clock, line: i, form: Double(n) * 2.5, random: &random)
                add(run, i + 1, morning, session, store)
                clock = run.summary.end + 780
            }
            if n == 1 {
                var broken = make([medium], start: clock, line: 2, form: 0, random: &random)
                let height = (broken.summary.descent, broken.summary.distance, broken.summary.topSpeed)
                let span = (broken.summary.start, broken.summary.end)
                broken.summary = RunSummary()
                (broken.summary.descent, broken.summary.distance, broken.summary.topSpeed) = height
                (broken.summary.start, broken.summary.end) = span
                broken.summary.hasGap = true
                broken.turns = []
                add(broken, 3, morning, session, store)
                clock = span.1 + 780
            }
            if n == 2 {
                add(pocket(make([medium], start: clock, line: 1, form: 0, random: &random)), 4, morning, session, store)
                clock += 1000
            }
            store.finish(session, at: morning.addingTimeInterval(clock))
        }
    }

    private static func add(_ f: FinishedRun, _ number: Int, _ day: Date, _ session: Session, _ store: MosStore) {
        store.add(f, number: number, start: day.addingTimeInterval(f.summary.start), end: day.addingTimeInterval(f.summary.end), to: session)
    }

    private static func pocket(_ f: FinishedRun) -> FinishedRun {
        var out = f
        var phone = PhoneSummary()
        phone.inclination = 28; phone.maxInclination = 41; phone.leftSeconds = 1.9; phone.rightSeconds = 2.0; phone.rhythm = 81
        out.summary.phone = phone
        out.summary.quality = nil; out.summary.msi = nil; out.summary.moIQ = nil
        out.summary.medianEdge = 0; out.summary.maxEdge = 0
        out.turns = f.turns.map { t in
            var m = TurnMetrics()
            m.start = t.start; m.duration = t.duration; m.isRight = t.isRight; m.speed = t.speed; m.inclination = 28
            return m
        }
        out.track = f.track.map { p in var q = p; q.edgeLeft = 0; q.edgeRight = 0; return q }
        return out
    }

    private static func make(_ styles: [Style], start: Double, line: Int, form: Double, random: inout SplitMix) -> FinishedRun {
        var turns: [TurnMetrics] = []
        var track: [TrackPoint] = []
        var t = start, right = true
        // slopes near Hochbrixen, drawn by hand
        var north = 0.0, east = 0.0, altitude = 1580.0 - Double(line) * 40, distance = 0.0, top = 0.0
        let bearing = 0.5 + Double(line) * 0.55
        for style in styles {
            for i in 0..<style.turns {
                let wave = sin(Double(i) * 0.9)
                let duration = style.duration * (1 + 0.07 * wave + random.next(0.04))
                let edge = style.edge + form + 4 * wave + random.next(3)
                let speed = style.speed * (0.92 + 0.1 * Double(i) / Double(style.turns) + random.next(0.03))
                var m = TurnMetrics()
                m.start = t; m.duration = duration; m.isRight = right
                m.maxEdge = edge; m.maxEdgeInside = edge - 5 + random.next(3); m.edgeDifference = m.maxEdge - m.maxEdgeInside
                m.edgeReversal = 5 + random.next(3)
                m.timeTo80 = duration * 0.38; m.earlyEdging = 100 * min(1, max(0, 1 - (0.38 - 0.15) / 0.5)) + random.next(8)
                m.edgeSimilarity = 84 + random.next(8); m.parallelism = 86 + random.next(8)
                m.rollRate = 2 * edge / duration
                m.gPeak = 1.15 + pow(speed / 17, 2) * 0.75 + random.next(0.08); m.gIntegral = m.gPeak * duration * 0.8
                m.lean = 1 + random.next(1.5); m.forwardMove = i % 3 != 0; m.speed = speed
                m.pitchScatter = 2.4 + random.next(0.8); m.outsideLoadShare = 63 + random.next(7)
                m.transitionMS = Int(260 + random.next(60)); m.engagementMS = Int(-120 + random.next(60))
                m.lateralJerk = 14 + random.next(4); m.rotationDPS = 62 + random.next(12)
                m.syncRMS = 3 + random.next(1); m.syncMS = 18
                m.wedge = false; m.drift = false
                m.reliable = i != style.turns - 1
                m.prediction = prediction(style, grade: style.grade + random.next(2))
                let base = style.score + form + 5 * wave
                m.quality = quality(balance: base + random.next(5), edging: base - 6 + random.next(6), rotary: base + 4 + random.next(5), rhythm: base + 2 + random.next(6))
                turns.append(m)
                let steps = max(1, Int(duration * 10))
                for k in 0..<steps {
                    let phase = Double(k) / Double(steps)
                    let bend = sin(phase * .pi) * (right ? 1.0 : -1.0)
                    let heading = bearing + cos(phase * .pi) * (right ? -0.75 : 0.75)
                    north -= cos(heading) * speed * 0.1; east += sin(heading) * speed * 0.1
                    altitude -= speed * 0.1 * sin(style.grade * .pi / 180) * 0.8
                    distance += speed * 0.1; top = max(top, speed)
                    track.append(TrackPoint(t: t + phase * duration, lat: 47.4735 + north / 111_320, lon: 12.2255 + east / 75_250, speed: speed, alt: altitude,
                                            edgeLeft: bend * (right ? edge : m.maxEdgeInside), edgeRight: bend * (right ? m.maxEdgeInside : edge),
                                            g: 1 + abs(bend) * (m.gPeak - 1)))
                }
                t += duration
                right.toggle()
            }
            t += 6 // short stop between two styles
        }
        var s = RunSummary(turns: turns)
        s.start = start; s.end = t
        s.topSpeed = top; s.distance = distance; s.descent = (track.first?.alt ?? 0) - altitude
        return FinishedRun(summary: s, turns: turns, jumps: [], track: track)
    }

    // Both types have no public initialiser, their stored form is JSON.
    private static func prediction(_ style: Style, grade: Double) -> SwingPrediction? {
        let row: [String: Any] = ["kind": style.kind.rawValue, "confidence": 82, "surface": style.surface.rawValue, "surfaceConfidence": 74,
                                  "grade": grade, "highBand": 0.2, "chopped": style.chopped]
        return (try? JSONSerialization.data(withJSONObject: row)).flatMap { try? JSONDecoder().decode(SwingPrediction.self, from: $0) }
    }
    private static func quality(balance: Double, edging: Double, rotary: Double, rhythm: Double) -> TurnQuality? {
        let values = ["balance": balance, "edging": edging, "rotary": rotary, "rhythm": rhythm].mapValues { min(100, max(0, $0)) }
        return (try? JSONEncoder().encode(values)).flatMap { try? JSONDecoder().decode(TurnQuality.self, from: $0) }
    }

    /// Same values on every launch, so that pictures can be compared.
    private struct SplitMix {
        var state: UInt64
        mutating func next(_ range: Double) -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return (Double((z ^ (z >> 31)) >> 11) / Double(1 << 53) * 2 - 1) * range
        }
    }
}
#endif
