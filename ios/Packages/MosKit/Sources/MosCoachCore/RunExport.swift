import Foundation
import MosFusion
import MosMapCore

public struct RunExport: Codable {
    public let version: Int
    public let start: Date
    public let summary: RunSummary
    public var track: [TrackPoint]
    public var turns: [TurnMetrics]
    /// Set on a file that does not hold the run as it was recorded. The summary and its score are never recalculated, so the file
    /// has to say what they belong to.
    public private(set) var scope: Scope?
    /// What the rider said about segments of this run, each with the turns it was said for.
    public var riderNotes: [SegmentNote]?
    /// How far the stored track can be relied on, so that an empty one is not taken for a run without GPS. nil in older files.
    public var trackStatus: StoredTrack.Status?

    /// The runs of a joined file, in order of time. Each keeps its own answer whether it counts and whether the boots measured it.
    public private(set) var joinedRuns: [JoinedRun]?

    public struct JoinedRun: Codable, Equatable {
        /// Seconds on the clock of `track` and `turns`.
        public var from: Double
        public var status: String
        public var measured: Bool, hasGap: Bool
        init(_ s: RunSummary) { from = s.start; status = s.status; measured = s.measured; hasGap = s.hasGap == true }
    }
    /// The run a row belongs to.
    private func source(at t: Double) -> JoinedRun {
        joinedRuns?.last { $0.from <= t } ?? joinedRuns?.first ?? JoinedRun(summary)
    }

    public struct Scope: Codable, Equatable {
        public enum Kind: String, Codable { case section, part, joined }
        public var kind: Kind
        /// What `summary` describes: "originalRun", or "firstRunOnly" for joined runs.
        public var summaryCovers: String
        /// What this file holds. Times are seconds on the clock of `track` and `turns`, nil if the file has neither.
        public var from, to: Double?
        public var turnCount: Int
        public var pointCount: Int
    }

    private mutating func describe(_ kind: Scope.Kind) {
        let held = riderNotes?.filter { note in turns.filter { $0.start >= note.range.from - 0.001 && $0.end <= note.range.to + 0.001 }.count == note.range.turns }
        riderNotes = held?.isEmpty == false ? held : nil
        let joined = kind == .joined || scope?.summaryCovers == "firstRunOnly"
        let times = track.map(\.t) + turns.flatMap { [$0.start, $0.end] }.filter { $0.isFinite }
        scope = Scope(kind: joined ? .joined : kind, summaryCovers: joined ? "firstRunOnly" : "originalRun",
                      from: times.min(), to: times.max(), turnCount: turns.count, pointCount: track.count)
    }

    /// The points and the whole turns between two times.
    public func section(_ range: ClosedRange<Double>) -> Self {
        var copy = self
        copy.track = track.filter { range.contains($0.t) }
        copy.turns = turns.filter { $0.start >= range.lowerBound && $0.end <= range.upperBound }
        copy.describe(.section)
        return copy
    }

