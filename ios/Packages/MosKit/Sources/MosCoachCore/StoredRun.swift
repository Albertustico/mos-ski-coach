import Foundation
import MosFusion

/// The bytes the database keeps for a run. The formats are those of the first version, so every stored run stays readable.
public enum StoredRun {
    /// JSON has no NaN: one broken number would make the whole run unreadable. It is replaced and the run marked as incomplete.
    public static func data(_ summary: RunSummary) -> Data {
        encode(summary, blank: RunSummary()) { $0.hasGap = true }
    }

    public static func data(_ turn: TurnMetrics) -> Data {
        encode(turn, blank: TurnMetrics()) { $0.reliable = false }
    }

    private static func encode<T: Codable>(_ value: T, blank: T, mark: (inout T) -> Void) -> Data {
        if let d = try? JSONEncoder().encode(value) { return d }
        guard let broken = try? JSONValue(value), var v = try? filled(broken, blank: blank) else { return Data() }
        mark(&v)
        return (try? JSONEncoder().encode(v)) ?? Data()
    }

    /// Stored summary with the rider's answer whether this was a ski run, nil takes the answer back. Every other value stays as it is,
    /// also one that this version does not know. A damaged summary keeps its bytes too: what is no JSON any more goes along as a whole.
    public static func summary(_ data: Data, confirmed: Bool?) -> Data? {
        var o = JSONValue.object(["damaged": .string(data.base64EncodedString())])
        if let read = try? JSONDecoder().decode(JSONValue.self, from: data), case .object = read { o = read }
        o["confirmed"] = confirmed.map { .bool($0) }
        return try? JSONEncoder().encode(o)
    }

    /// What is left of a summary that cannot be read: `columns`, which the database holds a second time, and from the bytes only what says
    /// whether the run counts and how it was recorded.
    public static func remains(_ data: Data, columns: RunSummary) -> RunSummary {
        var s = columns
        s.hasGap = true
        s.damaged = true
        guard let o = try? JSONDecoder().decode(JSONValue.self, from: data) else { return s }
        if case .bool(let answer)? = o["confirmed"] { s.confirmed = answer }
        if case .bool(let cut)? = o["interrupted"] { s.interrupted = cut }
        // without a day it never counts, whatever the rider has answered
        if case .bool(let unknown)? = o["dayUnknown"] { s.dayUnknown = unknown }
        if let used = o["sensors"] { s.sensors = (try? JSONEncoder().encode(used)).flatMap { try? JSONDecoder().decode([SensorUsed].self, from: $0) } }
        if let phone = o["phone"], phone != .null {
            // even if its values are lost: the boots measured nothing in this run
            s.phone = (try? JSONEncoder().encode(phone)).flatMap { try? JSONDecoder().decode(PhoneSummary.self, from: $0) } ?? PhoneSummary()
        }
        return s
    }

    /// What to store instead of a summary whose bytes are damaged, from a backup of the same run. The rider's answer here stays. nil: it
    /// is not damaged, or the other one cannot be read either. What is sound JSON may come from a newer Alto and is never replaced.
    public static func mended(_ summary: Data, from other: Data) -> Data? {
        guard self.summary(other) != nil else { return nil }
        let here = try? JSONDecoder().decode(JSONValue.self, from: summary)
        if case .object(let o)? = here {
            guard o["damaged"] != nil, self.summary(summary) == nil else { return nil }
            if case .bool(let answer)? = o["confirmed"] { return self.summary(other, confirmed: answer) }
        }
        return other
    }
    /// The same for the track, also for one that is missing.
    public static func mended(track: Data, from other: Data) -> Data? {
        let here = StoredTrack(track).status, there = StoredTrack(other).status
        guard here == .missing || here == .damaged, there == .verified || there == .unverified else { return nil }
        return other
    }

    /// Reads a value in which numbers can be null.
    static func filled<T: Codable>(_ v: JSONValue, blank: T) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(repaired(v, JSONValue(blank)) ?? v))
    }

    /// Takes a missing number from `blank`. An optional value has none there and is left out as a whole.
    private static func repaired(_ v: JSONValue, _ blank: JSONValue?) -> JSONValue? {
        switch v {
        case .null: return blank
        case .object(let o):
            var result = [String: JSONValue]()
            for (key, item) in o {
                // Keep the source marker on writes AND imported summaries. All fields of
                // PhoneSummary are optional. A null phone object is still no phone.
                var fallback = blank?[key]
                if key == "phone", case .object = item { fallback = .object([:]) }
                if let r = repaired(item, fallback) { result[key] = r } else if blank == nil { return nil }
            }
            return .object(result)
        default: return v
        }
    }

    /// TrackCodec data with the number of points and a checksum, see `StoredTrack`.
    public static func data(_ track: [TrackPoint]) -> Data { StoredTrack.data(track) }

    /// nil if there is nothing that can be read. `StoredTrack` tells why.
    public static func track(_ data: Data) -> [TrackPoint]? {
        let stored = StoredTrack(data)
        switch stored {
        case .verified, .unverified, .empty: return stored.points
        case .missing, .damaged, .unsupported: return nil
        }
    }
}
