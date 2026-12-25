import Foundation

/// Runs the rider has marked, kept beside the database so that its schema stays as it is.
public struct RunBookmarks: Codable, Equatable, Sendable {
    private var keys: Set<String> = []
    public init() {}

    /// Runs saved before run IDs existed are known by their start time.
    static func key(_ run: RunMark) -> String {
        run.id?.uuidString ?? "t\(Int((run.start.timeIntervalSinceReferenceDate * 1000).rounded()))"
    }
    public func contains(_ run: RunMark) -> Bool { keys.contains(Self.key(run)) }
    public mutating func toggle(_ run: RunMark) {
        if keys.remove(Self.key(run)) == nil { keys.insert(Self.key(run)) }
    }
    public mutating func forget(_ run: RunMark) { keys.remove(Self.key(run)) }
    /// Everything marked in one of both. nil if one cannot be read.
    static func joined(_ a: Data, _ b: Data) -> Data? {
        guard var all = try? JSONDecoder().decode(Self.self, from: a), let more = try? JSONDecoder().decode(Self.self, from: b) else { return nil }
        all.keys.formUnion(more.keys)
        return try? JSONEncoder().encode(all)
    }
    public var isEmpty: Bool { keys.isEmpty }
}
