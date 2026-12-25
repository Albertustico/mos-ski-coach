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
        }
        // in parts, so that a cancelled task keeps what it has
        for part in parts(missing) {
            if Task.isCancelled { return }
            let made = await read(part, turns: true) { runs in
                runs.map { run in
                    let version = run.summary.scoreVersion
                    return (run.persistentModelID, Known(version: version, digest: RunDigest(stored: run.turns.map { ($0.start, $0.metricsData) }, scoreVersion: version)))
                }
            }
            for (id, digest) in made ?? [] { known[id] = digest }
        }
    }

    /// The turns of each run in order of time, read away from the main thread and not kept. nil if the task was cancelled.
    public static func turns(_ runs: [Run]) async -> [PersistentIdentifier: [TurnMetrics]]? { await map(runs) { decoded($0) } }

    /// `make` of every run, worked out away from the main thread. The runs are read a few at a time and not kept, so `make` should return
    /// only what is needed of their tracks and turns. A run that was deleted meanwhile is missing. nil if the task was cancelled.
    public static func map<T: Sendable>(_ runs: [Run], turns: Bool = true, _ make: @escaping @Sendable (Run) -> T) async -> [PersistentIdentifier: T]? {
        var all = [PersistentIdentifier: T]()
        for part in parts(runs) {
            if Task.isCancelled { return nil }
            for (id, made) in await read(part, turns: turns, { runs in runs.map { ($0.persistentModelID, make($0)) } }) ?? [] { all[id] = made }
        }
        if Task.isCancelled { return nil }
        // a run that is not saved yet
        for run in runs where all[run.persistentModelID] == nil && run.modelContext != nil && !run.isDeleted { all[run.persistentModelID] = make(run) }
        return all
    }

    /// The profile after it has learned from `runs` as well. A run that is not saved yet stays out. nil if the task was cancelled or
    /// the runs could not be read.
    public static func learned(_ profile: RiderProfile, from runs: [Run]) async -> RiderProfile? {
        var profile = profile
        for part in parts(runs) {
            if Task.isCancelled { return nil }
            let before = profile
            guard let after = await read(part, turns: true, { runs in
                var profile = before
                for run in runs { learn(run, into: &profile) }
                return profile
            }) else { return nil }
            profile = after
        }
        return Task.isCancelled ? nil : profile
    }

    nonisolated public static func learn(_ run: Run, into profile: inout RiderProfile) {
        let decoder = JSONDecoder()
        // a turn that cannot be read stays as a rejected one, so that nothing is compared across it
        let turns = run.turns.sorted { $0.start < $1.start }.map { (try? decoder.decode(TurnMetrics.self, from: $0.metricsData)) ?? TurnMetrics() }
        profile.learn(turns, of: run.summary, mark: run.mark, afternoon: Calendar.current.component(.hour, from: run.shownStart) >= 13)
    }

    /// Runs at a time, so that the records of a season never lie in memory as a whole.
    private static let block = 20

    /// The turns of the run in order of time.
    nonisolated public static func decoded(_ run: Run) -> [TurnMetrics] {
        let decoder = JSONDecoder()
        return run.turns.compactMap { try? decoder.decode(TurnMetrics.self, from: $0.metricsData) }.sorted { $0.start < $1.start }
    }

    private struct Part: Sendable { let ids: Set<PersistentIdentifier>, from: Date, to: Date, container: ModelContainer }

    /// In order of time. Asks the runs only now, because one of them can be deleted while the parts are being read.
    private static func parts(_ runs: [Run]) -> [Part] {
        let sorted = runs.filter { $0.modelContext != nil }.sorted { $0.start < $1.start }
        guard let container = sorted.first?.modelContext?.container else { return [] }
        return stride(from: 0, to: sorted.count, by: block).map { n in
            let part = sorted[n..<min(n + block, sorted.count)]
            return Part(ids: Set(part.map(\.persistentModelID)), from: part.first!.start, to: part.last!.start, container: container)
        }
    }

    /// `make` gets the runs of the part in order of time, without one that is not saved yet. nil: the database could not be read.
    private static func read<T: Sendable>(_ part: Part, turns: Bool, _ make: @escaping @Sendable ([Run]) -> T) async -> T? {
        await Task.detached(priority: .userInitiated) {
            let context = ModelContext(part.container), from = part.from, to = part.to
            var wanted = FetchDescriptor<Run>(predicate: #Predicate { $0.start >= from && $0.start <= to }, sortBy: [SortDescriptor(\.start)])
            if turns { wanted.relationshipKeyPathsForPrefetching = [\.turns] }
            return (try? context.fetch(wanted)).map { make($0.filter { part.ids.contains($0.persistentModelID) }) }
        }.value
    }
}
#endif
