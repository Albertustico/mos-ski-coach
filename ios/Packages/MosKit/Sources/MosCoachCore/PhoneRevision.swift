import Foundation
import MosFusion
import MosMapCore

/// Labels for recorded sections. Trim is retained for reading earlier edits.
public enum PhoneDecision: String, Codable, CaseIterable, Sendable {
    case ski = "Ski run", lift = "Lift", pause = "Pause", drive = "Drive", removed = "Excluded", trim = "End skiing here"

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

/// Consecutive sections share an endpoint, never a step. Turns crossing a cut are not credited.
public struct PhoneSection: Codable, Equatable, Sendable {
    public let id: UUID
    public let kind: PhoneDecision
    public let summary: RunSummary

    public init(id: UUID, kind: PhoneDecision, summary: RunSummary) {
        self.id = id
        self.kind = kind
        self.summary = summary
    }

    /// Share a boundary coordinate for distance. The speed at a cut belongs only to the
    /// following section. A repeated fix from before the cut cannot set the new section's peak.
    public static func rows(_ track: [TrackPoint], from lo: Double, through hi: Double,
                            sourceEnd: Double) -> [TrackPoint] {
        var rows: [TrackPoint] = track.compactMap { row in
            guard row.t >= lo && row.t <= hi else { return nil }
            var value = row
            let time = row.fixTime ?? row.t
            if time < lo {
                value.lat = 0
                value.lon = 0
                value.fixTime = nil
                value.accuracy = nil
                value.speed = -1
            } else if hi < sourceEnd && time >= hi { value.speed = -1 }
            return value
        }
        // A position measured at the boundary can be delivered in a later row.
        // Share only the measured endpoint. Do not copy later motion or altitude.
        if hi < sourceEnd, rows.last?.fixTime != hi,
           let fix = track.first(where: { $0.t > hi && $0.fixTime == hi && $0.hasPosition }) {
            if rows.last?.t == hi {
                var endpoint = rows.removeLast()
                endpoint.lat = fix.lat
                endpoint.lon = fix.lon
                endpoint.fixTime = hi
                endpoint.accuracy = fix.accuracy
                endpoint.speed = -1
                rows.append(endpoint)
            } else {
                rows.append(TrackPoint(t:hi,lat:fix.lat,lon:fix.lon,speed:-1,alt:0,
                                       edgeLeft:0,edgeRight:0,g:0,fixTime:hi,accuracy:fix.accuracy))
            }
        }
        return rows
    }

    /// The selection is relative to the original monotonic clock. nil splits without relabelling.
    public static func change(_ sections: [Self], id: UUID, range: ClosedRange<Double>,
                              kind: PhoneDecision?, track: [TrackPoint], turns: [TurnMetrics],
                              newID: () -> UUID) -> [Self]? {
        guard let index = sections.firstIndex(where: { $0.id == id }), kind != .trim else { return nil }
        let section = sections[index], s = section.summary
        guard s.phone != nil, s.sensors == nil, s.damaged != true, s.dayUnknown != true,
              range.lowerBound >= s.start, range.upperBound <= s.end,
              kind == nil ? range.lowerBound == range.upperBound : range.lowerBound < range.upperBound else { return nil }
        // The finger moves continuously, but distance consists of entire GPS steps.
        // Cut on a real endpoint only inside a connected step, never across an outage.
        let steps = TrackReplay(track,rated:false).steps(in:s.start...s.end)
        func boundary(_ t: Double) -> Double {
            guard let step = steps.first(where: { $0.from.t < t && t < $0.to.t }) else { return t }
            return t - step.from.t <= step.to.t - t ? step.from.t : step.to.t
        }
        let lower = boundary(range.lowerBound), upper = boundary(range.upperBound)
        guard kind == nil || lower < upper else { return nil }
        let bounds = Array(Set([s.start,lower,upper,s.end])).sorted()
        if bounds.count == 2 {
            guard let kind, var updated = kind.project(s, track:track, turns:turns, cursor:s.end) else { return nil }
            updated.phone?.isLift = kind == .lift ? true : nil
            if kind != .lift { updated.phone?.liftSeconds = nil }
            else if updated.phone?.liftSeconds == nil {
                updated.phone?.liftSeconds = steps.reduce(0) { $0 + ($1.to.t - $1.from.t) }
            }
            var result = sections
            result[index] = Self(id:id,kind:kind,summary:updated)
            return result
        }
        guard (s.paused ?? 0) == 0, sections.count + bounds.count - 2 <= 128,
              turns.filter({ $0.start >= s.start && $0.end <= s.end }).count == s.turnCount else { return nil }
        var pieces = [Self]()
        for (lo, hi) in zip(bounds, bounds.dropFirst()) {
            let selected = lo >= lower && hi <= upper
            let type = selected ? kind ?? section.kind : section.kind
            let rows = Self.rows(track,from:lo,through:hi,sourceEnd:sections.last?.summary.end ?? hi)
            let replay = TrackReplay(rows, rated:false)
            let stats = TrackSection(replay,lo...hi)
            let kept = turns.filter { $0.start >= lo && $0.end <= hi && $0.end > $0.start }
            var value = RunSummary.phone(turns:kept,config:FusionConfig())
            value.phone?.manual = s.phone?.manual
            if lo == s.start { value.phone?.liftsBefore = s.phone?.liftsBefore }
            value.start = lo
            value.end = hi
            value.hasGap = s.hasGap
            value.interrupted = s.interrupted
            value.distance = stats.distance ?? 0
            value.descent = max(0,stats.descent ?? 0)
            value.topSpeed = replay.fixes.filter { $0.t >= lo && $0.t <= hi }.compactMap(\.knownSpeed).max() ?? 0
            if type == .lift {
                value.phone?.isLift = true
                value.phone?.liftSeconds = replay.steps(in:lo...hi).reduce(0) { $0 + ($1.to.t - $1.from.t) }
            }
            // Do not turn an empty GPS gap into a credited descent.
            guard type != .ski || stats.distance != nil || !kept.isEmpty else { return nil }
            value.confirmed = type == .ski
            pieces.append(Self(id:lo == s.start ? id : newID(), kind:type, summary:value))
        }
        var result = sections
        result.replaceSubrange(index...index,with:pieces)
        guard Set(result.map(\.id)).count == result.count else { return nil }
        return result
    }
}

public struct PhoneRevision: Codable, Sendable {
    public let runID: UUID
    public let revisionID: UUID
    public let decision: PhoneDecision
    public let original: Data
    public let end: Double
    public var sections: [PhoneSection]?
    public var history: [[PhoneSection]]?
    public var parentRevision: UUID?

