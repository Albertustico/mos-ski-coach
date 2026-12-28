/// The best scored segment of each kind of turn.
public enum DayBest {
    /// One entry per kind that occurs, in the order of `Discipline`. With equal scores the earlier one stays.
    public static func perStyle<Key>(_ items: [(style: Discipline, score: Int, key: Key)]) -> [(style: Discipline, score: Int, key: Key)] {
        Discipline.allCases.compactMap { style in
            items.filter { $0.style == style }.reduce(nil) { best, item in
                if let best, best.score >= item.score { return best }
                return item
            }
        }
    }
}
