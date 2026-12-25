import Foundation
import MosFusion

/// Second way to show the technique of a turn: Control, Intensity and Line, with parts that depend on the kind of turn.
/// Only the grouping is new. It computes no category score and changes no saved value, so old runs keep their numbers.
/// Which part belongs to which group is Alto's own choice. A part the two boot sensors cannot measure stays listed with
/// its reason.
public enum TechniqueLayout {
    /// Version 1 is the four pillars of the score (`Metric.groups`).
    public static let version = 2

    public enum Category: String, CaseIterable, Sendable {
        case control = "Control", intensity = "Intensity", line = "Line"
    }

    public enum Item: Hashable, Sendable {
        case metric(Metric), smoothness, peakG, heldEdge
        case notMeasured(name: String, reason: String)

        /// Mean of the turns that have the value, nil if none has.
        public func value(_ rows: [TurnMetrics]) -> Double? {
            let values: [Double]
            switch self {
            case .metric(let m): return m.meanValue(rows)
            case .smoothness: values = rows.compactMap { $0.reliable == true ? $0.edgingSmoothness?.value : nil }
            case .peakG: values = rows.compactMap { $0.reliable == true ? $0.gPeak : nil }
            case .heldEdge: values = rows.compactMap { TurnFigure.heldEdge.reading($0) }
            case .notMeasured: return nil
            }
            let finite = values.filter(\.isFinite)
            return finite.isEmpty ? nil : finite.reduce(0, +) / Double(finite.count)
        }
    }

    public struct Group: Sendable {
        public let category: Category
        public let items: [Item]
    }

    /// The kind of most turns. nil if no kind has more than half of the recognised ones.
    public static func discipline(of rows: [TurnMetrics]) -> Discipline? {
        let kinds = rows.compactMap { Discipline($0) }
        let counts = Dictionary(grouping: kinds) { $0 }.mapValues(\.count)
        return counts.first { $0.value * 2 > kinds.count }?.key
    }

    private static let unweighting = Item.notMeasured(name: "Unweighting",
        reason: "The boots do not measure how much weight is on a ski.")
    private static let inclination = Item.notMeasured(name: "Body inclination",
        reason: "Two boot sensors do not measure how your body leans.")
    private static let finish = Item.notMeasured(name: "Turn finish across the slope",
        reason: "The direction of the skis is not measured well enough for this.")
    private static let unrated = Item.notMeasured(name: "Edge angle and early edging",
        reason: "Too uncertain to show in bumps and soft snow. The Edging part of the score still uses them.")

    /// Without a kind of turn the parts for carved turns are used.
    public static func groups(for discipline: Discipline?) -> [Group] {
        let control: [Item], intensity: [Item], line: [Item]
        switch discipline ?? .carving {
        case .carving:
            control = [.metric(.parallel), .metric(.similarity), .metric(.sync), .metric(.shape), .smoothness, unweighting]
            intensity = [.metric(.angle), .metric(.early), .heldEdge, .peakG]
            line = [inclination, finish]
        case .parallel:
            control = [.metric(.parallel), .metric(.similarity), .metric(.shape), .metric(.rotation), .metric(.centered), unweighting]
            intensity = [.metric(.angle), .metric(.early), .heldEdge, .metric(.transition)]
            line = [inclination, finish]
        case .short:
            control = [.metric(.parallel), .metric(.similarity), .metric(.rhythm), .metric(.rotation), unweighting]
            intensity = [.metric(.duration), .metric(.transition), .metric(.angle), .metric(.early), .peakG]
            line = [finish]
        case .moguls:
            control = [.metric(.stability), .metric(.centered), .metric(.rhythm), .metric(.rotation),
                       .notMeasured(name: "Leg absorption", reason: "The bend of your knees is not measured.")]
            intensity = [.metric(.duration), .peakG, unrated]
            line = [.notMeasured(name: "Line choice", reason: "The bumps you choose cannot be seen by motion sensors.")]
        case .powder:
            control = [.metric(.parallel), .metric(.centered), .metric(.stability), .metric(.rhythm), unweighting]
            intensity = [.metric(.duration), .peakG, unrated]
            line = [inclination, finish]
        }
        return [Group(category: .control, items: control), Group(category: .intensity, items: intensity),
                Group(category: .line, items: line)]
    }
}