    public static func valid(_ pieces: [PhoneSection], id: UUID, source: RunSummary) -> Bool {
        guard pieces.first?.id == id, pieces.count <= 128, Set(pieces.map(\.id)).count == pieces.count,
              pieces.last?.summary.end == source.end else { return false }
        var last = source.start
        for part in pieces {
            let s = part.summary
            guard s.start == last, s.end > last, s.phone != nil, s.sensors == nil, s.damaged != true,
                  s.dayUnknown != true, s.countsInTotals == (part.kind == .ski), part.kind != .trim,
                  s.distance >= 0, s.descent >= 0, s.topSpeed >= 0, s.turnCount >= 0 else { return false }
            last = s.end
        }
        return true
    }

    public static func read(_ bytes: Data) -> Self? {
        struct Box: Decodable { let phoneRevisionV1: PhoneRevision }
        guard let value = try? JSONDecoder().decode(Box.self, from: bytes).phoneRevisionV1,
              value.runID == StoredRun.runID(bytes), value.runID == StoredRun.runID(value.original),
              let prior = StoredRun.summary(value.original), prior.phone != nil, prior.sensors == nil,
              let current = StoredRun.summary(bytes), current.phone != nil, current.sensors == nil,
              prior.start == current.start, value.end == current.end, value.end <= prior.end else { return nil }
        if let sections = value.sections {
            guard valid(sections, id:value.runID, source:prior), sections.first?.summary == current,
                  (value.history ?? []).allSatisfy({ valid($0, id:value.runID, source:prior) }) else { return nil }
        }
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

extension PhoneRevision {
    private static func encode(_ pieces: [PhoneSection], original: Data, previous: UUID?,
                               history: [[PhoneSection]]) -> Data? {
        guard let first = pieces.first, let source = StoredRun.summary(original),
              valid(pieces,id:first.id,source:source),
              var object = try? JSONDecoder().decode(JSONValue.self, from: original),
              case .object(let fields)? = try? JSONValue(first.summary) else { return nil }
        if case .object(let old)? = try? JSONValue(source) {
            for key in old.keys where fields[key] == nil { object[key] = nil }
        }
        for (key,value) in fields { object[key] = value }
        let edit = Self(runID:first.id,revisionID:UUID(),decision:first.kind,original:original,
                        end:first.summary.end,sections:pieces,history:Array(history.suffix(12)),parentRevision:previous)
        object["phoneRevisionV1"] = try? JSONValue(edit)
        guard let bytes = try? JSONEncoder().encode(object), read(bytes)?.revisionID == edit.revisionID else { return nil }
        return bytes
    }

    public static func update(_ data: Data, part: UUID, range: ClosedRange<Double>, kind: PhoneDecision?,
                              track: [TrackPoint], turns: [TurnMetrics]) -> Data? {
        let old = read(data)
        guard let source = StoredRun.summary(data), let id = StoredRun.runID(data),
              old == nil || old?.sections != nil,
              let json = try? JSONDecoder().decode(JSONValue.self,from:data),
              old != nil || json["phoneRevisionV1"] == nil else { return nil }
        let label: PhoneDecision = source.phone?.isLift == true ? .lift : source.countsInTotals ? .ski : .removed
        let now = old?.sections ?? [PhoneSection(id:id,kind:label,summary:source)]
        guard let next = PhoneSection.change(now,id:part,range:range,kind:kind,track:track,turns:turns,newID:{ UUID() }) else { return nil }
        return encode(next,original:old?.original ?? data,previous:old?.revisionID,
                      history:(old?.history ?? []) + (old == nil ? [] : [now]))
    }

    public func undo() -> Data? {
        guard var prior = history, let last = prior.popLast() else { return original }
        return Self.encode(last,original:original,previous:revisionID,history:prior)
    }

    public static func childData(_ piece: PhoneSection, parent: UUID, zone: String?) throws -> Data {
        var object = try JSONDecoder().decode(JSONValue.self, from: StoredRun.data(piece.summary,id:piece.id,zone:zone))
        object["phoneParentV1"] = .string(parent.uuidString)
        object["phoneKindV1"] = .string(piece.kind.rawValue)
        return try JSONEncoder().encode(object)
    }

    public static func parent(_ data: Data) -> UUID? {
        struct Link: Decodable { let phoneParentV1: UUID }
        return (try? JSONDecoder().decode(Link.self, from:data))?.phoneParentV1
    }
}
