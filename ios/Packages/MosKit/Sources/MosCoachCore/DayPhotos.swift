import Foundation

/// Photos the rider adds to a ski day. They are copies inside the app, one folder per day, and nothing is uploaded.
public struct DayPhotos: Sendable {
    public let root: URL
    public init(root: URL = DayPhotos.standard) { self.root = root }

    public static var standard: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DayPhotos", isDirectory: true)
    }

    private func folder(_ date: Date, _ zone: TimeZone) -> URL { root.appendingPathComponent(SkiDayBook.key(date, zone), isDirectory: true) }

    /// Oldest first. A day without photos has no folder.
    public func list(_ date: Date, _ zone: TimeZone = .current) -> [URL] {
        let folder = folder(date, zone)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".photo") }.sorted().map { folder.appendingPathComponent($0) }
    }

    /// `added` only orders the photos of a day.
    @discardableResult
    public func add(_ data: Data, on date: Date, added: Date = Date(), _ zone: TimeZone = .current) throws -> URL {
        guard !data.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        let folder = folder(date, zone)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = String(format: "%013.0f", max(0, added.timeIntervalSince1970 * 1000))
        let url = folder.appendingPathComponent("\(stamp)-\(UUID().uuidString).photo")
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Only files of this store can be removed.
    public func remove(_ url: URL) throws {
        guard url.pathExtension == "photo", url.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path
        else { throw CocoaError(.fileWriteNoPermission) }
        try FileManager.default.removeItem(at: url)
    }
}
