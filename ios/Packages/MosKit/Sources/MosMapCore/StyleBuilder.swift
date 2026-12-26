import Foundation

/// Fills the tokens of maps/mos_style.json. Pure, so it is tested without MapLibre.
public enum StyleBuilder {
    /// nil means that the file is missing or damaged. The map then leaves out its layers.
    public struct Files: Sendable {
        public var base: URL?           // detailed SkiWelt base map, zoom 0-15
        public var austria: URL?        // downloaded base map, zoom 0-12
        public var ski: URL?
        public var contours: URL?
        /// The SkiWelt contours of the app, drawn as well when `contours` is an imported Austria file: that one need not
        /// cover all of the SkiWelt.
        public var detailContours: URL?
        public init(base: URL?, austria: URL?, ski: URL?, contours: URL?, detailContours: URL? = nil) {
            self.base = base; self.austria = austria; self.ski = ski; self.contours = contours; self.detailContours = detailContours
        }
    }

    public enum Failure: Error, Equatable { case notOffline(String) }

    /// MapLibre expects the complete file URL after the scheme: pmtiles://file:///...
    public static func pmtiles(_ file: URL) -> String { "pmtiles://" + file.absoluteString }

    /// Dark colours of the template and their counterparts on a white map.
    private static let day = ["#0F141B": "#F9FAFC", "#12201A": "#E3EDF0", "#0A2A3A": "#9DDFF7",
                              "#2A3646": "#E5E9EC", "#3C4B60": "#CEDCE4", "#232B36": "#D9D5C9",
                              "#1B222C": "#EAE5E1", "#FFFFFF": "#384657", "#090B0E": "#FEFEFE", "#AAB7C5": "#677888"]

    private static let paleSki: [String: (opacity: Double, widths: [(zoom: Int, width: Double)])] = [
        "runs": (0.4, [(8, 0.5), (13, 1.6), (16, 3.5)]),
    ]

    public static func build(template: Data, files: Files, glyphs: String, daylight: Bool = false, fullPistes: Bool = false) throws -> Data {
        var text = String(decoding: template, as: UTF8.self)
        if daylight { for (from, to) in day { text = text.replacingOccurrences(of: from, with: to) } }
        text = text.replacingOccurrences(of: "{{GLYPHS}}", with: glyphs)
        guard var style = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              var sources = style["sources"] as? [String: Any],
              var layers = style["layers"] as? [[String: Any]] else { throw CocoaError(.fileReadCorruptFile) }

        for (name, file) in [("base", files.base), ("ski", files.ski), ("contours", files.contours)] {
            if let file { sources[name] = ["type": "vector", "url": pmtiles(file)] }
        }
        // With the Austria map every base layer is drawn twice: coarse first, SkiWelt details on top.
        if let austria = files.austria {
            sources["base_at"] = ["type": "vector", "url": pmtiles(austria)]
            layers = layers.flatMap { layer -> [[String: Any]] in
                guard layer["source"] as? String == "base", let id = layer["id"] as? String else { return [layer] }
                var copy = layer
                copy["id"] = id + "_at"
                copy["source"] = "base_at"
                return [copy, layer]
            }
        }
        if let detail = files.detailContours, files.contours != nil {
            sources["contours_sw"] = ["type": "vector", "url": pmtiles(detail)]
            layers = layers.flatMap { layer -> [[String: Any]] in
                guard layer["source"] as? String == "contours", let id = layer["id"] as? String else { return [layer] }
                var copy = layer
                copy["id"] = id + "_sw"
                copy["source"] = "contours_sw"
                return [layer, copy]
            }
        }
        for (name, file) in [("base", files.base), ("ski", files.ski), ("contours", files.contours)] where file == nil {
            sources[name] = nil
            layers.removeAll { $0["source"] as? String == name }
        }
        for i in layers.indices where ["track", "track_open"].contains(layers[i]["id"] as? String) {
            var paint = layers[i]["paint"] as? [String: Any] ?? [:]
            paint["line-color"] = TrackScale.expression(daylight: daylight)
            layers[i]["paint"] = paint
        }
        // The white edge makes black pistes visible on the dark map. By day it became dark, and they looked almost twice as wide as the others.
        if daylight { layers.removeAll { $0["id"] as? String == "runs_halo" } }
        // On the white map the pistes are pale, thin background, as in the reference. Where they are what one looks at
        // (resorts and pistes) they keep their full colour, which tells the difficulty.
        if daylight && !fullPistes {
            for i in layers.indices {
                guard let id = layers[i]["id"] as? String, let pale = paleSki[id] else { continue }
                var paint = layers[i]["paint"] as? [String: Any] ?? [:]
                paint["line-opacity"] = pale.opacity
                paint["line-width"] = ["interpolate", ["linear"], ["zoom"]] + pale.widths.flatMap { [$0.zoom, $0.width] as [Any] }
                layers[i]["paint"] = paint
            }
        }
        style["sources"] = sources
        style["layers"] = layers
        try requireOffline(style)
        return try JSONSerialization.data(withJSONObject: style, options: .sortedKeys)
    }

    /// The map has to work in airplane mode, so a style that names a server is an error and not a fallback.
    static func requireOffline(_ value: Any) throws {
        if let text = value as? String {
            let t = text.lowercased()
            if t.hasPrefix("http:") || t.hasPrefix("https:") || t.hasPrefix("mapbox:") || t.contains("://http") {
                throw Failure.notOffline(text)
            }
        } else if let list = value as? [Any] {
            for v in list { try requireOffline(v) }
        } else if let map = value as? [String: Any] {
            for v in map.values { try requireOffline(v) }
        }
    }
}

/// One colour scale for the map and the 3-D track: edge angle in degrees or speed in km/h, both from 0 to 70.
public enum TrackScale {
    public static let night: [(value: Double, rgb: UInt32)] = [(0, 0x3A4A5E), (30, 0x0EA5E9), (50, 0x38BDF8), (70, 0xE0F5FF)]
    public static let day: [(value: Double, rgb: UInt32)] = [(0, 0x8CCBEB), (30, 0x2196D9), (50, 0x0D5FC7), (70, 0x141B4D)]
    /// Position measured, value not.
    public static let unknown: UInt32 = 0x9AA5B1

    static func hex(_ rgb: UInt32) -> String {
        let s = String(rgb, radix: 16, uppercase: true)
        return "#" + String(repeating: "0", count: 6 - s.count) + s
    }

    static func expression(daylight: Bool) -> [Any] {
        var ramp: [Any] = ["interpolate", ["linear"], ["get", "ea"]]
        for s in daylight ? day : night { ramp += [s.value, hex(s.rgb)] as [Any] }
        return ["case", ["has", "ea"], ramp, hex(unknown)]
    }

    public static func colour(_ value: Double?, daylight: Bool) -> UInt32 {
        guard let value, value.isFinite else { return unknown }
        let stops = daylight ? day : night
        guard let next = stops.firstIndex(where: { $0.value >= value }) else { return stops[stops.count - 1].rgb }
        guard next > 0 else { return stops[0].rgb }
        let a = stops[next - 1], b = stops[next], f = (value - a.value) / (b.value - a.value)
        return [16, 8, 0].reduce(0) { sum, shift in
            let x = Double(a.rgb >> UInt32(shift) & 0xFF), y = Double(b.rgb >> UInt32(shift) & 0xFF)
            return sum | UInt32((x + (y - x) * f).rounded()) << UInt32(shift)
        }
    }
}
