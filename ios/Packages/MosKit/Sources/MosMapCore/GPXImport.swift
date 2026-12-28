import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// A track from a GPX file of another device or app. It is only drawn on the map. It is no run: nothing in it counts for
/// scores, totals, records or Health.
public struct ImportedTrack: Codable, Equatable, Identifiable, Sendable {
    public struct Point: Codable, Equatable, Sendable {
        public var lat, lon: Double
        public init(lat: Double, lon: Double) { self.lat = lat; self.lon = lon }
    }
    public var id: UUID
    public var name: String
    /// First time stamp in the file, nil without one.
    public var date: Date?
    /// Unbroken stretches. No line is drawn from one to the next.
    public var segments: [[Point]]
    public init(id: UUID = UUID(), name: String, date: Date?, segments: [[Point]]) {
        self.id = id; self.name = name; self.date = date; self.segments = segments
    }
    public var validForImport: Bool {
        guard name.count <= 60, !segments.isEmpty, pointCount <= GPXImport.mostPoints else { return false }
        return segments.allSatisfy { line in
            line.count >= 2 && line.allSatisfy { (-90...90).contains($0.lat) && (-180...180).contains($0.lon) && ($0.lat != 0 || $0.lon != 0) }
        }
    }
    public var pointCount: Int { segments.reduce(0) { $0 + $1.count } }
}

public enum GPXImport {
    public static let mostBytes = 20_000_000
    public static let mostPoints = 200_000

    public enum Refusal: Error, Equatable, LocalizedError {
        case tooLarge, notGPX, empty, tooManyPoints
        public var errorDescription: String? {
            switch self {
            case .tooLarge: "The file is larger than 20 MB."
            case .notGPX: "This is not a readable GPX file."
            case .empty: "The file holds no track with at least two positions."
            case .tooManyPoints: "The track has more than 200,000 positions."
            }
        }
    }

    /// Tracks and routes. `name` is used if the file has none.
    public static func read(_ data: Data, name: String, id: UUID = UUID()) throws -> ImportedTrack {
        guard data.count <= mostBytes else { throw Refusal.tooLarge }
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        let whole = parser.parse()
        if reader.tooMany { throw Refusal.tooManyPoints }
        guard whole, reader.isGPX else { throw Refusal.notGPX }
        reader.close()
        guard !reader.segments.isEmpty else { throw Refusal.empty }
        let title = reader.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return ImportedTrack(id: id, name: String((title.isEmpty ? name : title).prefix(60)), date: reader.date, segments: reader.segments)
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var isGPX = false, tooMany = false
        var segments = [[ImportedTrack.Point]]()
        var name = "", date: Date?
        private var open = [ImportedTrack.Point]()
        private var count = 0, dated = false, path = [String](), text = ""

        /// A stretch of one point is no line.
        func close() {
            if open.count > 1 { segments.append(open) }
            open = []
        }

        func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            if path.isEmpty { isGPX = element == "gpx" }
            path.append(element)
            text = ""
            switch element {
            case "trkseg", "rte": close()
            case "trkpt", "rtept":
                guard let lat = attributes["lat"].flatMap(Double.init), let lon = attributes["lon"].flatMap(Double.init),
                      abs(lat) <= 90, abs(lon) <= 180, lat != 0 || lon != 0 else { close(); return }
                count += 1
                if count > GPXImport.mostPoints { tooMany = true; parser.abortParsing(); return }
                open.append(.init(lat: lat, lon: lon))
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { if text.count < 200 { text += string } }

        func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
            path.removeLast()
            let parent = path.last
            if element == "name", name.isEmpty, parent == "trk" || parent == "rte" || parent == "metadata" { name = text }
            if element == "time", !dated, parent == "trkpt" || parent == "rtept" {
                dated = true        // a file with unreadable times would otherwise try all of them
                let stamp = text.trimmingCharacters(in: .whitespacesAndNewlines)
                let plain = ISO8601DateFormatter(), fraction = ISO8601DateFormatter()
                fraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                date = plain.date(from: stamp) ?? fraction.date(from: stamp)
            }
            if element == "trkseg" || element == "rte" { close() }
        }
    }
}

/// Imported tracks, one file each. A file that cannot be read is left alone and not listed.
public struct ImportedTracks: Sendable {
    public static let most = 100
    public let folder: URL
    public init(folder: URL) { self.folder = folder }
    public static var app: ImportedTracks {
        ImportedTracks(folder: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ImportedTracks", isDirectory: true))
    }

    public enum Refusal: Error, Equatable, LocalizedError {
        case full, known
        public var errorDescription: String? {
            switch self {
            case .full: "100 tracks are imported already. Remove one first."
            case .known: "This track is imported already."
            }
        }
    }

    public func all() -> [ImportedTrack] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(ImportedTrack.self, from: $0) } }
            .filter { $0.validForImport }
            .sorted { ($0.date ?? .distantPast, $0.name) > ($1.date ?? .distantPast, $1.name) }
    }

    public func add(_ track: ImportedTrack) throws {
        guard track.validForImport else { throw CocoaError(.fileReadCorruptFile) }
        let have = all()
        guard have.count < Self.most else { throw Refusal.full }
        guard !have.contains(where: { $0.segments == track.segments }) else { throw Refusal.known }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard !have.contains(where: { $0.id == track.id }) else { throw CocoaError(.fileWriteFileExists) }
        // Publish only the completed file. A simultaneous import or an unreadable old file wins.
        let staged = folder.appendingPathComponent(UUID().uuidString + ".pending")
        try JSONEncoder().encode(track).write(to: staged, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: staged) }
        try FileManager.default.linkItem(at: staged, to: file(track.id))
    }

    public func remove(_ id: UUID) throws { try FileManager.default.removeItem(at: file(id)) }

    private func file(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".json") }
}
