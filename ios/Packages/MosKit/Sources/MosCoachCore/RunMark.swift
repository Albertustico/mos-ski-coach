import Foundation
import MosFusion

/// Which recorded run something belongs to: the ID given when it was recorded, and its times for everything recorded without one.
public struct RunMark: Codable, Equatable, Sendable {
    public var id: UUID?
    public var start: Date
    public var end: Date
    /// `RunSummary.dayUnknown`: the times only hold a place and may lie over any other run, so the run is known by its ID alone.
    public var dayUnknown: Bool?
    /// `RunSummary.interrupted`: rebuilt from single rows, so its times may differ from those of the whole run. Not a part of the mark,
    /// it is neither written nor compared.
    var cutOff = false
    private enum CodingKeys: CodingKey { case id, start, end, dayUnknown }
    public init(id: UUID?, start: Date, end: Date, dayUnknown: Bool? = nil) {
        self.id = id; self.start = start; self.end = end; self.dayUnknown = dayUnknown
    }
    public static func == (a: RunMark, b: RunMark) -> Bool { a.id == b.id && a.start == b.start && a.end == b.end && a.dayUnknown == b.dayUnknown }

    /// The run in the database or in a file.
    public init(_ summary: Data, start: Date, end: Date) {
        struct Box: Decodable { var dayUnknown: Bool?; var interrupted: Bool? }
        let box = try? JSONDecoder().decode(Box.self, from: summary)
        self.init(id: StoredRun.runID(summary), start: start, end: end, dayUnknown: box?.dayUnknown)
        cutOff = box?.interrupted == true
    }

    /// Whether the times of both say something.
    func isTimed(with other: RunMark) -> Bool { dayUnknown != true && other.dayUnknown != true }

    /// Whether `other`, taken from the journal, is this run. `cutOff`: it was rebuilt from single rows and may be only a part of it.
    public func covers(_ other: RunMark, cutOff: Bool) -> Bool {
        // two IDs decide alone: runs with the same times stay two runs
        if let id, let theirs = other.id { return id == theirs }
        guard isTimed(with: other) else { return false }
        return abs(start.timeIntervalSince(other.start)) < 0.001
            || (cutOff && (start <= other.start.addingTimeInterval(1) && other.end <= end.addingTimeInterval(1) || isMostly(other)))
    }
    /// The single rows go on for some seconds until the engine knows that the run is over, so the end of a rebuilt run may lie behind that of
    /// the whole one. Nobody skis two runs at once: what shares more than half of its time is the same run.
    func isMostly(_ other: RunMark) -> Bool {
        let shared = min(end, other.end).timeIntervalSince(max(start, other.start))
        return shared > 0 && shared > 0.5 * min(end.timeIntervalSince(start), other.end.timeIntervalSince(other.start))
    }
}

extension StoredRun {
    /// The summary as `data` writes it, together with the ID of the run. The database has no column for it.
    /// `zone`: identifier of the time zone it was recorded in.
    public static func data(_ summary: RunSummary, id: UUID?, zone: String? = nil) -> Data {
        let plain = data(summary)
        guard id != nil || zone != nil, var o = try? JSONDecoder().decode(JSONValue.self, from: plain) else { return plain }
        if let id { o["runID"] = .string(id.uuidString) }
        if let zone { o["timeZone"] = .string(zone) }
        return (try? JSONEncoder().encode(o)) ?? plain
    }

    /// nil for runs stored by earlier versions.
    public static func runID(_ summary: Data) -> UUID? {
        struct Box: Decodable { var runID: UUID? }
        return (try? JSONDecoder().decode(Box.self, from: summary))?.runID
    }

    /// Identifier of the time zone the run was recorded in, nil for runs stored by earlier versions.
    public static func timeZone(_ summary: Data) -> String? {
        struct Box: Decodable { var timeZone: String? }
        return (try? JSONDecoder().decode(Box.self, from: summary))?.timeZone
    }
}
