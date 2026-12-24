import Foundation
import MosFusion

/// Scores along the video. Turns without a reliable score leave a gap, nothing is drawn across it.
public struct ScoreLine {
    public struct Point: Identifiable, Equatable, Sendable {
        public let id: Int             // turn in the run
        public let time: Double        // seconds in the video, middle of the turn
        public let score: Int
    }
    public struct Mark: Identifiable, Equatable, Sendable {
        public let id: Int
        public let time: Double
        let start: Double, end: Double
    }
    /// Lines without a gap inside.
    public private(set) var parts: [[Point]] = []
    public private(set) var marks: [Mark] = []
    public let low: Int
    public let high: Int
    /// Usual length of a turn, s. It sets the scale of the drawing.
    public let step: Double
    private let uncertainty: Double

    /// Longest time between two turns that still counts as one line, s.
    private static let pause = 2.0

    /// Only turns inside the confirmed part of the video are drawn. Without a match there is nothing.
    public init(turns: [TurnMetrics], rated: Bool, sync: VideoSync?) {
        uncertainty = sync?.uncertainty ?? .infinity
        var last: TurnMetrics?
        for (i, turn) in turns.enumerated() {
            guard let sync, sync.covers(track: turn.start, to: turn.end) else { last = nil; continue }
            let middle = sync.videoTime((turn.start + turn.end) / 2)
            marks.append(Mark(id: i, time: middle, start: sync.videoTime(turn.start), end: sync.videoTime(turn.end)))
            guard rated, turn.reliable == true, let score = turn.quality?.iq else { last = nil; continue }
            let point = Point(id: i, time: middle, score: score)
            if let last, turn.start - last.end <= Self.pause { parts[parts.count - 1].append(point) } else { parts.append([point]) }
            last = turn
        }
        let scores = parts.joined().map(\.score)
        low = min(80, (scores.min() ?? 80) / 20 * 20)
        high = max(160, ((scores.max() ?? 160) + 19) / 20 * 20)
        let lengths = turns.map { $0.end - $0.start }.filter { $0 > 0 }.sorted()
        step = lengths.isEmpty ? 1.5 : lengths[lengths.count / 2]
    }

    public var isEmpty: Bool { parts.isEmpty }

    /// The turn on screen at this moment, nil if the match is not sure enough to tell it from its neighbour.
    public func turn(at t: Double) -> Int? {
        guard uncertainty.isFinite, uncertainty >= 0 else { return nil }
        return marks.first { $0.start <= t - uncertainty && $0.end >= t + uncertainty }?.id
    }

    /// Score of that turn.
    public func score(at t: Double) -> Int? {
        guard let id = turn(at: t) else { return nil }
        return parts.joined().first { $0.id == id }?.score
    }

    /// Height of the line at this moment, nil inside a gap. It runs between the scores of two turns and is none of them.
    public func value(at t: Double) -> Double? {
        for part in parts {
            guard let first = part.first, let end = part.last, t >= first.time, t <= end.time else { continue }
            guard let next = part.firstIndex(where: { $0.time >= t }), next > 0 else { return Double(first.score) }
            let a = part[next - 1], b = part[next]
            guard b.time > a.time else { return Double(b.score) }
            return Double(a.score) + Double(b.score - a.score) * (t - a.time) / (b.time - a.time)
        }
        return nil
    }

    /// The scored turn closest to a moment, at most one turn away.
    public func point(near t: Double) -> Point? {
        guard let best = parts.joined().min(by: { abs($0.time - t) < abs($1.time - t) }), abs(best.time - t) <= step else { return nil }
        return best
    }

    /// The score of the turn that runs at each of these moments of the track, for the values burned into a video.
    /// `times` and `turns` are in order of time. nil between turns and for a turn without a reliable measurement.
    public static func turnScores(at times: [Double], turns: [TurnMetrics]) -> [Int?] {
        var i = 0
        return times.map { t in
            while i < turns.count && turns[i].end < t { i += 1 }
            guard i < turns.count, turns[i].start <= t else { return nil }
            return turns[i].reliable == false ? nil : turns[i].quality?.iq
        }
    }
}
