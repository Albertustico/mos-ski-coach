import Foundation

/// The Alto:IQ of a run: the best 8 consecutive turns. An own formula (`ScoreContract`) on an own estimate of
/// motion. The style of the window decides how the four parts weigh. Every window lies within one style, one kind of terrain and one unbroken stretch of time.
public struct AltoScore: Codable, Equatable, Sendable {
    /// Change it whenever the selection, the weights or the parts of `TurnQuality` change. Values of different versions
    /// must not be compared.
    public static let currentVersion = "alto-iq.best8.8"
    public static let turnsNeeded = 8
    /// Neighbouring turns share their edge change. Anything longer is a movement that was not recognised or rejected.
    public static let maxPause = 0.25              // s
    /// Turns near a border change between `medium` and their neighbour. From this many clear ones on, the window has their style.
    static let clearTurns = 6

    public private(set) var version = AltoScore.currentVersion
    /// By the weights of `contract`.
    public let value: Int
    /// `ScoreContract.id`. nil in scores of older versions, which used the standard weights for every style.
    public private(set) var contract: String?
    /// Of the 8 turns, see `quality(of:version:)`.
    public let quality: TurnQuality
    /// Compare only scores of the same style.
    public let style: TurnStyle
    /// nil if it was not measured for all 8 turns.
    public let uneven: Bool?
    /// Position of the first turn among all turns of the run, rejected ones included.
    public let firstTurn: Int
    /// On the clock of the run.
    public let start, end: Double
    /// `TurnMetrics.start` of each of the 8 turns. It stays with a turn from the measurement to the export, while its position changes when
    /// another turn is lost. nil in scores saved before this existed.
    public private(set) var turnStarts: [Double]?
    /// Where the turns were in the complete run. For rows that may have changed since then use `turns(in:)`.
    public var turnRange: Range<Int> {
        firstTurn >= 0 && firstTurn <= Int.max - Self.turnsNeeded ? firstTurn..<(firstTurn + Self.turnsNeeded) : 0..<0
    }

    /// The one answer to which of these turns the score was made from, for the preselection, the charts and every export: their positions in
    /// `rows`, also if turns before them are missing. nil if one of the 8 is missing, was replaced or changed so that the score does not
    /// come from it any more. `rows`: turns of one run in order of time.
    public func turns(in rows: [TurnMetrics]) -> Range<Int>? {
        guard let first = rows.firstIndex(where: { abs($0.start - start) < 0.01 }), rows.count - first >= Self.turnsNeeded else { return nil }
        let range = first..<(first + Self.turnsNeeded), window = rows[range]
        if let ids = turnStarts, ids.count != window.count || zip(ids, window).contains(where: { abs($0 - $1.start) > 1e-6 }) { return nil }
        guard window.allSatisfy({ $0.reliable == true && $0.quality != nil }), abs(rows[range.upperBound - 1].end - end) < 0.01,
              let q = Self.quality(of: window, version: version),
              zip([q.balance, q.edging, q.rotary, q.rhythm], [quality.balance, quality.edging, quality.rotary, quality.rhythm])
                .allSatisfy({ abs($0 - $1) < 0.01 }) else { return nil }
        // older versions had other rules for a window
        guard version == Self.currentVersion else { return range }
        guard let now = Self.windows(Array(window)).first, now.style == style, now.uneven == uneven, now.contract == contract, now.value == value else { return nil }
        return range
    }

    /// All turns of one run in order of time, with the rejected ones. nil without 8 in a row that count. Of equal windows
    /// the first one stays, so that the score does not move while nothing gets better.
    /// Values of different contracts are never ranked against each other: the standard weights, the same for all windows, decide
    /// which style the run is scored in, and only windows of that style compete with their own weights.
    public static func best(_ turns: [TurnMetrics]) -> AltoScore? {
        let all = windows(turns)
        guard let style = first(all, by: \.quality.iq)?.style else { return nil }
        return first(all.filter { $0.style == style }, by: \.value)
    }

    /// The first of the windows with the highest value.
    private static func first(_ windows: [AltoScore], by value: (AltoScore) -> Int) -> AltoScore? {
        windows.reduce(nil) { best, w in value(w) > best.map(value) ?? -1 ? w : best }
    }

    /// Every window of 8 turns that counts, in order of time. Neighbouring ones share 7 turns.
    public static func windows(_ turns: [TurnMetrics]) -> [AltoScore] {
        var all: [AltoScore] = [], length = 0
        for i in turns.indices {
            length = follows(i, in: turns, after: length)
            guard length >= turnsNeeded else { continue }
            let first = i + 1 - turnsNeeded, window = turns[first...i]
            guard let style = kind(of: window), let quality = TurnQuality.window(window) else { continue }
            let uneven = window.map { $0.prediction?.uneven }, contract = ScoreContract.of(style)
            all.append(AltoScore(value: contract.value(quality), contract: contract.id, quality: quality, style: style, uneven: uneven.contains(nil) ? nil : uneven[0],
                                 firstTurn: first, start: turns[first].start, end: turns[i].end, turnStarts: window.map(\.start)))
        }
        return all
    }

