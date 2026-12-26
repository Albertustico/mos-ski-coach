#if canImport(SQLite3)
import Foundation

/// Which entries of the chosen files are the same run, and which of them are already on this iPhone. Everything is compared before
/// anything is added, so neither the order of the files nor that of their entries matters, and a second time gives the same answer.
///
/// An ID decides alone. Times decide only if exactly one run fits and has as many turns. Everything else is unclear: it is left out and
/// named, never put together.
public struct TransferPlan: Sendable {
    public struct Known: Sendable {
        public var mark: RunMark, turns: Int
        public init(_ mark: RunMark, turns: Int) { self.mark = mark; self.turns = turns }
    }
    struct Entry: Sendable { var source: Int, run: Known, isComplete: Bool }

    public enum Status: Equatable, Sendable {
        /// Number of the run on this iPhone.
        case here(Int)
        case new
        /// Deleted here, or on the iPhone of the files.
        case deleted, leftOut
        case unclear
    }
    public struct Group: Sendable {
        public internal(set) var status: Status
        /// The mark with the ID, if one entry has it.
        public internal(set) var mark: RunMark
        var turns: Int, sources = Set<Int>(), isComplete = false, first = Int.max
        /// At least one entry is this run for certain: by ID, or by exactly the same times and turns.
        var isProven = false
    }
    public private(set) var groups = [Group]()
    /// For every entry in the order of the reader the number of its group, nil if it is unclear by itself.
    public private(set) var places: [Int?]
    /// What is left out because it cannot be told which run it is.
    public private(set) var unclear = [RunMark]()
    /// How many of `unclear` are whole, while the run on this iPhone was cut off.
    public private(set) var betterThanHere = 0

    public var new: [RunMark] { groups.filter { $0.status == .new }.sorted { $0.first < $1.first }.map(\.mark) }
    public var deleted: Int { groups.filter { $0.status == .deleted }.count }
    /// Whether the files have every run of this iPhone.
    public var coversHere: Bool { groups.allSatisfy { if case .here = $0.status { $0.isProven } else { true } } }

    init(_ entries: [Entry], here: [Known], deletedHere: [RunMark], deletedThere: [RunMark]) {
        places = Array(repeating: nil, count: entries.count)
        for (n, h) in here.enumerated() { groups.append(Group(status: .here(n), mark: h.mark, turns: h.turns)) }
        func removed(_ m: RunMark) -> Status? {
            deletedHere.contains { TransferRun.same($0, m) } ? .deleted : deletedThere.contains { TransferRun.same($0, m) } ? .leftOut : nil
        }

        // runs with an ID
        var ids = [UUID: [Int]]()
        for (n, e) in entries.enumerated() { if let id = e.run.mark.id { ids[id, default: []].append(n) } }
        let named = ids.values.map { all in (entries: all, run: all.map { entries[$0].run }.min(by: Self.goesFirst)!) }.sorted { Self.goesFirst($0.run, $1.run) }
        let hereByID = Dictionary(here.indices.compactMap { n in here[n].mark.id.map { ($0, n) } }, uniquingKeysWith: { a, _ in a })
        let hereWithoutID = here.indices.filter { here[$0].mark.id == nil }
        /// How many runs of the files fit to a run of this iPhone that has no ID.
        var claims = [Int: Int]()
        for x in named where hereByID[x.run.mark.id!] == nil {
            for h in hereWithoutID where Self.fits(here[h].mark, x.run.mark) { claims[h, default: 0] += 1 }
        }
        for x in named {
            let mark = x.run.mark
            var group = Group(status: .new, mark: mark, turns: x.run.turns)
            var target: Int?
            if let h = hereByID[mark.id!] { target = h } else if let gone = removed(mark) { group.status = gone } else {
                let fitting = hereWithoutID.filter { Self.fits(here[$0].mark, mark) }
                if fitting.count == 1, claims[fitting[0]] == 1, Self.isClear(here[fitting[0]], x.run) { target = fitting[0] } else if !fitting.isEmpty { group.status = .unclear } else if
                    let h = here.first(where: { Self.collide($0.mark, mark) }) {
                    group.status = .unclear
                    if h.mark.cutOff, !mark.cutOff { betterThanHere += 1 }
                } else {
                    // one iPhone knows its own runs apart, two files may have the same one under two IDs
                    let sources = Set(x.entries.map { entries[$0].source })
                    if groups.contains(where: { $0.status == .new && Self.collide($0.mark, mark) && $0.sources.isDisjoint(with: sources) }) { group.status = .unclear }
                }
            }
            if target == nil { groups.append(group) }
            for n in x.entries { place(n, entries[n], in: target ?? groups.count - 1) }
        }

        // runs without one
        let targets = groups.indices
        var loose = [Int]()
        for (n, e) in entries.enumerated() where e.run.mark.id == nil {
            let fitting = targets.filter { Self.fits(groups[$0].mark, e.run.mark) }
            if fitting.isEmpty { loose.append(n) } else { settle(n, e, fitting) }
        }
        let start = groups.count
        for n in loose.sorted(by: { Self.goesFirst(entries[$0].run, entries[$1].run) }) {
            let e = entries[n], fitting = (start..<groups.count).filter { Self.fits(groups[$0].mark, e.run.mark) }
            if fitting.isEmpty {
                groups.append(Group(status: removed(e.run.mark) ?? .new, mark: e.run.mark, turns: e.run.turns))
                place(n, e, in: groups.count - 1)
            } else { settle(n, e, fitting) }
        }
        unclear += groups.filter { $0.status == .unclear }.map(\.mark)
        unclear.sort { $0.start < $1.start }
    }

