import Foundation
import MosFusion

/// The times at which a video really shows its pictures. Phones record with a variable frame rate, so picture 300 is
/// not at 300 / 30 s. Nothing here counts frames to get a time.
public struct FrameClock: Equatable, Sendable {
    public let times: [Double]          // seconds, strictly increasing
    public let duration: Double
    /// The times of the pictures could not be read and are an even grid instead. Good enough to watch, not to export values.
    public private(set) var estimated = false

    /// `times` may come in decoding order. nil without a usable picture.
    public init?(times raw: [Double], duration: Double) {
        guard duration.isFinite, duration > 0 else { return nil }
        var sorted: [Double] = []
        for t in raw.filter({ $0.isFinite && $0 >= 0 && $0 < duration }).sorted() where t - (sorted.last ?? -1) > 1e-6 { sorted.append(t) }
        guard !sorted.isEmpty else { return nil }
        times = sorted
        self.duration = duration
    }

    /// For files whose pictures cannot be listed: an even grid in time, still not a count of frames.
    public init?(gridFor duration: Double, step: Double = 1.0 / 30) {
        guard duration.isFinite, duration > 0, step > 0 else { return nil }
        self.init(times: (0..<max(Int((duration / step).rounded(.up)), 1)).map { Double($0) * step }, duration: duration)
        estimated = true
    }

    /// Picture on screen at this time.
    public func index(at t: Double) -> Int {
        var lo = 0, hi = times.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if times[mid] <= t + 1e-6 { lo = mid + 1 } else { hi = mid }
        }
        return max(lo - 1, 0)
    }

    /// A moment safely inside the display time of a picture. Seeking exactly to its first moment can show the one before.
    public func middle(of i: Int) -> Double {
        times[i] + ((i + 1 < times.count ? times[i + 1] : duration) - times[i]) / 2
    }

    /// Start of every picture as a share of the duration, plus 1 at the end: key times of a discrete animation.
    /// Each change sits halfway before its picture, so rounding cannot move it to the next one.
    public var keyTimes: [Double] {
        times.indices.map { $0 == 0 ? 0 : (times[$0 - 1] + times[$0]) / 2 / duration } + [1]
    }

    /// Merges equal neighbours, so that a long video does not need one image per picture.
    public func runs<T: Equatable>(_ values: [T]) -> (values: [T], keyTimes: [Double]) {
        let keys = keyTimes
        var out: [T] = [], at: [Double] = []
        for (i, v) in values.prefix(times.count).enumerated() where out.last != v { out.append(v); at.append(keys[i]) }
        return (out, at + [1])
    }
}

/// Which time of the track belongs to a time of the video, and how sure that is.
public struct VideoSync: Equatable, Sendable {
    /// A picture in which the skier visibly starts a certain turn.
    public struct Anchor: Equatable, Sendable, Identifiable {
        public let video: Double        // seconds in the video
        public let track: Double        // seconds on the clock of the track
        public var id: Double { video }
        public init(video: Double, track: Double) { self.video = video; self.track = track }
    }
    public enum Basis: Equatable, Sendable {
        case recordingTime                  // a suggestion from the file, unverified
        case sharedClock                    // the app filmed and measured with one clock
        case anchors(Int)                   // number of different usable anchors
    }
    public enum Failure: Error, Equatable { case contradiction(seconds: Double) }

    /// Assumption, not measured: an edge change can be placed in the video to about a fifth of a second.
    public static let anchorError = 0.2
    /// Assumption, not measured: while the app films, its values arrive every 0.1 s and cannot be placed better than that.
    public static let sharedClockError = 0.1
    /// The file stores the recording time in whole seconds.
    public static let recordingError = 1.0

    public let offset: Double           // track time = video time + offset
    public let uncertainty: Double      // seconds
    public let basis: Basis
    /// Where measured values may be shown, in video seconds and on the clock of the track. nil: nowhere yet.
    public let span: ClosedRange<Double>?
    public let trackSpan: ClosedRange<Double>?

    /// `start` is the wall-clock time of track time `t0`. `shift` is the correction by hand.
    public init(recorded: Date, start: Date, t0: Double, shift: Double = 0) {
        offset = recorded.timeIntervalSince(start) + t0 + shift
        uncertainty = Self.recordingError
        basis = .recordingTime
        // the date in a file of another camera proves neither the right skier nor the right run
        span = nil; trackSpan = nil
    }

