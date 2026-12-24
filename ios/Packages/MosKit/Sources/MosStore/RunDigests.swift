#if os(iOS)
import Foundation
import MosCoachCore
import MosFusion
import SwiftData

/// The `RunDigest` of every stored run, made once while the app is open. The turns of a stored run never change; with another score
/// version in its summary the run is read again.
@MainActor
public enum RunDigests {
    private struct Known: Sendable { let version: String?; let digest: RunDigest }
    private static var known = [PersistentIdentifier: Known]()

    private static func isMissing(_ run: Run) -> Bool {
        guard let k = known[run.persistentModelID] else { return true }
        return k.version != run.summary.scoreVersion
    }

    /// Reads the turns of the run here and now if `prepare` has not done it.
    public static func of(_ run: Run) -> RunDigest {
        let id = run.persistentModelID, version = run.summary.scoreVersion
        if let k = known[id], k.version == version { return k.digest }
        let digest = RunDigest(stored: run.turns.map { ($0.start, $0.metricsData) }, scoreVersion: version)
        known[id] = Known(version: version, digest: digest)
        return digest
    }

    /// Number of style segments, 0 if the run has no technique values. Cheap enough for a list of a whole season that is being drawn.
    public static func segmentCount(_ run: Run) -> Int { run.summary.rated ? of(run).segments.count : 0 }

    /// Reads what is missing away from the main thread, with a context of its own. A season has more than 100000 turns, which would stop
    /// the app for seconds. What it does not find, for example a run that is not saved yet, is left to `of`.
    public static func prepare(_ runs: [Run]) async {
        // with the phone alone or with a gap there are no segments and no trophies for technique
        let missing = runs.filter { run in
            let s = run.summary
            return s.phone == nil && s.hasGap != true && s.countsInTotals && isMissing(run)
        }.sorted { $0.start < $1.start }
        // in parts, so that a cancelled task keeps what it has
        for part in stride(from: 0, to: missing.count, by: block) {
            if Task.isCancelled { return }
            let made = await read(Array(missing[part..<min(part + block, missing.count)])) { run in
                let version = run.summary.scoreVersion
                return Known(version: version, digest: RunDigest(stored: run.turns.map { ($0.start, $0.metricsData) }, scoreVersion: version))
            }
            for (id, digest) in made { known[id] = digest }
        }
    }

    /// The turns of each run in order of time, read away from the main thread and not kept. nil if the task was cancelled.
    public static func turns(_ runs: [Run]) async -> [PersistentIdentifier: [TurnMetrics]]? {
        let sorted = runs.sorted { $0.start < $1.start }
        var all = [PersistentIdentifier: [TurnMetrics]]()
        for part in stride(from: 0, to: sorted.count, by: block) {
            if Task.isCancelled { return nil }
            for (id, turns) in await read(Array(sorted[part..<min(part + block, sorted.count)]), { decoded($0) }) { all[id] = turns }
        }
        for run in sorted where all[run.persistentModelID] == nil { all[run.persistentModelID] = decoded(run) }
        return all
    }

    /// Runs at a time, so that the records of a season never lie in memory as a whole.
    private static let block = 20

    nonisolated private static func decoded(_ run: Run) -> [TurnMetrics] {
        let decoder = JSONDecoder()
        return run.turns.compactMap { try? decoder.decode(TurnMetrics.self, from: $0.metricsData) }.sorted { $0.start < $1.start }
    }

    /// `runs`: in order of time. A run that is not saved yet is missing in the result.
    private static func read<T: Sendable>(_ runs: [Run], _ make: @escaping @Sendable (Run) -> T) async -> [(PersistentIdentifier, T)] {
        guard let from = runs.first?.start, let to = runs.last?.start, let container = runs.first?.modelContext?.container else { return [] }
        let ids = Set(runs.map(\.persistentModelID))
        return await Task.detached(priority: .userInitiated) {
            let context = ModelContext(container)
            var wanted = FetchDescriptor<Run>(predicate: #Predicate { $0.start >= from && $0.start <= to })
            wanted.relationshipKeyPathsForPrefetching = [\.turns]
            return ((try? context.fetch(wanted)) ?? []).filter { ids.contains($0.persistentModelID) }.map { ($0.persistentModelID, make($0)) }
        }.value
    }
}
#endif
