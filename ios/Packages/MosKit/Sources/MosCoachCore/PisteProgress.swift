import Foundation
import MosFusion
import MosMapCore

/// The rider's own Alto:IQ on one piste over time. Only looks back: it says nothing about today's conditions and
/// recommends no route. Nothing is stored; it is worked out again from the runs and the bundled map, so a deleted or
/// corrected run no longer counts and all runs are matched against the same map.

/// What Alto:IQ consists of. There is no formula here, the values are those of the scored 8 turns.
public enum PisteMetric: String, CaseIterable, Sendable {
    case iq, balance, edging, rotary, rhythm
    public var title: String { self == .iq ? ScoreName.title : rawValue.capitalized }
}

/// Snow of the scored turns. What the rider noted and what the sensors estimate are never mixed.
public enum PisteSnow: Hashable, Sendable {
    case noted(SkiDayNote.Snow)
    case estimated(String)

    /// The note of the day if it names exactly one kind. Without a note, the estimate that more than half of the scored
    /// turns share. nil: unknown, also if the rider noted several kinds.
    public init?(noted: Set<SkiDayNote.Snow>, turns: [TurnMetrics]) {
        if let one = noted.first {
            guard noted.count == 1 else { return nil }
            self = .noted(one)
            return
        }
        let labels = turns.compactMap { $0.prediction?.snow }.map { surface in
            switch surface {
            case .ice: return "Ice"
            case .hard, .grip: return "Firm snow"
            case .soft: return "Soft snow"
            }
        }
        guard let label = SnowBest.estimate(labels), labels.filter({ $0 == label }).count * 2 > turns.count else { return nil }
        self = .estimated(label)
    }

    public var title: String {
        switch self {
        case .noted(let s): return "\(s.title) (your note)"
        case .estimated(let label): return "\(label) (estimate)"
        }
    }
}

/// Two runs are compared only if all of this is the same.
public struct PisteContext: Hashable, Sendable {
    public let piste: Int
    public let style: TurnStyle
    public let uneven: Bool
    public let snow: PisteSnow
    public let version: String
    /// Says so if the runs were scored by another version than today's, which makes a group of its own.
    public var title: String {
        "\(style.title)\(uneven ? " on uneven snow" : ""), \(snow.title)\(version == AltoScore.currentVersion ? "" : ", older score version")"
    }
}

/// One run whose whole scored stretch lies on one piste.
public struct PisteSample: Sendable, Identifiable {
    public let id: String
    public let start: Date
    public let context: PisteContext
    public let values: [PisteMetric: Int]
}

/// Why a run that went along a piste does not count for it.
public enum PisteExclusion: Int, CaseIterable, Sendable {
    case noScore, notWhollyOnPiste, unknownTerrain, unknownSnow

    public func text(_ count: Int) -> String {
        let runs = count == 1 ? "1 run" : "\(count) runs"
        let has = count == 1 ? "has" : "have"
        switch self {
        case .noScore: return "\(runs) \(has) no \(ScoreName.title)."
        case .notWhollyOnPiste: return "\(runs): the scored 8 turns were not clearly on this piste from start to end."
        case .unknownTerrain: return "\(runs): it is unknown whether the snow was even or uneven."
        case .unknownSnow: return "\(runs): the kind of snow is unknown."
        }
    }
}

/// A recorded run as the database keeps it.
public struct PisteRunInput: Sendable {
    public let id: String
    public let start: Date
    public let summary: RunSummary
    public let turns: [Data]
    public let track: Data
    public let notedSnow: Set<SkiDayNote.Snow>
    public init(id: String, start: Date, summary: RunSummary, turns: [Data], track: Data, notedSnow: Set<SkiDayNote.Snow>) {
        self.id = id; self.start = start; self.summary = summary; self.turns = turns; self.track = track; self.notedSnow = notedSnow
    }
}

/// Two groups of runs in the same context that share no run: the first ones and the latest ones.
public struct PisteComparison: Sendable {
    public struct Group: Sendable {
        public let median: Int
        /// In order of time.
        public let runs: [PisteSample]
    }
    public let metric: PisteMetric
    public let earlier, latest: Group
    public var change: Int { latest.median - earlier.median }
}

public struct PisteGroup: Sendable {
    /// A chosen minimum so that one good or bad run does not decide. No proof that a difference means something.
    public static let groupSize = 3
    public static var runsNeeded: Int { 2 * groupSize }
    public let context: PisteContext
    /// One per run, in order of time.
    public let samples: [PisteSample]

    /// How many of the runs have this value.
    public func count(_ metric: PisteMetric) -> Int { samples.filter { $0.values[metric] != nil }.count }

    /// nil with fewer than `runsNeeded` runs.
    public func comparison(_ metric: PisteMetric) -> PisteComparison? {
        let known = samples.filter { $0.values[metric] != nil }
        guard known.count >= Self.runsNeeded else { return nil }
        func group(_ runs: [PisteSample]) -> PisteComparison.Group {
            .init(median: Int(median(runs.compactMap { $0.values[metric].map(Double.init) }).rounded()), runs: runs)
        }
        return PisteComparison(metric: metric, earlier: group(Array(known.prefix(Self.groupSize))),
                               latest: group(Array(known.suffix(Self.groupSize))))
    }
}

