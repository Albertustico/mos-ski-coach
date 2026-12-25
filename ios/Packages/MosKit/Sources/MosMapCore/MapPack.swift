import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Map files that only fit together: the piste tiles, the lines the recording uses and the names must come from the
/// same data. A pack is these files and `alto_pack.json`, which names them with size and SHA-256 (maps/make_pack.py).
/// It becomes active as a whole or not at all; the pack before it stays until then. The hashes show damage, not who
/// made the files.
public struct MapPack: Codable, Equatable, Sendable {
    public struct File: Codable, Equatable, Sendable {
        public var name: String
        public var size: Int
        public var sha256: String
        public init(name: String, size: Int, sha256: String) { self.name = name; self.size = size; self.sha256 = sha256 }
    }
    public var schema: Int
    public var revision: String
    public var files: [File]
    public init(schema: Int = 1, revision: String, files: [File]) { self.schema = schema; self.revision = revision; self.files = files }

    public static let manifest = "alto_pack.json"
    public static let names: Set<String> = ["ski_at.pmtiles", "ski_lines_at.json", "ski_index_at.json"]
    static let limit = 100_000_000      // bytes per file, the national ski files are below 5 MB each

    public enum Problem: Error, Equatable, Sendable { case manifest, missing(String), damaged(String) }

    /// Manifest of a pack that this app can use.
    public static func read(_ data: Data) throws -> MapPack {
        guard let pack = try? JSONDecoder().decode(MapPack.self, from: data), pack.schema == 1,
              !pack.revision.isEmpty, pack.revision.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
              pack.files.count == names.count, Set(pack.files.map(\.name)) == names,
              pack.files.allSatisfy({ $0.size > 0 && $0.size <= limit }) else { throw Problem.manifest }
        return pack
    }

    private static func folder(_ maps: URL) -> URL { maps.appendingPathComponent("pack", isDirectory: true) }
    private static func pointer(_ maps: URL) -> URL { folder(maps).appendingPathComponent("active") }

    private static func activeFolder(_ maps: URL) -> URL? {
        guard let name = try? String(contentsOf: pointer(maps), encoding: .utf8), !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else { return nil }
        return folder(maps).appendingPathComponent(name, isDirectory: true)
    }

    /// A file of the active pack, nil without one.
    public static func file(_ name: String, in maps: URL) -> URL? {
        guard let url = activeFolder(maps)?.appendingPathComponent(name), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// Back to the maps of the app, for an import of a single file that would otherwise stay hidden behind the pack.
    public static func deactivate(in maps: URL) { try? FileManager.default.removeItem(at: pointer(maps)) }

    /// `sources`: the selected files, the manifest among them. `check` gets each finished copy and throws if the app
    /// could not read it.
    @discardableResult
    public static func install(_ sources: [URL], in maps: URL, check: (URL) throws -> Void) throws -> MapPack {
        let fm = FileManager.default
        let byName = Dictionary(sources.map { ($0.lastPathComponent, $0) }, uniquingKeysWith: { a, _ in a })
        guard let list = byName[manifest] else { throw Problem.missing(manifest) }
        let pack = try read(Data(contentsOf: list))
        let root = folder(maps)
        // a new folder every time, so nothing that is in use is written to
        let name = pack.revision + "-" + UUID().uuidString.prefix(8)
        let new = root.appendingPathComponent(name, isDirectory: true)
        try fm.createDirectory(at: new, withIntermediateDirectories: true)
        var done = false
        defer { if !done { try? fm.removeItem(at: new) } }
        for file in pack.files {
            guard let source = byName[file.name] else { throw Problem.missing(file.name) }
            let data = try Data(contentsOf: source, options: .mappedIfSafe)
            guard data.count == file.size, matches(data, file.sha256) else { throw Problem.damaged(file.name) }
            let copy = new.appendingPathComponent(file.name)
            try data.write(to: copy)
            do { try check(copy) } catch { throw Problem.damaged(file.name) }
            try Task.checkCancellation()
        }
        let old = activeFolder(maps)
        try Data(name.utf8).write(to: pointer(maps), options: .atomic)     // the one step that switches
        done = true
        // Left over from a switch back to the maps of the app or from an app that was closed during an install. The pack
        // used until now stays, a map that is open may still read it.
        let keep = [name, old?.lastPathComponent, pointer(maps).lastPathComponent]
        for entry in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where !keep.contains(entry) {
            try? fm.removeItem(at: root.appendingPathComponent(entry))
        }
        return pack
    }

    /// Where the platform has no CryptoKit (tests on Linux) only the size is compared.
    private static func matches(_ data: Data, _ sha256: String) -> Bool {
        #if canImport(CryptoKit)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == sha256.lowercased()
        #else
        return sha256.count == 64
        #endif
    }
}
