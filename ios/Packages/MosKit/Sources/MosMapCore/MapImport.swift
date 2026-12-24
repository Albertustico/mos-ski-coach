import Foundation

/// Puts a new map file in the place of an old one. The new file is copied beside the old one, checked there with the
/// reader that will load it, and only then swapped in. After any failure or a cancelled task the old file is unchanged.
public enum MapImport {
    public enum Problem: Error, Equatable, Sendable { case empty, tooLarge }

    private static let prefix = ".import-"

    /// `check` gets the finished copy and throws if the app could not use it. Its result is returned after the swap.
    public static func install<T>(_ source: URL, as target: URL, limit: Int, check: (URL) throws -> T) throws -> T {
        let fm = FileManager.default, folder = target.deletingLastPathComponent()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // left behind if the app was closed during an import
        for old in try fm.contentsOfDirectory(atPath: folder.path) where old.hasPrefix(prefix) {
            try? fm.removeItem(at: folder.appendingPathComponent(old))
        }
        let data = try Data(contentsOf: source, options: .mappedIfSafe)
        guard !data.isEmpty else { throw Problem.empty }
        guard data.count <= limit else { throw Problem.tooLarge }
        try Task.checkCancellation()
        let copy = folder.appendingPathComponent(prefix + UUID().uuidString)
        defer { try? fm.removeItem(at: copy) }      // after the swap there is nothing left to remove
        try data.write(to: copy)
        let result = try check(copy)
        try Task.checkCancellation()
        try swap(copy, into: target)
        return result
    }

    /// Swaps the file in one step. If that fails, the old one is still there.
    public static func swap(_ new: URL, into target: URL) throws {
        if FileManager.default.fileExists(atPath: target.path) {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: new)
        } else {
            try FileManager.default.moveItem(at: new, to: target)
        }
    }
}
