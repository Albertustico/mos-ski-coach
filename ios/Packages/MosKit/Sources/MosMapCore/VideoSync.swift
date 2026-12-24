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

    public func trackTime(_ video: Double) -> Double { video + offset }
    public func videoTime(_ track: Double) -> Double { track - offset }
}

/// Measured values for every picture of a video.
public struct VideoTelemetry: Sendable {
    public struct Row: Equatable, Sendable {
        public var point: TrackPoint?       // nil: nothing measured at this moment
        public var index: Int?              // row in the track
        public var distance: Double?        // m since the first picture, nil as long as no speed was known
        public var turns: Int?              // finished turns since the first measured picture, nil outside the confirmed part
    }
    public let rows: [Row]
    public var isEmpty: Bool { !rows.contains { $0.point != nil } }

    public init(frames: [Double], sync: VideoSync, track: [TrackPoint], turnEnds: [Double]) {
        let ends = turnEnds.sorted()
        var out: [Row] = []
        out.reserveCapacity(frames.count)
        var i = 0, sum: Double?, done = 0
        var last: (index: Int, point: TrackPoint)?
        let first = frames.first(where: sync.covers).map(sync.trackTime) ?? 0
        let before = ends.filter { $0 <= first }.count
        for f in frames {
            // outside of the confirmed part the picture stays without any value
            guard sync.covers(f) else { out.append(Row()); continue }
            let t = sync.trackTime(f)
            while i + 1 < track.count, abs(track[i + 1].t - t) <= abs(track[i].t - t) { i += 1 }
            while done < ends.count, ends[done] <= t { done += 1 }
            var row = Row(turns: max(done - before, 0))
            if track.indices.contains(i), abs(track[i].t - t) <= TrackReplay.valueAge {
                if let l = last, i > l.index {
                    for k in l.index + 1...i {
                        let dt = track[k].t - track[k - 1].t
                        // no metres for a time without measurements
                        if dt > 0, dt < 1, let v = track[k].knownSpeed { sum = (sum ?? 0) + min(v, 45) * dt }
                    }
                }
                if sum == nil, track[i].knownSpeed != nil { sum = 0 }
                last = (i, track[i])
                row.point = track[i]
                row.index = i
            }
            row.distance = sum
            out.append(row)
        }
        rows = out
    }
}
