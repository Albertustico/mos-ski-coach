import Foundation
import MosFusion

/// A sentence of the coach, for "Today's Tips".
public struct SpokenTip: Codable, Identifiable, Equatable, Sendable {
    public enum Playback: String, Codable, Sendable { case started, completed, interrupted }
    public let id: UUID
    public let text: String
    public let time: Date
    /// Measured style of the turn the tip followed. nil: unknown, or saved by an older version.
    public var discipline: Discipline?
    /// Number of the run in its session. nil: not during or after a run.
    public var run: Int?
    /// What was practised, as shown on the screen.
    public var focus: String?
    /// nil: saved by an older version, which did not know whether the sentence was heard to the end.
    public var playback: Playback?
    public init(id: UUID = UUID(), text: String, time: Date, discipline: Discipline? = nil, run: Int? = nil, focus: String? = nil,
                playback: Playback? = nil) {
        self.id = id; self.text = text; self.time = time; self.discipline = discipline
        self.run = run; self.focus = focus; self.playback = playback
    }
    /// "Started" is never shown as heard.
    public var heard: Bool { playback == .completed }
}

/// The tips of today, newest first, and how far each of them was played.
public struct TipLog: Equatable, Sendable {
    public private(set) var tips: [SpokenTip]
    private var open: UUID?

    /// What was still playing when the app ended was not heard to the end.
    public init(_ saved: [SpokenTip] = []) {
        tips = saved.map { tip in
            var tip = tip
            if tip.playback == .started { tip.playback = .interrupted }
            return tip
        }
    }
    /// A sentence begins. Short words and numbers are no tips. The same sentence twice in a row stays one entry.
    public mutating func begin(_ tip: SpokenTip, calendar: Calendar = .current) {
        if let open, let i = tips.firstIndex(where: { $0.id == open }) {
            if tips[i].text == tip.text { return }      // the system voice takes over from a broken recording
            end(completed: false)
        }
        guard tip.text.count > 12 else { return }
        tips.removeAll { !calendar.isDate($0.time, inSameDayAs: tip.time) }
        if let last = tips.first, last.text == tip.text {
            if last.playback != .completed { tips[0].playback = .started; open = last.id }
            return
        }
        var tip = tip
        tip.playback = .started
        tips.insert(tip, at: 0)
        open = tip.id
    }
    /// The end of the sentence that began last. Without an open one nothing changes, so a second call does no harm.
    public mutating func end(completed: Bool) {
        guard let id = open else { return }
        open = nil
        guard let i = tips.firstIndex(where: { $0.id == id }) else { return }
        tips[i].playback = completed ? .completed : .interrupted
    }
}
