#if os(iOS)
import Foundation
import MosCoachCore
import MosFusion
import SwiftData

/// The `RunDigest` of every stored run, made once while the app is open. The turns of a stored run never change; with another score
/// version in its summary the run is read again.
@MainActor
public enum RunDigests {
    private struct Known { let version: String?; let digest: RunDigest }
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

    /// Reads what is missing away from the main thread, with a context of its own. A season has more than 100000 turns, which would stop
    /// the app for seconds. What it does not find, for example a run that is not saved yet, is left to `of`.
    public static func prepare(_ runs: [Run]) async {
        // with the phone alone or with a gap there are no segments and no trophies for technique
        let missing = runs.filter { run in
            let s = run.summary
            return s.phone == nil && s.hasGap != true && s.countsInTotals && isMissing(run)
        }.sorted { $0.start < $1.start }
        guard let container = missing.first?.modelContext?.container else { return }
        // in parts, so that a season never lies in memory as a whole and a cancelled task keeps what it has
        for part in stride(from: 0, to: missing.count, by: 20) {
            if Task.isCancelled { return }
            let some = missing[part..<min(part + 20, missing.count)]
            let ids = Set(some.map(\.persistentModelID)), from = some.first!.start, to = some.last!.start
            let made = await Task.detached(priority: .userInitiated) { () -> [(PersistentIdentifier, Known)] in
                let context = ModelContext(container)
                var wanted = FetchDescriptor<Run>(predicate: #Predicate { $0.start >= from && $0.start <= to })
                wanted.relationshipKeyPathsForPrefetching = [\.turns]
                return ((try? context.fetch(wanted)) ?? []).filter { ids.contains($0.persistentModelID) }.map { run in
                    let version = run.summary.scoreVersion
                    return (run.persistentModelID, Known(version: version, digest: RunDigest(stored: run.turns.map { ($0.start, $0.metricsData) }, scoreVersion: version)))
                }
            }.value
            for (id, digest) in made { known[id] = digest }
        }
    }
}
#endif
