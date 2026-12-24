import Foundation
import MosFusion

extension StoredRun {
    private static let summaries = RecentCache<BytesKey, RunSummary>(capacity: 1000)

    /// The stored summary, nil if it is damaged. Lists, season figures and best values ask for the same runs many times,
    /// so what was read is kept. The bytes are the key: a changed summary is read again.
    public static func summary(_ data: Data) -> RunSummary? {
        let key = BytesKey(data: data)
        if let known = summaries[key] { return known }
        guard let s = try? JSONDecoder().decode(RunSummary.self, from: data) else { return nil }
        summaries[key] = s
        return s
    }
}

/// What season and trophies need from the single turns of a stored run. The turns of a stored run never change, so it is made once
/// and away from the main thread, see `RunDigests` in MosStore.
public struct RunDigest: Sendable {
    /// Style segments in order of time.
    public let segments: [SkillSegment]
    /// Longest row of clean turns, and of clean turns with even edges.
    public let clean: Int, even: Int
    /// Kinds of snow with clean turns.
    public let snow: Set<String>
    /// Estimated terrain of the run, see `SnowBest.estimate`.
    public let terrain: String?

    /// `turns`: the stored turns in order of time, nil for one that cannot be read. `scoreVersion`: that of the run.
    public init(_ turns: [TurnMetrics?], scoreVersion: String?) {
        segments = SkillSegment.split(turns.compactMap { $0 }, scoreVersion: scoreVersion)
        terrain = SnowBest.estimate(turns.compactMap { $0?.reliable == true ? $0?.prediction?.terrainLabel : nil })
        var row = 0, evenRow = 0, best = 0, bestEven = 0, end: Double?, snow = Set<String>()
        for turn in turns {
            guard let m = turn, m.reliable == true else { row = 0; evenRow = 0; continue }
            if let end, m.start - end > AltoScore.maxPause { row = 0; evenRow = 0 }
            end = m.end
            let clean = m.parallelism >= 90 && (m.edgeReversal ?? 100) < 5 && m.prediction != nil && m.prediction?.kind != .drift
            row = clean ? row + 1 : 0
            best = max(best, row)
            evenRow = clean && m.evenEdges ? evenRow + 1 : 0
            bestEven = max(bestEven, evenRow)
            if clean, let p = m.prediction, (p.surfaceConfidence ?? 0) >= 55, let surface = p.surface {
                snow.insert(p.chopped == true ? "bumps" : surface == .ice ? "ice" : surface == .soft ? "soft" : "groomed")
            }
        }
        (clean, even, self.snow) = (best, bestEven, snow)
    }

    /// From the bytes in the database.
    public init(stored turns: [(start: Double, data: Data)], scoreVersion: String?) {
        let decoder = JSONDecoder()
        self.init(turns.sorted { $0.start < $1.start }.map { try? decoder.decode(TurnMetrics.self, from: $0.data) }, scoreVersion: scoreVersion)
    }
}
