import Foundation

/// "Delete all Alto data". The tap only leaves a note; the files go at the next start, before anything is loaded. So nothing
/// that is still running, for example a photo import, can bring data back.
///
/// Only folders of the app are touched. Originals in Photos or Files, exports saved elsewhere and Apple Health stay.
public struct DataErasure: Sendable {
    /// Application Support: database, journal, day photos, notes.
    public let support: URL
    public let temporary: URL

    public init(support: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
                temporary: URL = FileManager.default.temporaryDirectory) {
        self.support = support; self.temporary = temporary
    }

    /// Downloaded maps and imported voice recordings say nothing about the rider and take long to bring back.
    public static let kept: Set<String> = ["VoicePacks", "maps"]
    private static let note = "erase.pending"
    private var noteFile: URL { support.appendingPathComponent(Self.note) }

    public var isRequested: Bool { FileManager.default.fileExists(atPath: noteFile.path) }

    public func request() throws {
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try Data().write(to: noteFile, options: .atomic)
    }

    /// Takes the request back, before the next start or after a deletion that could not finish.
    public func cancel() throws {
        if isRequested { try FileManager.default.removeItem(at: noteFile) }
    }

    /// Call before the database, the journal or any setting is read. Does nothing without a request.
    /// Returns what could not be deleted. Then the note stays, `settings` is not cleared and the app must not load its data.
    public func perform(clearSettings: () -> Void) -> [String] {
        guard isRequested else { return [] }
        var failed = [String]()
        for (folder, kept) in [(support, Self.kept.union([Self.note])), (temporary, Set<String>())] {
            guard FileManager.default.fileExists(atPath: folder.path) else { continue }
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
                failed.append(folder.lastPathComponent)
                continue
            }
            for name in names where !kept.contains(name) {
                // a link is removed itself, never what it points to
                do { try FileManager.default.removeItem(at: folder.appendingPathComponent(name)) } catch { failed.append(name) }
            }
        }
        guard failed.isEmpty else { return failed.sorted() }
        clearSettings()
        do { try cancel() } catch { return [Self.note] }
        return []
    }
}