    private mutating func settle(_ n: Int, _ e: Entry, _ fitting: [Int]) {
        if fitting.count == 1, Self.isClear(Known(groups[fitting[0]].mark, turns: groups[fitting[0]].turns), e.run) { place(n, e, in: fitting[0]); return }
        for g in fitting { groups[g].sources.insert(e.source) }
        // of a run that stays deleted nothing has to be decided
        if !fitting.allSatisfy({ [.deleted, .leftOut].contains(groups[$0].status) }) { unclear.append(e.run.mark) }
    }

    private mutating func place(_ n: Int, _ e: Entry, in g: Int) {
        places[n] = g
        groups[g].sources.insert(e.source)
        groups[g].isComplete = groups[g].isComplete || e.isComplete
        groups[g].first = min(groups[g].first, n)
        let a = groups[g].mark, b = e.run.mark
        if a.id == nil ? b.id == nil && a.start == b.start && a.end == b.end : a.id == b.id { groups[g].isProven = true }
    }

    /// May be the same run by its times. Without a day the times only hold a place, so that is never clear.
    private static func fits(_ a: RunMark, _ b: RunMark) -> Bool { TransferRun.same(a, b) || isPlaceHeld(a, b) }
    private static func isPlaceHeld(_ a: RunMark, _ b: RunMark) -> Bool {
        (a.id == nil || b.id == nil) && a.dayUnknown == true && b.dayUnknown == true
            && abs(a.start.timeIntervalSince(b.start)) < 1.001 && abs(a.end.timeIntervalSince(b.end)) < 1.001
    }
    private static func isClear(_ a: Known, _ b: Known) -> Bool { a.turns == b.turns && a.mark.isTimed(with: b.mark) }

    /// Two IDs, but at least one of the runs was put together after an interruption and got its ID only then, and nobody skis two at once.
    private static func collide(_ a: RunMark, _ b: RunMark) -> Bool {
        guard let x = a.id, let y = b.id, x != y else { return false }
        return a.isTimed(with: b) && (a.cutOff || b.cutOff) && a.isMostly(b)
    }

    /// Whole runs first, then the longer ones. The rest only makes the order the same every time.
    private static func goesFirst(_ a: Known, _ b: Known) -> Bool {
        func key(_ k: Known) -> (Int, Double, Double, Int, String) {
            (k.mark.cutOff ? 1 : 0, -k.mark.end.timeIntervalSince(k.mark.start), k.mark.start.timeIntervalSince1970, -k.turns, k.mark.id?.uuidString ?? "")
        }
        return key(a) < key(b)
    }
}

/// What the rider reads about runs that are left out because nobody can tell whether they are here already.
public enum UnclearRuns {
    /// `was`: after the import, otherwise before it.
    public static func text(_ runs: [RunMark], betterThanHere: Int = 0, was: Bool = false, calendar: Calendar = .current) -> String? {
        guard !runs.isEmpty else { return nil }
        let one = runs.count == 1, form = DateFormatter()
        form.locale = Locale(identifier: "en_GB"); form.calendar = calendar; form.timeZone = calendar.timeZone; form.dateFormat = "d MMM yyyy, HH:mm"
        let named = runs.prefix(3).map { $0.dayUnknown == true ? "day unknown" : form.string(from: $0.start) }.joined(separator: "; ") + (runs.count > 3 ? "; and \(runs.count - 3) more" : "")
        var text = "\(runs.count) \(one ? "run" : "runs") (\(named)) \(was ? one ? "was" : "were" : one ? "is" : "are") left out: \(one ? "it" : "they") may be the same as another run, and Alto cannot tell for certain."
        if betterThanHere > 0 {
            text += " \(betterThanHere == 1 ? "One of your runs" : "\(betterThanHere) of your runs") on this iPhone \(betterThanHere == 1 ? "was" : "were") cut off, and the file has \(betterThanHere == 1 ? "it" : "them") whole. To use the whole one, delete the run at that time here and add the file again."
        }
        return text
    }
}
#endif
