import Foundation

/// Which stored runs the rider profile has learned from. Keep it inside the profile, so that both are written in one step:
/// a run is then never learned twice and never counted without being stored.
///
/// Learn from a run only after the database has taken it, and only if `admit` says so.
public struct LearnedRuns: Codable, Sendable, Equatable {
    /// Runs that ended before this are never learned: what they were measured with is not known any more.
    public let since: Date
    private var marks = [RunMark]()

    public init(since: Date) { self.since = since }

    public func contains(_ run: RunMark) -> Bool {
        marks.contains { $0.covers(run, cutOff: false) }
    }

    /// true exactly once for every run from `since` on.
    public mutating func admit(_ run: RunMark) -> Bool {
        guard run.end >= since, !contains(run) else { return false }
        marks.append(run)
        return true
    }

    /// Of the stored runs those that still have to be learned, oldest first: after a crash between saving a run and saving
    /// the profile, and after a recording was recovered.
    public func pending(_ stored: [RunMark]) -> [RunMark] {
        var seen = self
        return stored.sorted { $0.start < $1.start }.filter { seen.admit($0) }
    }
}
