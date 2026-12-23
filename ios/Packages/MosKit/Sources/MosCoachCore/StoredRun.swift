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
    /// also one that this version does not know. nil if the summary is damaged.
    public static func summary(_ data: Data, confirmed: Bool?) -> Data? {
        guard (try? JSONDecoder().decode(RunSummary.self, from: data)) != nil,
              var o = try? JSONDecoder().decode(JSONValue.self, from: data) else { return nil }
        o["confirmed"] = confirmed.map { .bool($0) }
        return try? JSONEncoder().encode(o)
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
                if let r = repaired(item, blank?[key]) { result[key] = r } else if blank == nil { return nil }
            }
            return .object(result)
        default: return v
        }
    }

    /// TrackCodec data, compressed where the system can do it.
    public static func data(_ track: [TrackPoint]) -> Data {
        let raw = TrackCodec.encode(track)
        #if canImport(Darwin)
        if let d = try? (raw as NSData).compressed(using: .lzfse) { return d as Data }
        #endif
        return raw
    }

    /// nil for damaged data.
    public static func track(_ data: Data) -> [TrackPoint]? {
        #if canImport(Darwin)
        // compressed data starts with "bvx", the codec with its version
        if data.starts(with: Data("bvx".utf8)) { return (try? (data as NSData).decompressed(using: .lzfse)).flatMap { TrackCodec.decode($0 as Data) } }
        #endif
        return TrackCodec.decode(data)
    }
}
