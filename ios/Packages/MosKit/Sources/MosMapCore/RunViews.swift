import Foundation
import MosFusion

/// Time of a replay over the rows of a stored track. The rows are the measurements, the time between them is not.
public enum ReplayCursor {
    /// Rows come every 0.1 s, with the iPhone alone about every second. An older row does not describe the present moment.
    public static let rowAge = 1.5

    /// How many rows lie at or before `time`. The rows are in order of time.
    public static func count(_ track: [TrackPoint], through time: Double) -> Int {
        var lo = 0, hi = track.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if track[mid].t <= time { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// The moment on screen: the replay clock while it stands at row `index`, otherwise the time of that row,
    /// because the rider has moved the replay there by hand.
    public static func time(_ track: [TrackPoint], index: Int, clock: Double?) -> Double {
        let row = track[index].t
        guard let clock, clock >= row, index + 1 >= track.count || clock < track[index + 1].t else { return row }
        return clock
    }

    /// False inside a gap of the recording. No value may be shown there.
    public static func measured(_ track: [TrackPoint], index: Int, at time: Double) -> Bool {
        time - track[index].t <= rowAge
    }
}

/// Spans of time that may overlap. Pauses between them never count.
public enum TimeSpans {
    /// Length of everything covered by at least one span, in seconds. Spans that end before they start are left out.
    public static func covered(_ spans: [(start: Date, end: Date)]) -> Double {
        var sum = 0.0, reached = Date.distantPast
        for span in spans.filter({ $0.end > $0.start }).sorted(by: { $0.start < $1.start }) where span.end > reached {
            sum += span.end.timeIntervalSince(max(span.start, reached))
            reached = span.end
        }
        return sum
    }
}

/// Height between the end of one run and the start of the next. The app detects no lifts, so this is no lift ride.
public enum HeightBetweenRuns {
    public static let smallest = 30.0       // m

    public struct End<ID: Hashable & Sendable>: Sendable {
        public let session: ID?
        public let time: Date
        public let altitude: Double?
        public init(session: ID?, time: Date, altitude: Double?) {
            self.session = session
            self.time = time
            self.altitude = altitude
        }
    }

    /// nil across two recordings, without both heights and if the next run does not start clearly higher.
    public static func gain<ID>(from end: End<ID>, to start: End<ID>) -> Double? {
        guard let session = end.session, session == start.session, start.time >= end.time,
              let low = end.altitude, let high = start.altitude, high - low >= smallest else { return nil }
        return high - low
    }
}

/// Which scored part the shortcuts "Most recent" and "Day best" open.
public enum ActivityPick {
    /// The highest score of that day. `newestFirst` is in order of time, so of equal scores the newest one is taken.
    public static func best<Entry>(_ newestFirst: [Entry], on day: Date, calendar: Calendar = .current,
                                   date: (Entry) -> Date, score: (Entry) -> Int) -> Entry? {
        newestFirst.filter { calendar.isDate(date($0), inSameDayAs: day) }.max { score($0) < score($1) }
    }
}
