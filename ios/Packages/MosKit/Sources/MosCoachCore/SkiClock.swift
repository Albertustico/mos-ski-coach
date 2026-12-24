import Foundation

/// The clock on the wall where a run was skied. A run belongs to the day, month and season it had there, also after a journey into
/// another time zone and with another calendar on the phone. The moment itself (`start`) never changes.
public enum SkiClock {
    /// The moment at which the wall clock of the phone, as it is set now, shows what the wall clock showed at `date` in `zone`.
    /// For days, lists and labels, which all read the clock of the phone. Never for durations. Its order can only differ from the true one
    /// between runs a few hours apart in different time zones.
    public static func shown(_ date: Date, recordedIn zone: TimeZone, now: TimeZone = .current) -> Date {
        if zone.secondsFromGMT(for: date) == now.secondsFromGMT(for: date) { return date }
        var there = Calendar(identifier: .gregorian), here = there
        there.timeZone = zone
        here.timeZone = now
        var c = there.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        if let d = here.date(from: c), here.component(.day, from: d) == c.day { return d }
        c.hour = 12         // a time that the clock here leaves out at midnight: the day is what counts
        return here.date(from: c) ?? date
    }

    private static let key = "zoneOfOldRuns"
    /// Runs recorded before the zone was stored do not have one, and it is not made up: exports say nothing about it. So that their days
    /// do not move from now on, they are all read with the zone the phone had when it was first needed.
    public static func zoneOfOldRuns(_ defaults: UserDefaults = .standard, now: TimeZone = .current) -> TimeZone {
        if let known = defaults.string(forKey: key).flatMap(TimeZone.init(identifier:)) { return known }
        defaults.set(now.identifier, forKey: key)
        return now
    }
}

public extension Calendar {
    /// Months and seasons are those of the Gregorian calendar, whatever calendar the phone shows elsewhere.
    static var ski: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }
}