public struct PisteHistory: Sendable {
    public let piste: Int
    /// Most recently skied first.
    public var groups: [PisteGroup] = []
    public var excluded: [PisteExclusion: Int] = [:]
    public init(piste: Int) { self.piste = piste }

    /// Why nothing can be compared yet in this value. nil if at least one group can.
    public func notEnough(_ metric: PisteMetric) -> String? {
        if groups.contains(where: { $0.count(metric) >= PisteGroup.runsNeeded }) { return nil }
        var text = "Not enough data. A comparison needs \(PisteGroup.runsNeeded) runs with the same style and snow, "
            + "the first \(PisteGroup.groupSize) against the latest \(PisteGroup.groupSize)."
        if let most = groups.map({ $0.count(metric) }).max() { text += " The most you have is \(most)." }
        for reason in PisteExclusion.allCases { if let n = excluded[reason] { text += " " + reason.text(n) } }
        return text
    }
}

public enum PisteProgress {
    /// History of every piste that a run went along. `only`: of this piste alone, which is much quicker.
    public static func histories(_ runs: [PisteRunInput], directory: PisteDirectory, only: Int? = nil) -> [Int: PisteHistory] {
        histories(runs.compactMap { Match($0, directory: directory) }, only: only)
    }

    /// What one run says about the pistes, without its track and turns. So a season can be read run by run.
    public struct Match: Sendable {
        let id: String, start: Date, pistes: Set<Int>, sample: PisteSample?, reason: PisteExclusion, damaged: Bool

        /// nil for a run that does not count or has no readable track.
        public init?(_ run: PisteRunInput, directory: PisteDirectory) {
            guard run.summary.countsInTotals, run.summary.interrupted != true, let track = StoredRun.track(run.track) else { return nil }
            var pistes = directory.visit(track).pistes
            var sample: PisteSample?
            var reason = PisteExclusion.noScore
            if let score = run.summary.score, let iq = run.summary.altoIQ, let quality = run.summary.scoredQuality {
                reason = .notWhollyOnPiste
                if let piste = directory.pisteOfWhole(track, from: score.start, to: score.end) {
                    pistes.insert(piste)
                    let decoder = JSONDecoder()
                    let turns = run.turns.compactMap { try? decoder.decode(TurnMetrics.self, from: $0) }.sorted { $0.start < $1.start }
                    let window = Self.window(of: score, in: turns)
                    if let uneven = score.uneven {
                        if let snow = PisteSnow(noted: run.notedSnow, turns: window) {
                            let values: [PisteMetric: Double] = [.balance: quality.balance, .edging: quality.edging,
                                                                 .rotary: quality.rotary, .rhythm: quality.rhythm]
                            // a value that no turn can give is damaged and stays out
                            var rounded = values.compactMapValues { Whole.rounded($0).flatMap { (0...100).contains($0) ? $0 : nil } }
                            if (0...160).contains(iq) { rounded[.iq] = iq }
                            sample = PisteSample(id: run.id, start: run.start,
                                                 context: PisteContext(piste: piste, style: score.style, uneven: uneven, snow: snow, version: score.version),
                                                 values: rounded)
                        } else { reason = .unknownSnow }
                    } else { reason = .unknownTerrain }
                }
            }
            (id, start, self.pistes, self.sample, self.reason) = (run.id, run.start, pistes, sample, reason)
            damaged = run.summary.damaged == true
        }

        /// The turns behind the score, the same as in the details of the run and in the export. Empty if they are not all there or do not
        /// fit the score any more.
        private static func window(of score: AltoScore, in turns: [TurnMetrics]) -> [TurnMetrics] {
            score.turns(in: turns).map { Array(turns[$0]) } ?? []
        }

        /// Each run once, in order of time. The order in which they were read never decides, also not between two copies of a run.
        static func inOrder(_ runs: [Match]) -> [Match] {
            var seen = Set<String>()
            func rank(_ m: Match) -> (Int, Int) { (m.damaged ? 1 : 0, -(m.sample?.values[.iq] ?? -1)) }
            return runs.sorted { a, b in
                (a.start, a.id) != (b.start, b.id) ? (a.start, a.id) < (b.start, b.id) : rank(a) < rank(b)
            }.filter { seen.insert($0.id).inserted }
        }
    }

    public static func histories(_ runs: [Match], only: Int? = nil) -> [Int: PisteHistory] {
        var samples: [PisteSample] = []
        var result: [Int: PisteHistory] = [:]
        for run in Match.inOrder(runs) {
            let sample = run.sample
            if let sample { samples.append(sample) }
            for piste in run.pistes where only == nil || piste == only {
                // a run counts for the one piste its scored turns lie on, never for the others it went along
                var history = result[piste] ?? PisteHistory(piste: piste)
                if sample?.context.piste != piste { history.excluded[sample == nil ? run.reason : .notWhollyOnPiste, default: 0] += 1 }
                result[piste] = history
            }
        }
        let groups = Dictionary(grouping: samples.filter { only == nil || $0.context.piste == only }, by: \.context)
        for (context, samples) in groups { result[context.piste]?.groups.append(PisteGroup(context: context, samples: samples)) }
        for piste in result.keys {
            result[piste]?.groups.sort { ($0.samples.last?.start ?? .distantPast, $0.context.title) > ($1.samples.last?.start ?? .distantPast, $1.context.title) }
        }
        return result
    }
}
