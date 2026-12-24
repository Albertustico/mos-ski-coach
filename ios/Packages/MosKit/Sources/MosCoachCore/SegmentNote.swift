import Foundation
import MosFusion

/// What the rider says about snow and style of exactly one segment of a run. It stands next to the estimate and changes
/// nothing: no score, best value, record, learning profile or training reads it.
public struct SegmentNote: Codable, Equatable, Sendable {
    /// nil on an axis: the rider has said nothing. `unsure`: the rider looked and does not know.
    public static let unsure = "unsure"
    /// Raw value of `SkiDayNote.Snow`, or `unsure`.
    public var snow: String?
    /// Raw value of `Discipline`, or `unsure`.
    public var style: String?

    /// The turns the answer was given for: times on the session clock and their number.
    public struct Range: Codable, Equatable, Sendable {
        public var from, to: Double
        public var turns: Int
        public init(from: Double, to: Double, turns: Int) { self.from = from; self.to = to; self.turns = turns }
        /// nil without turns.
        public init?(_ turns: [TurnMetrics]) {
            guard let first = turns.first, let last = turns.last, first.start.isFinite, last.end.isFinite else { return nil }
            self.init(from: first.start, to: last.end, turns: turns.count)
        }
        /// Only the same turns: an answer is never moved to other ones.
        public func matches(_ other: Range) -> Bool {
            turns == other.turns && abs(from - other.from) < 0.001 && abs(to - other.to) < 0.001
        }
    }
    public var range: Range

    public init(range: Range, snow: String? = nil, style: String? = nil) {
        self.range = range; self.snow = snow; self.style = style
    }
    public var isEmpty: Bool { snow == nil && style == nil }
    public var snowTitle: String? { Self.title(snow) { SkiDayNote.Snow(rawValue: $0)?.title } }
    public var styleTitle: String? { Self.title(style) { Discipline(rawValue: $0)?.rawValue } }
    private static func title(_ value: String?, _ known: (String) -> String?) -> String? {
        value.flatMap { $0 == unsure ? "Not sure" : known($0) ?? $0 }
    }
}
