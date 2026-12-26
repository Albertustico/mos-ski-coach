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

/// A recording over midnight belongs to two days. Each of them gets its own part, so that the days add up to the whole.
public enum RecordingDays {
    public struct Part: Equatable, Sendable {
        /// Midnight on the clock of the phone, as in the lists of days.
        public let day: Date
        public let start, end: Date
    }

    /// `runs`: the counted runs of the recording, `shown` is their start as the clock showed it, see `SkiClock`. Only days with a run
    /// are listed anywhere, so the time before the first and after the last run stays with their days.
    public static func parts(start: Date, end: Date, runs: [(start: Date, end: Date, shown: Date)], calendar: Calendar = .current) -> [Part] {
        var days: [(day: Date, from: Date)] = [], reached = start
        for run in runs.sorted(by: { $0.start < $1.start }) {
            let day = calendar.startOfDay(for: run.shown)
            if days.isEmpty { days.append((day, start)) } else if let last = days.last, day > last.day {
                // a run over midnight counts for the day it began on
                let midnight = day.addingTimeInterval(run.start.timeIntervalSince(run.shown))
                days.append((day, min(run.start, max(midnight, reached))))
            }
            reached = max(reached, run.end)
        }
        return days.indices.map { i in Part(day: days[i].day, start: days[i].from, end: i + 1 < days.count ? days[i + 1].from : end) }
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

/// Numbers that the turn screens work out from the stored turns.
public enum TurnAverages {
    /// Turns per minute over the whole set: their number divided by their time, not the mean of the single tempos.
    /// Turns without a usable duration are left out. nil without any.
    public static func tempo(_ durations: [Double]) -> Double? {
        let seconds = durations.filter { $0.isFinite && $0 > 0 }
        guard !seconds.isEmpty else { return nil }
        return 60 * Double(seconds.count) / seconds.reduce(0, +)
    }

    /// Mean edge angle of the outside boot through the turns of one direction, each turn cut into `bins` equal parts of its time.
    /// The turns and the rows are in order of time. nil for a part without a measurement.
    public static func edgePath(_ turns: [TurnMetrics], rows: [TrackPoint], right: Bool, bins: Int = 20) -> [Double?] {
        var sums = [Double](repeating: 0, count: bins), counts = [Int](repeating: 0, count: bins)
        var i = 0
        for t in turns where t.isRight == right && t.duration > 0 {
            while i < rows.count && rows[i].t < t.start { i += 1 }
            while i < rows.count && rows[i].t < t.end {
                let p = rows[i]
                let bin = min(bins - 1, Int(Double(bins) * (p.t - t.start) / t.duration))
                // in a right turn the left ski is the outside one
                if let edge = right ? p.edges().left : p.edges().right { sums[bin] += edge; counts[bin] += 1 }
                i += 1
            }
        }
        return sums.indices.map { counts[$0] == 0 ? nil : sums[$0] / Double(counts[$0]) }
    }
}
