import Foundation
import MosFusion

/// Which recorded run something belongs to: the ID given when it was recorded, and its times for everything recorded without one.
public struct RunMark: Codable, Equatable, Sendable {
    public var id: UUID?
    public var start: Date
    public var end: Date
    public init(id: UUID?, start: Date, end: Date) { self.id = id; self.start = start; self.end = end }

    /// Whether `other`, taken from the journal, is this run. `cutOff`: it was rebuilt from single rows and may be only a part of it.
    public func covers(_ other: RunMark, cutOff: Bool) -> Bool {
        // two IDs decide alone: runs with the same times stay two runs
        if let id, let theirs = other.id { return id == theirs }
        return abs(start.timeIntervalSince(other.start)) < 0.001
            || (cutOff && start <= other.start.addingTimeInterval(1) && other.end <= end.addingTimeInterval(1))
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
