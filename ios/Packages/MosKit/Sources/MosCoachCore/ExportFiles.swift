import Foundation

/// The temporary files Alto hands out or copies in. Every one gets a folder of its own, so a file that was handed out is
/// never written again. Only what lies in `root` is ever deleted: originals, Photos and saved exports are never touched.
public struct ExportFiles: Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        /// Files made for sharing.
        case export
        /// Copies of the raw data journal. They hold the location and go when the raw data is deleted.
        case journal
        /// Videos copied in to be looked at.
        case video
        /// Copies of files from another iPhone while they are taken over.
        case transfer
    }

    public struct NotDeleted: LocalizedError, Equatable {
        public let names: [String]
        public var errorDescription: String? {
            "\(names.count == 1 ? "A temporary file" : "\(names.count) temporary files") could not be deleted: \(names.joined(separator: ", "))"
        }
    }

    public struct NotOwn: LocalizedError, Equatable {
        public let name: String
        public var errorDescription: String? { "\(name) is not a temporary file of Alto and stays." }
    }

    public let root: URL
    public init(root: URL) { self.root = root.standardizedFileURL }
    public static let shared = ExportFiles(root: FileManager.default.temporaryDirectory.appendingPathComponent("AltoExports", isDirectory: true))

    private func folder(_ kind: Kind) -> URL { root.appendingPathComponent(kind.rawValue, isDirectory: true) }

    /// A new path that nothing else uses, with the time in its name. Nothing is written yet.
    public func reserve(_ stem: String, extension ext: String, kind: Kind, at date: Date = Date()) throws -> URL {
        let id = UUID().uuidString
        let dir = folder(kind).appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMdd-HHmmss"
        let name = "\(stem)-\(format.string(from: date))-\(id.prefix(6))"
        return dir.appendingPathComponent(ext.isEmpty ? name : "\(name).\(ext)")
    }

    /// One snapshot of one or more files. Either all of them are written or none is left.
    public func write(_ files: [(stem: String, extension: String, data: Data)], kind: Kind = .export, at date: Date = Date()) throws -> [URL] {
        var made = [URL]()
        do {
            for f in files {
                let url = try reserve(f.stem, extension: f.extension, kind: kind, at: date)
                made.append(url)
                try f.data.write(to: url, options: .atomic)
            }
        } catch {
            for url in made { try? remove(url) }        // the write error is what the rider has to see
            throw error
        }
        return made
    }

    /// A copy of a file from outside. The original stays where it is.
    public func copy(_ source: URL, stem: String, kind: Kind) throws -> URL {
        let url = try reserve(stem, extension: source.pathExtension, kind: kind)
        do { try FileManager.default.copyItem(at: source, to: url) } catch {
            try? remove(url)
            throw error
        }
        return url
    }

    /// The parts of the path. iOS names the temporary folder with and without "/private" in front, depending on who asks.
    private static func parts(_ url: URL) -> [String] {
        let all = url.standardizedFileURL.pathComponents
        return all.starts(with: ["/", "private", "var"]) ? ["/"] + all.dropFirst(2) : all
    }
    /// What comes after `root`, nil for a file from elsewhere.
    private func inside(_ url: URL) -> [String]? {
        let own = Self.parts(root), all = Self.parts(url)
        return all.count > own.count && all.starts(with: own) ? Array(all.dropFirst(own.count)) : nil
    }

    public func owns(_ url: URL) -> Bool { inside(url) != nil }

    /// Removes one temporary file and its folder. Throws for a file from elsewhere. A file that is gone already is no error.
    public func remove(_ url: URL) throws {
        // exactly root/kind/id/name
        guard let parts = inside(url), parts.count == 3, Kind(rawValue: parts[0]) != nil else { throw NotOwn(name: url.lastPathComponent) }
        try delete(url.standardizedFileURL.deletingLastPathComponent())
    }

    /// Removes everything of these kinds, except `keeping`. What cannot be deleted is named, the rest still goes.
    public func removeAll(_ kinds: [Kind] = Kind.allCases, keeping: URL? = nil) throws {
        var failed = [String]()
        let kept = keeping?.standardizedFileURL.deletingLastPathComponent().lastPathComponent
        for kind in kinds {
            let dir = folder(kind)
            guard FileManager.default.fileExists(atPath: dir.path) else { continue }
            for name in try FileManager.default.contentsOfDirectory(atPath: dir.path) where name != kept {
                do { try delete(dir.appendingPathComponent(name)) } catch { failed.append("\(kind.rawValue)/\(name)") }
            }
        }
        if !failed.isEmpty { throw NotDeleted(names: failed.sorted()) }
    }

    private func delete(_ url: URL) throws {
        do { try FileManager.default.removeItem(at: url) } catch {
            if FileManager.default.fileExists(atPath: url.path) { throw NotDeleted(names: [url.lastPathComponent]) }
        }
    }

    // MARK: at the start of the app

    /// What is left directly in the temporary folder: journal copies of earlier versions and rendered videos that a crash
    /// kept from being removed. Only their exact names, camera recordings stay.
    static func removeLeftovers(in folder: URL) throws {
        func made(_ name: String, _ prefix: String, _ suffix: String) -> Bool {
            name.hasPrefix(prefix) && name.hasSuffix(suffix) && UUID(uuidString: String(name.dropFirst(prefix.count).dropLast(suffix.count))) != nil
        }
        var failed = [String]()
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path)
        where made(name, "Mos-", ".sqlite") || made(name, "mos_", ".mp4") || ["mos_export.json", "mos_crew.json"].contains(name) {
            do { try FileManager.default.removeItem(at: folder.appendingPathComponent(name)) } catch { failed.append(name) }
        }
        if !failed.isEmpty { throw NotDeleted(names: failed.sorted()) }
    }

    /// Whatever an earlier start of the app handed out or copied in can no longer be open. Returns what to tell the rider.
    public static let problemAtLaunch: String = {
        var problems = [String]()
        do { try shared.removeAll() } catch { problems.append(error.localizedDescription) }
        do { try removeLeftovers(in: FileManager.default.temporaryDirectory) } catch { problems.append(error.localizedDescription) }
        return problems.joined(separator: " ")
    }()
}