    public init(start: Date, summary: RunSummary, track: [TrackPoint], turns: [TurnMetrics]) {
        self.version = 2; self.start = start; self.summary = summary
        self.track = track; self.turns = turns
    }
    /// Reads version 1 and version 2, in which unknown values are null.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        guard (1...2).contains(version) else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: c, debugDescription: "Unknown version \(version)")
        }
        start = try c.decode(Date.self, forKey: .start)
        summary = try StoredRun.filled(c.decode(JSONValue.self, forKey: .summary), blank: RunSummary())
        let unknown = TrackPoint(t: 0, lat: 0, lon: 0, speed: -1, alt: 0, edgeLeft: 0, edgeRight: 0, g: 0)
        track = try c.decode([JSONValue].self, forKey: .track).map { try StoredRun.filled($0, blank: unknown) }
        turns = try c.decode([JSONValue].self, forKey: .turns).map { try StoredRun.filled($0, blank: TurnMetrics()) }
        scope = try c.decodeIfPresent(Scope.self, forKey: .scope)
        riderNotes = try c.decodeIfPresent([SegmentNote].self, forKey: .riderNotes)
        trackStatus = try c.decodeIfPresent(StoredTrack.Status.self, forKey: .trackStatus)
        joinedRuns = try c.decodeIfPresent([JoinedRun].self, forKey: .joinedRuns)
    }
    public func split(at index: Int) -> [Self] {
        guard index > 0 && index < track.count else { return [self] }
        let t = track[index].t
        var a = self, b = self
        a.track = Array(track.prefix(index)); b.track = Array(track.dropFirst(index))
        a.turns = turns.filter { $0.start < t }; b.turns = turns.filter { $0.start >= t }
        a.describe(.part); b.describe(.part)
        return [a,b]
    }
    public func merged(with next: Self) -> Self {
        var copy = self
        copy.track += next.track
        copy.turns += next.turns
        // the parts of one run are still that run
        let runs = (joinedRuns ?? [JoinedRun(summary)]) + (next.joinedRuns ?? [JoinedRun(next.summary)])
        copy.joinedRuns = runs.dropFirst().allSatisfy { $0 == runs[0] } ? nil : runs
        let notes = (riderNotes ?? []) + (next.riderNotes ?? [])
        copy.riderNotes = notes.isEmpty ? nil : notes
        copy.trackStatus = StoredTrack.Status.joined(trackStatus, next.trackStatus)
        copy.describe(.joined)
        return copy
    }
    public func data(_ format: String) throws -> Data {
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        func cell(_ v: Double?) -> String { v.flatMap { $0.isFinite ? String($0) : nil } ?? "" }
        func date(_ t: Double) -> String { dates.string(from:start.addingTimeInterval(t-summary.start)) }
        switch format {
        case "gpx":
            // Only the positions that were measured, each once and with its own time. The rows between two fixes repeat the last one.
            // One segment per stretch that was really recorded: no line over an unknown position, a gap or a GPS jump.
            // Which step between two fixes is a jump is the same rule as in the replay.
            // XML numbers have no exponent, which Swift writes near the equator and the Greenwich meridian.
            func number(_ v: Double) -> String { let s = "\(v)"; return s.contains("e") ? String(format: "%.9f", v) : s }
            var unknown = track.filter { !$0.hasPosition && $0.t.isFinite }.map(\.t).sorted()[...]
            // A short unrecorded interval between runs can pass the GPS speed and time gates.
            // A joined export retains those boundaries even if the coordinates are neighbours.
            var boundaries = (joinedRuns ?? []).dropFirst().map(\.from).filter(\.isFinite).sorted()[...]
            var segments = [[String]](), last: TrackPoint?
            for p in TrackReplay(track).fixes {
                unknown = unknown.drop { $0 <= last?.t ?? -.infinity }
                let hole = unknown.first.map { $0 < p.t } ?? false
                boundaries = boundaries.drop { $0 <= last?.t ?? -.infinity }
                let newRun = boundaries.first.map { $0 <= p.t } ?? false
                if let a = last, !newRun, !hole, TrackReplay.connected(a, p) {} else { segments.append([]) }
                segments[segments.count - 1].append(
                    "<trkpt lat=\"\(number(p.lat))\" lon=\"\(number(p.lon))\">\(p.knownAltitude.map { "<ele>\(number($0))</ele>" } ?? "")<time>\(date(p.t))</time></trkpt>")
                last = p
            }
            let body = segments.map { "<trkseg>\($0.joined(separator:"\n"))</trkseg>" }.joined()
            let states = (joinedRuns ?? [JoinedRun(summary)]).map(\.status)
            let about = states.allSatisfy { $0 == "counted" } ? "" : "<desc>\(states.joined(separator: ", "))</desc>"
            return Data("<gpx version=\"1.1\" creator=\"Alto\" xmlns=\"http://www.topografix.com/GPX/1/1\"><trk>\(about)\(body)</trk></gpx>".utf8)
        case "csv":
            var csv = "utc,type,latitude,longitude,alt_m,speed_m_s,left_deg,right_deg,g,duration_s,roll_rms_deg,sync_ms,valid,gps_accuracy_m,gps_fix_utc,run_status\n"
            for p in track {
                let run = source(at: p.t), edges = p.knownEdges(run)
                let cells = [p.hasPosition ? p.lat : nil, p.hasPosition ? p.lon : nil, p.knownAltitude, p.knownSpeed,
                             edges.left, edges.right, p.knownG]
                csv += "\(date(p.t)),gps,\(cells.map(cell).joined(separator:",")),,,,,\(cell(p.accuracy)),\(p.fixTime.map(date) ?? ""),\(run.status)\n"
            }
            for t in turns {
                let rms = t.syncRMS.map { String($0) } ?? ""
                let lag = t.syncMS.map { String($0) } ?? ""
                csv += "\(date(t.start)),turn,,,,,,,,\(t.duration),\(rms),\(lag),\(t.reliable.map(String.init) ?? "unknown"),,,\(source(at: t.start).status)\n"
            }
            return Data(csv.utf8)
        default:
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = .sortedKeys
            return try encoder.encode(known())
        }
    }
}

