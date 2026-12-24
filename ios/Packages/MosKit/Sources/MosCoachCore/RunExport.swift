import Foundation
import MosFusion

public struct RunExport: Codable {
    public let version: Int
    public let start: Date
    public let summary: RunSummary
    public var track: [TrackPoint]
    public var turns: [TurnMetrics]
    public init(start: Date, summary: RunSummary, track: [TrackPoint], turns: [TurnMetrics]) {
        self.version = 2; self.start = start; self.summary = summary
        self.track = track; self.turns = turns
    }
    /// Reads version 1 and version 2, in which unknown values are null.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        start = try c.decode(Date.self, forKey: .start)
        summary = try StoredRun.filled(c.decode(JSONValue.self, forKey: .summary), blank: RunSummary())
        let unknown = TrackPoint(t: 0, lat: 0, lon: 0, speed: -1, alt: 0, edgeLeft: 0, edgeRight: 0, g: 0)
        track = try c.decode([JSONValue].self, forKey: .track).map { try StoredRun.filled($0, blank: unknown) }
        turns = try c.decode([JSONValue].self, forKey: .turns).map { try StoredRun.filled($0, blank: TurnMetrics()) }
    }
    public func split(at index: Int) -> [Self] {
        guard index > 0 && index < track.count else { return [self] }
        let t = track[index].t
        var a = self, b = self
        a.track = Array(track.prefix(index)); b.track = Array(track.dropFirst(index))
        a.turns = turns.filter { $0.start < t }; b.turns = turns.filter { $0.start >= t }
        return [a,b]
    }
    public func merged(with next: Self) -> Self {
        var copy = self
        copy.track += next.track
        copy.turns += next.turns
        return copy
    }
    public func data(_ format: String) throws -> Data {
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        func cell(_ v: Double?) -> String { v.flatMap { $0.isFinite ? String($0) : nil } ?? "" }
        func date(_ t: Double) -> String { dates.string(from:start.addingTimeInterval(t-summary.start)) }
        switch format {
        case "gpx":
            let points = track.filter { $0.lat.isFinite && $0.lon.isFinite }.map { p in
                "<trkpt lat=\"\(p.lat)\" lon=\"\(p.lon)\">\(p.knownAltitude.map { "<ele>\($0)</ele>" } ?? "")<time>\(date(p.t))</time></trkpt>"
            }.joined(separator:"\n")
            return Data("<gpx version=\"1.1\" creator=\"Alto\" xmlns=\"http://www.topografix.com/GPX/1/1\"><trk>\(summary.countsInTotals ? "" : "<desc>\(summary.status)</desc>")<trkseg>\(points)</trkseg></trk></gpx>".utf8)
        case "csv":
            var csv = "utc,type,latitude,longitude,alt_m,speed_m_s,left_deg,right_deg,g,duration_s,roll_rms_deg,sync_ms,valid,gps_accuracy_m,gps_fix_utc,run_status\n"
            for p in track {
                let edges = p.knownEdges(summary)
                let cells = [p.lat, p.lon, p.knownAltitude, p.knownSpeed, edges.left, edges.right, p.knownG]
                csv += "\(date(p.t)),gps,\(cells.map(cell).joined(separator:",")),,,,,\(cell(p.accuracy)),\(p.fixTime.map(date) ?? ""),\(summary.status)\n"
            }
            for t in turns {
                let rms = t.syncRMS.map { String($0) } ?? ""
                let lag = t.syncMS.map { String($0) } ?? ""
                csv += "\(date(t.start)),turn,,,,,,,,\(t.duration),\(rms),\(lag),\(t.reliable.map(String.init) ?? "unknown"),,,\(summary.status)\n"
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
    func knownEdges(_ s: RunSummary) -> (left: Double?, right: Double?) {
        // Without a reliable turn no angle of the run counts. A boot is never at exactly 0 degrees, except where nothing was measured.
        guard s.measured, edgeLeft != 0 || edgeRight != 0 else { return (nil, nil) }
        func known(_ v: Double) -> Double? { v.isFinite && (v != 0 || s.hasGap != true) ? v : nil }
        return (known(edgeLeft), known(edgeRight))
    }
}

extension RunSummary {
    /// For export: whether this is a ski run in the statistics. A descent without turns can also be a gondola or a bus.
    var status: String { countsInTotals ? "counted" : confirmed == false ? "rejected" : "unconfirmed" }

    /// For export: values that were not measured are null.
    public func known() throws -> JSONValue {
        var o = try JSONValue(self)
        o["status"] = .string(status)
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
        if phone != nil, turnCount == 0 { o["phone", "inclination"] = .null; o["phone", "maxInclination"] = .null }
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
        if reliable == false { o["gPeak"] = .null; o["gIntegral"] = .null; o["edgingSmoothness"] = .null }
        if speed <= 0 { o["speed"] = .null }        // nobody turns while standing still
        return o
    }
}

extension RunExport {
    func known() throws -> JSONValue {
        let points = try track.map { p -> JSONValue in
            var o = try JSONValue(p)
            let edges = p.knownEdges(summary)
            if edges.left == nil { o["edgeLeft"] = .null }
            if edges.right == nil { o["edgeRight"] = .null }
            if p.knownG == nil { o["g"] = .null }
            if p.boots != nil, !summary.measured { o["boots"] = .null }      // as for the edge angles
            if p.knownSpeed == nil { o["speed"] = .null }
            if p.knownAltitude == nil { o["alt"] = .null }
            return o
        }
        return .object(["version": .int(version), "start": .string(ISO8601DateFormatter().string(from: start)),
                        "summary": try summary.known(), "track": .array(points), "turns": .array(try turns.map { try $0.known() })])
    }
}
