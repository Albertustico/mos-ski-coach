import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public struct GPXFile: Equatable, Sendable {
    public struct Waypoint: Equatable, Sendable {
        public var name: String, lat: Double, lon: Double
        public init(name: String, lat: Double, lon: Double) { self.name = name; self.lat = lat; self.lon = lon }
    }
    public var name = ""
    public var points: [GeoPoint] = []
    public var waypoints: [Waypoint] = []
    public init(name: String = "", points: [GeoPoint] = [], waypoints: [Waypoint] = []) { self.name = name; self.points = points; self.waypoints = waypoints }

    static func formatter(_ fraction: Bool = false) -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        if fraction { f.formatOptions = [.withInternetDateTime, .withFractionalSeconds] }
        return f
    }
    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    private static func number(_ v: Double, _ digits: Int) -> String { String(format: "%.\(digits)f", v) }

    public func data() -> Data {
        let f = Self.formatter()
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx version=\"1.1\" creator=\"MO'S\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n"
        for w in waypoints { s += "<wpt lat=\"\(Self.number(w.lat, 7))\" lon=\"\(Self.number(w.lon, 7))\"><name>\(Self.escape(w.name))</name></wpt>\n" }
        if !points.isEmpty {
            s += "<trk><name>\(Self.escape(name))</name><trkseg>\n"
            for p in points {
                s += "<trkpt lat=\"\(Self.number(p.lat, 7))\" lon=\"\(Self.number(p.lon, 7))\">"
                if let a = p.alt { s += "<ele>\(Self.number(a, 1))</ele>" }
                if p.time > 0 { s += "<time>\(f.string(from: Date(timeIntervalSince1970: p.time)))</time>" }
                s += "</trkpt>\n"
            }
            s += "</trkseg></trk>\n"
        }
        return Data((s + "</gpx>\n").utf8)
    }

    public static func parse(_ data: Data) -> GPXFile? {
        let d = Reader()
        let x = XMLParser(data: data)
        x.shouldResolveExternalEntities = false
        x.delegate = d
        guard x.parse(), d.sawGPX else { return nil }
        return d.file
    }

    public static func csv(_ points: [GeoPoint]) -> String {
        var s = "time;lat;lon;alt_m;speed_ms;accuracy_m\n"
        for p in points {
            s += "\(number(p.time, 3));\(number(p.lat, 7));\(number(p.lon, 7));\(p.alt.map { number($0, 1) } ?? "");\(number(p.speed, 2));\(number(p.accuracy, 1))\n"
        }
        return s
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var file = GPXFile(), sawGPX = false
        private var text = "", point: GeoPoint?, waypoint: Waypoint?
        private let plain = GPXFile.formatter(), fraction = GPXFile.formatter(true)

        func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
            text = ""
            if e == "gpx" { sawGPX = true }
            guard ["trkpt", "rtept", "wpt"].contains(e), let lat = a["lat"].flatMap(Double.init), let lon = a["lon"].flatMap(Double.init),
                  abs(lat) <= 90, abs(lon) <= 180 else { return }
            if e == "wpt" { waypoint = Waypoint(name: "", lat: lat, lon: lon) } else { point = GeoPoint(lat: lat, lon: lon, time: 0) }
        }
        func parser(_ parser: XMLParser, foundCharacters s: String) { text += s }
        func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch e {
            case "ele": point?.alt = Double(t)
            case "time": if let d = plain.date(from: t) ?? fraction.date(from: t) { point?.time = d.timeIntervalSince1970 }
            case "name": if waypoint != nil { waypoint?.name = t } else if file.name.isEmpty, point == nil { file.name = t }
            case "trkpt", "rtept": if let p = point { file.points.append(p) }; point = nil
            case "wpt": if let w = waypoint { file.waypoints.append(w) }; waypoint = nil
            default: break
            }
            text = ""
        }
    }
}
