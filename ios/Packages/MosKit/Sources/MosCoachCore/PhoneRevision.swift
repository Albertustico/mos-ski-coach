import Foundation
import MosFusion
import MosMapCore

/// One non-destructive decision per recorded descent. Undo before changing the decision.
public enum PhoneDecision: String, Codable, CaseIterable, Sendable {
    case ski = "Ski run", lift = "Lift", pause = "Pause", drive = "Drive", trim = "End skiing here"

    public func project(_ original: RunSummary, track: [TrackPoint], turns: [TurnMetrics], cursor: Double) -> RunSummary? {
        guard original.phone != nil, original.sensors == nil, original.damaged != true,
              original.dayUnknown != true, original.end > original.start else { return nil }
        var result = original
        if self != .trim {
            result.confirmed = self == .ski
            return result
        }
        // No per-pause timestamps in old summaries. Never prorate missing seconds.
        guard (original.paused ?? 0) == 0, cursor.isFinite, cursor < original.end,
              turns.count == original.turnCount else { return nil }
        let rows = track.filter { $0.t >= original.start && $0.t <= cursor }
        let replay = TrackReplay(rows, rated: false)
        guard let first = replay.points.first, let last = replay.points.last,
              last.t > first.t, cursor - last.t < 1, last.t > original.start else { return nil }
        let range = first.t...last.t
        let stats = TrackSection(replay, range)
        guard let distance = stats.distance, distance.isFinite, distance > 0 else { return nil }
        let kept = turns.filter { $0.start >= original.start && $0.end <= last.t }
        let timing = RunSummary.phone(turns: kept, config: FusionConfig())
        result.phone = timing.phone
        result.phone?.manual = original.phone?.manual
        result.phone?.liftsBefore = original.phone?.liftsBefore
        result.turnCount = kept.count
        result.sub = timing.sub
        result.gPeak = timing.gPeak
        result.end = last.t
        result.confirmed = true
        result.distance = distance
        result.descent = max(0, stats.descent ?? 0)
        result.topSpeed = replay.fixes.filter { range.contains($0.t) }.compactMap(\.knownSpeed).max() ?? 0
        return result
    }
}

public struct PhoneRevision: Codable, Sendable {
    public let runID: UUID
    public let revisionID: UUID
    public let decision: PhoneDecision
    public let original: Data
    public let end: Double

    public static func read(_ bytes: Data) -> Self? {
        struct Box: Decodable { let phoneRevisionV1: PhoneRevision }
        guard let value = try? JSONDecoder().decode(Box.self, from: bytes).phoneRevisionV1,
              value.runID == StoredRun.runID(bytes), value.runID == StoredRun.runID(value.original),
              let prior = StoredRun.summary(value.original), prior.phone != nil, prior.sensors == nil,
              let current = StoredRun.summary(bytes), current.phone != nil, current.sensors == nil,
              prior.start == current.start, value.end == current.end, value.end <= prior.end else { return nil }
        return value
    }

    /// Keep extension keys, run identity, time zone and the original bytes inside the existing backup payload.
    public static func apply(_ decision: PhoneDecision, to data: Data, track: [TrackPoint],
                             turns: [TurnMetrics], cursor: Double) -> Data? {
        guard let id = StoredRun.runID(data), let summary = StoredRun.summary(data),
              var object = try? JSONDecoder().decode(JSONValue.self, from: data), object["phoneRevisionV1"] == nil,
              let next = decision.project(summary, track: track, turns: turns, cursor: cursor),
              case .object(let fields)? = try? JSONValue(next) else { return nil }
        for (key,value) in fields { object[key] = value }
        let edit = Self(runID: id, revisionID: UUID(), decision: decision, original: data, end: next.end)
        object["phoneRevisionV1"] = try? JSONValue(edit)
        guard let encoded = try? JSONEncoder().encode(object), read(encoded)?.revisionID == edit.revisionID,
              StoredRun.summary(encoded) == next else { return nil }
        return encoded
    }
}