    /// Clock and camera started together, for example when the app films itself.
    public init(offset: Double, uncertainty: Double) {
        self.offset = offset; self.uncertainty = uncertainty; basis = .sharedClock
        span = -Double.infinity...Double.infinity
        trackSpan = span
    }

    /// The app's own film. `firstPicture` is when the camera reported its start, `byEnd` the start worked out from the end
    /// of the file, both on the clock of the track. Without the report only the end is known, and nothing confirms it.
    public init(firstPicture: Double?, byEnd: Double) {
        self.init(offset: firstPicture ?? byEnd,
                  uncertainty: firstPicture.map { max(abs($0 - byEnd), Self.sharedClockError) } ?? Self.recordingError)
    }

    /// Both clocks run at the same speed, so all anchors must give the same offset and keep their order. If they do not,
    /// a wrong turn was picked or the video is in slow motion, and then there is no honest match.
    /// One anchor places the video but shows no values: that takes two different turns, and only what lies between them.
    public init(anchors raw: [Anchor]) throws {
        let usable = raw.filter { $0.video.isFinite && $0.track.isFinite && $0.video >= 0 }.sorted { $0.video < $1.video }
        let offsets = usable.map { $0.track - $0.video }
        guard let lo = offsets.min(), let hi = offsets.max() else { throw Failure.contradiction(seconds: 0) }
        guard hi - lo <= 4 * Self.anchorError else { throw Failure.contradiction(seconds: hi - lo) }
        var different: [Anchor] = []
        for a in usable where !different.contains(where: { $0.video == a.video || $0.track == a.track }) {
            if let last = different.last, a.track < last.track { throw Failure.contradiction(seconds: last.track - a.track) }
            different.append(a)
        }
        offset = (lo + hi) / 2
        uncertainty = (hi - lo) / 2 + Self.anchorError
        basis = .anchors(different.count)
        if different.count >= 2, let first = different.first, let last = different.last {
            span = first.video...last.video
            trackSpan = first.track...last.track
        } else {
            span = nil; trackSpan = nil
        }
    }

    /// The match to show and export values with: the rider has confirmed clip and run and marked two different turns.
    public static func measuring(anchors: [Anchor], runConfirmed: Bool) -> VideoSync? {
        guard runConfirmed, let sync = try? VideoSync(anchors: anchors), sync.span != nil else { return nil }
        return sync
    }

    /// Whether values may be shown at this time of the video.
    public func covers(_ video: Double) -> Bool { span?.contains(video) ?? false }
    /// Whether a whole stretch of the track, for example a turn, lies in the confirmed part.
    public func covers(track from: Double, to: Double) -> Bool {
        guard let trackSpan else { return false }
        return from >= trackSpan.lowerBound - 1e-6 && to <= trackSpan.upperBound + 1e-6
    }

    /// Every moment of the track that the picture at this time of the video may show. nil outside of the confirmed part
    /// or if nobody knows how sure the match is.
    public func possible(_ video: Double) -> ClosedRange<Double>? {
        guard covers(video), uncertainty.isFinite, uncertainty >= 0 else { return nil }
        let t = trackTime(video)
        return t - uncertainty...t + uncertainty
    }

    public func trackTime(_ video: Double) -> Double { video + offset }
    public func videoTime(_ track: Double) -> Double { track - offset }
}

/// Measured values for every picture of a video. A picture belongs to a stretch of the track, not to a point (see
/// `VideoSync.possible`): where that stretch reaches into a gap there is no value, where it reaches into another turn
/// there is none that belongs to one turn.
public struct VideoTelemetry: Sendable {
    public struct Row: Equatable, Sendable {
        public var point: TrackPoint?       // nil: nothing measured at this moment
        public var index: Int?              // row in the track
        public var distance: Double?        // m since the first picture, nil as long as no speed was known
        public var turns: Int?              // finished turns since the first measured picture, nil if it is not certain
        /// No turn begins or ends anywhere in the time this picture may show.
        public var oneTurn = false
        /// All rows of the track that this picture may show.
        public var possible: ClosedRange<Int>?

