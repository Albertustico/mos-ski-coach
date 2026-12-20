import Foundation
import MosFusion

public struct RunExport: Codable {
    public let version: Int
    public let start: Date
    public let summary: RunSummary
    public var track: [TrackPoint]
    public var turns: [TurnMetrics]
    public init(start: Date, summary: RunSummary, track: [TrackPoint], turns: [TurnMetrics]) {
        self.version = 1; self.start = start; self.summary = summary
        self.track = track; self.turns = turns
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
        func date(_ t: Double) -> String { dates.string(from:start.addingTimeInterval(t-summary.start)) }
        switch format {
        case "gpx":
            let points = track.map { p in
                "<trkpt lat=\"\(p.lat)\" lon=\"\(p.lon)\"><ele>\(p.alt)</ele><time>\(date(p.t))</time></trkpt>"
            }.joined(separator:"\n")
            return Data("<gpx version=\"1.1\" creator=\"Mos\" xmlns=\"http://www.topografix.com/GPX/1/1\"><trk><trkseg>\(points)</trkseg></trk></gpx>".utf8)
        case "csv":
            var csv = "utc,type,latitude,longitude,alt_m,speed_m_s,left_deg,right_deg,g,duration_s,roll_rms_deg,sync_ms,valid\n"
            for p in track {
                csv += "\(date(p.t)),gps,\(p.lat),\(p.lon),\(p.alt),\(p.speed),\(p.edgeLeft),\(p.edgeRight),\(p.g),,,,\n"
            }
            for t in turns {
                let rms = t.syncRMS.map { String($0) } ?? ""
                let lag = t.syncMS.map { String($0) } ?? ""
                csv += "\(date(t.start)),turn,,,,,,,,\(t.duration),\(rms),\(lag),\(t.reliable.map(String.init) ?? "unknown")\n"
            }
            return Data(csv.utf8)
        default:
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = .sortedKeys
            return try encoder.encode(self)
        }
    }
}
