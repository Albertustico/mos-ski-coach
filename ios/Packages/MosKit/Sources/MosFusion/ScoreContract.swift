import Foundation

/// How much each of the four parts of `TurnQuality` counts in the Alto:IQ of one style. Sources and assumptions: docs/ALTO_SCORE.md.
///
/// Rules for every contract: the weights add up to 1, and no style counts edging or rhythm more than `standard` does. Edging
/// contains the edge angle and the load, rhythm the time of the edge change, and none of them is a goal of its own.
/// A change needs a new `id` and a new `AltoScore.currentVersion`.
public struct ScoreContract: Equatable, Sendable {
    public let id: String
    public let balance, edging, rotary, rhythm: Double

    /// Every style without good reasons for weights of its own, and everything that is unclear. Also every single turn.
    public static let standard = ScoreContract(id: "standard.1", balance: 0.30, edging: 0.30, rotary: 0.25, rhythm: 0.15)
    /// Ski teaching puts turning the legs first in short turns and edging in medium ones. The size of the shift is an assumption.
    public static let short = ScoreContract(id: "short.1", balance: 0.30, edging: 0.25, rotary: 0.30, rhythm: 0.15)

    /// The style comes from the turns alone, before any value is calculated. What the rider chose to train plays no part.
    public static func of(_ style: TurnStyle?) -> ScoreContract {
        switch style {
        case .short: return short
        case .medium, .long, .skidded, nil: return standard
        }
    }

    /// Whether runs of this score version are weighed by contracts. Everything older keeps the weights it was made with.
    public static func applies(to version: String?) -> Bool {
        version != nil && version != "alto-iq.best8.1" && version != "alto-iq.best8.2"
    }

    /// The weights a score was made with, by `AltoScore.contract`. nil: unknown.
    public static func named(_ id: String?) -> ScoreContract? { [standard, short].first { $0.id == id } }
    /// In the order balance, edging, rotary, rhythm.
    public var weights: [Double] { [balance, edging, rotary, rhythm] }

    /// 0...160
    public func value(_ q: TurnQuality) -> Int {
        let weighted = balance * q.balance + edging * q.edging + rotary * q.rotary + rhythm * q.rhythm
        return Int((1.6 * weighted).rounded())
    }
}