    /// The parts that a score of this version gives these 8 turns. Up to best8.4 the evenness depended on the turns before the window.
    public static func quality(of turns: ArraySlice<TurnMetrics>, version: String) -> TurnQuality? {
        ["alto-iq.best8.1", "alto-iq.best8.2", "alto-iq.best8.3", "alto-iq.best8.4"].contains(version)
            ? .average(turns.compactMap(\.quality)) : .window(turns)
    }

    /// Medium turns go together with short or with long ones. Short and long turns, or skidded and others, never do.
    private static func style(of turns: [TurnStyle]) -> TurnStyle? {
        let clear = turns.filter { $0 != .medium }
        guard let first = clear.first else { return .medium }
        guard clear.allSatisfy({ $0 == first }), first != .skidded || clear.count == turns.count else { return nil }
        return clear.count >= clearTurns ? first : .medium
    }

    /// The style of a window or of the beginning of one, nil if these turns do not go together: two kinds of terrain, or of style.
    private static func kind(of turns: ArraySlice<TurnMetrics>) -> TurnStyle? {
        Set(turns.compactMap { $0.prediction?.uneven }).count <= 1 ? style(of: turns.compactMap { $0.prediction?.style }) : nil
    }

    /// The last turns that can still become a window or already are one, at most 8. With 8 there is a window that ends here.
    public static func open(_ turns: [TurnMetrics]) -> Range<Int> {
        var length = 0
        for i in turns.indices { length = follows(i, in: turns, after: length) }
        length = min(length, turnsNeeded)
        while length > 0, kind(of: turns.suffix(length)) == nil { length -= 1 }
        return (turns.count - length)..<turns.count
    }
    /// How many turns of the open row count, at most 8.
    public static func warmUp(_ turns: [TurnMetrics]) -> Int { open(turns).count }

    /// Whether two neighbouring turns can belong to one window.
    private static func fits(_ a: TurnStyle, _ b: TurnStyle) -> Bool { a == b || style(of: [a, b]) != nil }

    /// Length of the row that ends with turn `i`, if the row before it had `length` turns.
    private static func follows(_ i: Int, in turns: [TurnMetrics], after length: Int) -> Int {
        let t = turns[i]
        guard t.reliable == true, let style = t.prediction?.style, let q = t.quality,
              [q.balance, q.edging, q.rotary, q.rhythm].allSatisfy(\.isFinite), t.start.isFinite, t.duration > 0 else { return 0 }
        guard length > 0 else { return 1 }
        let last = turns[i - 1]
        return last.prediction?.style.map { fits($0, style) } == true && touch(last, t) ? length + 1 : 1
    }

    private static func touch(_ last: TurnMetrics, _ t: TurnMetrics) -> Bool { last.isRight != t.isRight && abs(t.start - last.end) <= maxPause }

    /// The turns right before `m` whose length says something about its rhythm, at most 5: rated, without a gap or a rejected turn in
    /// between, to alternating sides and of a style that goes with it. A style that nobody knows is no reason against a turn.
    static func row(before m: TurnMetrics, in turns: [TurnMetrics]) -> ArraySlice<TurnMetrics> {
        var first = turns.endIndex, next = m
        while first > turns.startIndex, turns.endIndex - first < 5 {
            let t = turns[first - 1]
            guard t.reliable == true, t.duration > 0, touch(t, next) else { break }
            if let a = t.prediction?.style, let b = m.prediction?.style, !fits(a, b) { break }
            next = t
            first -= 1
        }
        return turns[first...]
    }
}

/// How the rider usually skied in a run, next to the best 8 turns: the median of all windows of the same kind. It uses the values of
/// `AltoScore` and has no formula of its own. It is no Alto:IQ: never a record, a milestone or a comparison with one.
public struct AltoMedian: Equatable, Sendable {
    public let version: String
    public let value: Int
    public let style: TurnStyle
    public let uneven: Bool?
    /// How many windows it comes from. They overlap, so this is no number of independent measurements.
    public let windows: Int

    /// Of the windows that share style and terrain with the best one. nil unless at least two of them have no turn in common,
    /// because otherwise all of them show the same few seconds.
    public init?(_ turns: [TurnMetrics]) {
        guard let best = AltoScore.best(turns) else { return nil }
        let same = AltoScore.windows(turns).filter { $0.style == best.style && $0.uneven == best.uneven }
        guard let first = same.first, let last = same.last, last.firstTurn >= first.turnRange.upperBound else { return nil }
        version = best.version; style = best.style; uneven = best.uneven; windows = same.count
        value = Int(median(same.map { Double($0.value) }).rounded())
    }
}

public extension FinishedRun {
    /// nil wherever the run has no Alto:IQ, and for runs scored by another version.
    var altoMedian: AltoMedian? {
        summary.altoIQ == nil || summary.scoreVersion != AltoScore.currentVersion ? nil : AltoMedian(turns)
    }
}
