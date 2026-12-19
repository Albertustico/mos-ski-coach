import Foundation

/// Fills the tokens of maps/mos_style.json. Pure, so it is tested without MapLibre.
public enum StyleBuilder {
    public struct Files: Sendable {
        public var base: URL            // detailed SkiWelt base map, zoom 0-15
        public var austria: URL?        // downloaded base map, zoom 0-12
        public var ski: URL
        public var contours: URL
        public init(base: URL, austria: URL?, ski: URL, contours: URL) {
            self.base = base; self.austria = austria; self.ski = ski; self.contours = contours
        }
    }

    /// MapLibre expects the complete file URL after the scheme: pmtiles://file:///...
    public static func pmtiles(_ file: URL) -> String { "pmtiles://" + file.absoluteString }

    public static func build(template: Data, files: Files, glyphs: String) throws -> Data {
        var text = String(decoding: template, as: UTF8.self)
        let tokens = ["{{BASE_PMTILES}}": pmtiles(files.base), "{{SKI_PMTILES}}": pmtiles(files.ski),
                      "{{CONTOURS_PMTILES}}": pmtiles(files.contours), "{{GLYPHS}}": glyphs]
        for (token, value) in tokens { text = text.replacingOccurrences(of: token, with: value) }
        guard let austria = files.austria else { return Data(text.utf8) }

        // With the Austria map every base layer is drawn twice: coarse first, SkiWelt details on top.
        guard var style = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              var sources = style["sources"] as? [String: Any],
              let layers = style["layers"] as? [[String: Any]] else { throw CocoaError(.fileReadCorruptFile) }
        sources["base_at"] = ["type": "vector", "url": pmtiles(austria)]
        style["sources"] = sources
        style["layers"] = layers.flatMap { layer -> [[String: Any]] in
            guard layer["source"] as? String == "base", let id = layer["id"] as? String else { return [layer] }
            var copy = layer
            copy["id"] = id + "_at"
            copy["source"] = "base_at"
            return [copy, layer]
        }
        return try JSONSerialization.data(withJSONObject: style)
    }
}
