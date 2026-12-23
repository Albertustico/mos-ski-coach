/// Best Alto:IQ by kind of snow. What the rider wrote down for a day and what the sensors estimate are never mixed.
/// The caller passes only runs of one `scoreGroup`.
public enum SnowBest {
    public struct Run<Key> {
        public let score: Int
        public let noted: Set<SkiDayNote.Snow>
        public let estimated: String?
        public let key: Key
        public init(score: Int, noted: Set<SkiDayNote.Snow>, estimated: String?, key: Key) {
            self.score = score; self.noted = noted; self.estimated = estimated; self.key = key
        }
    }

    /// Days with a note of the rider. A run counts for every kind noted on its day.
    public static func noted<Key>(_ runs: [Run<Key>]) -> [(snow: SkiDayNote.Snow, score: Int, key: Key)] {
        SkiDayNote.Snow.allCases.compactMap { snow in
            best(runs.filter { $0.noted.contains(snow) }).map { (snow: snow, score: $0.score, key: $0.key) }
        }
    }

    /// Only runs of days without a note.
    public static func estimated<Key>(_ runs: [Run<Key>]) -> [(snow: String, score: Int, key: Key)] {
        let rest = runs.filter { $0.noted.isEmpty }
        return Set(rest.compactMap(\.estimated)).sorted().compactMap { snow in
            best(rest.filter { $0.estimated == snow }).map { (snow: snow, score: $0.score, key: $0.key) }
        }
    }

    /// The estimate of a run: the label that more than half of its turns with a label have.
    public static func estimate(_ labels: [String]) -> String? {
        var counts: [String: Int] = [:]
        for label in labels { counts[label, default: 0] += 1 }
        return counts.first { $0.value * 2 > labels.count }?.key
    }

    private static func best<Key>(_ runs: [Run<Key>]) -> Run<Key>? {
        runs.reduce(nil) { found, run in
            if let found, found.score >= run.score { return found }
            return run
        }
    }
}