/// The app stores plain numbers, in which "not measured" is 0, a negative speed or no turn at all. A file that leaves the app
/// must not show these as measurements: they become empty cells in CSV and null in JSON.
extension TrackPoint {
    var knownAltitude: Double? { alt.isFinite && alt != 0 ? alt : nil }
    func knownEdges(_ s: RunExport.JoinedRun) -> (left: Double?, right: Double?) {
        // Without a reliable turn no angle of the run counts. A boot is never at exactly 0 degrees, except where nothing was measured.
        guard s.measured, edgeLeft != 0 || edgeRight != 0 else { return (nil, nil) }
        func known(_ v: Double) -> Double? { v.isFinite && (v != 0 || !s.hasGap) ? v : nil }
        return (known(edgeLeft), known(edgeRight))
    }
}

extension RunSummary {
    /// For export: whether this is a ski run in the statistics. A descent without turns can also be a gondola or a bus.
    var status: String { countsInTotals ? "counted" : dayUnknown == true ? "day_unknown" : confirmed == false ? "rejected" : "unconfirmed" }

    /// For export: values that were not measured are null.
    public func known() throws -> JSONValue {
        var o = try JSONValue(self)
        o["status"] = .string(status)
        o["altoIQ"] = altoIQ.map { .int($0) } ?? .null
        if let score, altoIQ != nil { o["score", "turnRange"] = try JSONValue([score.turnRange.lowerBound, score.turnRange.upperBound]) }
        if altoIQ == nil { o["score"] = .null }
        if sensors == nil { o["sensors"] = .null }
        // how the boot brakes, not how the rider stands: no technique value
        o["forwardShare"] = .null
        if !measured {
            for k in ["medianEdge", "maxEdge", "medianEdgeLeftTurns", "medianEdgeRightTurns", "earlyEdging", "edgeSimilarity",
                      "parallelism", "rollRate", "backseatShare", "forwardShare", "rough", "sub"] { o[k] = .null }
        }
        if medianEdgeLeftTurns == 0 { o["medianEdgeLeftTurns"] = .null }
        if medianEdgeRightTurns == 0 { o["medianEdgeRightTurns"] = .null }
        if !measured && (phone == nil || turnCount == 0) { o["gPeak"] = .null }
        // without a location there is no speed and no distance
        if topSpeed <= 0 { o["topSpeed"] = .null }
        if distance <= 0 { o["distance"] = .null }
        if descent <= 0 { o["descent"] = .null }
        if phone != nil, turnCount == 0 || phone?.inclination == nil { o["phone", "inclination"] = .null; o["phone", "maxInclination"] = .null }
        return o
    }
}

extension TurnMetrics {
    func known() throws -> JSONValue {
        var o = try JSONValue(self)
        // a rejected turn has numbers, but they are no measurements
        if maxEdge == 0 || reliable == false {
            for k in ["maxEdge", "maxEdgeInside", "edgeDifference", "timeTo80", "earlyEdging", "edgeSimilarity", "parallelism",
                      "rollRate", "aFrame", "lean", "backseat", "forwardMove"] { o[k] = .null }
        }
        o["forwardMove"] = .null
        if reliable == false { o["gPeak"] = .null; o["gIntegral"] = .null; o["edgingSmoothness"] = .null; o["heldEdge"] = .null; o["bootTurn"] = .null }
        if speed <= 0 { o["speed"] = .null }        // nobody turns while standing still
        return o
    }
}

extension RunExport {
    func known() throws -> JSONValue {
        let points = try track.map { p -> JSONValue in
            var o = try JSONValue(p)
            let run = source(at: p.t), edges = p.knownEdges(run)
            if edges.left == nil { o["edgeLeft"] = .null }
            if edges.right == nil { o["edgeRight"] = .null }
            if p.knownG == nil { o["g"] = .null }
            if p.boots != nil, !run.measured { o["boots"] = .null }      // as for the edge angles
            if p.knownSpeed == nil { o["speed"] = .null }
            if p.knownAltitude == nil { o["alt"] = .null }
            if !p.hasPosition { o["lat"] = .null; o["lon"] = .null }
            return o
        }
        var about = try summary.known()
        // The positions belong to the turns of this file. A file that was cut or joined on purpose says so in `scope` and keeps those of the run.
        if scope == nil, summary.altoIQ != nil, let score = summary.score {
            let range = score.turns(in: turns)
            about["score", "turnRange"] = try range.map { try JSONValue([$0.lowerBound, $0.upperBound]) } ?? .null
        }
        var o: [String: JSONValue] = ["version": .int(version), "start": .string(ISO8601DateFormatter().string(from: start)),
                                      "summary": about, "track": .array(points),
                                      "turns": .array(try turns.map { try $0.known() })]
        if let scope { o["scope"] = try JSONValue(scope) }
        if let joinedRuns { o["joinedRuns"] = try JSONValue(joinedRuns) }
        if let trackStatus { o["trackStatus"] = .string(trackStatus.rawValue) }
        if let riderNotes { o["riderNotes"] = try JSONValue(riderNotes) }
        return .object(o)
    }
}