        /// Boot angles belong to one turn, so there are none where the picture may show two.
        public var edges: (left: Double?, right: Double?) { oneTurn ? point?.edges() ?? (nil, nil) : (nil, nil) }

        /// Value of a list with one entry per row of the track, nil unless every row this picture may show has the same.
        public func score(in scores: [Int?]) -> Int? {
            guard let possible, scores.indices.contains(possible.lowerBound), scores.indices.contains(possible.upperBound),
                  oneTurn || possible.count > 1, let value = scores[possible.lowerBound],
                  scores[possible].allSatisfy({ $0 == value }) else { return nil }
            return value
        }
    }
    public let rows: [Row]
    public var isEmpty: Bool { !rows.contains { $0.point != nil } }

    /// `frames` and `track` are in order of time.
    public init(frames: [Double], sync: VideoSync, track: [TrackPoint], turnStarts: [Double] = [], turnEnds: [Double]) {
        let ends = turnEnds.sorted(), bounds = (turnStarts + turnEnds).sorted()
        let hold = Self.hold(track)
        // the times without a measurement between two rows
        let holes = zip(track, track.dropFirst()).filter { $1.t - $0.t > 2 * hold }.map { (from: $0.t + hold, to: $1.t - hold) }
        func nearest(_ i: inout Int, _ t: Double) {
            while i + 1 < track.count, abs(track[i + 1].t - t) <= abs(track[i].t - t) { i += 1 }
        }
        /// Near a change the row next to the limit may lie on the other side of it, so the rows around the whole stretch count.
        func around(_ range: ClosedRange<Double>, _ low: Int, _ high: Int) -> ClosedRange<Int> {
            max(0, track[low].t > range.lowerBound ? low - 1 : low)...min(track.count - 1, track[high].t < range.upperBound ? high + 1 : high)
        }
        var out: [Row] = []
        out.reserveCapacity(frames.count)
        var i = 0, low = 0, high = 0, hole = 0, bound = 0, done = 0, sum: Double?, last: Int?
        // a turn that may have ended before the first picture is not counted as one of the video
        let first = frames.lazy.compactMap(sync.possible).first?.upperBound ?? 0
        let before = ends.filter { $0 <= first }.count
        for f in frames {
            // outside of the confirmed part the picture stays without any value
            guard let range = sync.possible(f), let start = track.first, let end = track.last else { out.append(Row()); continue }
            let t = sync.trackTime(f)
            nearest(&i, t); nearest(&low, range.lowerBound); nearest(&high, range.upperBound)
            while done < ends.count, ends[done] <= t { done += 1 }
            while bound < bounds.count, bounds[bound] <= range.lowerBound { bound += 1 }
            while hole < holes.count, holes[hole].to <= range.lowerBound { hole += 1 }
            if abs(track[i].t - t) <= hold {
                if let last, i > last {
                    for k in last + 1...i {
                        let dt = track[k].t - track[k - 1].t
                        // no metres for a time without measurements
                        if dt > 0, dt <= 2 * hold, let v = track[k].knownSpeed { sum = (sum ?? 0) + min(v, 45) * dt }
                    }
                }
                if sum == nil, track[i].knownSpeed != nil { sum = 0 }
                last = i
            }
            guard range.lowerBound >= start.t - hold, range.upperBound <= end.t + hold,
                  hole == holes.count || holes[hole].from >= range.upperBound else { out.append(Row()); continue }
            let oneTurn = bound == bounds.count || bounds[bound] >= range.upperBound
            out.append(Row(point: track[i], index: i, distance: sum, turns: oneTurn ? max(done - before, 0) : nil,
                           oneTurn: oneTurn, possible: oneTurn ? low...high : around(range, low, high)))
        }
        rows = out
    }

    /// How far a row speaks for the time around it. Rows come every 0.1 s, with the iPhone alone about every second.
    private static func hold(_ track: [TrackPoint]) -> Double {
        let steps = zip(track, track.dropFirst()).map { $1.t - $0.t }.sorted()
        guard !steps.isEmpty else { return TrackReplay.valueAge }
        return min(max(TrackReplay.valueAge, 0.75 * steps[steps.count / 2]), ReplayCursor.rowAge / 2)
    }
}
