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
    /// nil: never played, for example while the coach is muted, or saved by an older version.
    public var playback: Playback?
    /// The saved run a written recommendation belongs to. nil: a sentence of the voice.
    public var runID: UUID?
    public init(id: UUID = UUID(), text: String, time: Date, discipline: Discipline? = nil, run: Int? = nil, focus: String? = nil,
                playback: Playback? = nil, runID: UUID? = nil) {
        self.id = id; self.text = text; self.time = time; self.discipline = discipline
        self.run = run; self.focus = focus; self.playback = playback; self.runID = runID
    }
    /// "Started" is never shown as heard.
    public var heard: Bool { playback == .completed }
}

public extension SpokenTip {
    /// The one written recommendation for a saved run, whether or not the voice may speak. nil: the run does not support one.
    static func recommendation(_ review: LiftReview, for run: RunSummary, id: UUID, number: Int, focus: String?, time: Date, hidingScore: Bool = false) -> SpokenTip? {
        guard run.countsInTotals, run.interrupted != true, let iq = run.altoIQ, iq == review.iq, let advice = review.advice else { return nil }
        let text = hidingScore ? review.partsWithoutScore[1] : advice
        return SpokenTip(text: text, time: time, discipline: review.context?.discipline, run: number, focus: focus, runID: id)
    }
}

/// The tips of today, newest first, and how far each of them was played. Writing and playing are separate: a tip is there
/// without a sound, and playing it again adds none.
public struct TipLog: Equatable, Sendable {
    public private(set) var tips: [SpokenTip]
    private struct Open: Equatable { let id: UUID, spoken: String, counts: Bool }
    private var open: Open?
    private var expected: [String: UUID] = [:]
    private var plain: Set<String> = []

    /// What was still playing when the app ended was not heard to the end.
    public init(_ saved: [SpokenTip] = []) {
        tips = saved.map { tip in
            var tip = tip
            if tip.playback == .started { tip.playback = .interrupted }
            return tip
        }
    }
    /// Adds a written recommendation, once for each run.
    public mutating func write(_ tip: SpokenTip, calendar: Calendar = .current) {
        guard let run = tip.runID, !tips.contains(where: { $0.runID == run }) else { return }
        tips.removeAll { !calendar.isDate($0.time, inSameDayAs: tip.time) }
        tips.insert(tip, at: 0)
    }
    /// The next time the voice says `spoken`, it plays this tip, perhaps in the words of a recording.
    public mutating func expect(_ spoken: String, as id: UUID) { expected[spoken] = id }
    /// A status or an answer. It is no tip.
    public mutating func exclude(_ spoken: String) { plain.insert(spoken) }
    /// The recommendation for the last run. nil as soon as the next run has begun or another session is recorded.
    public func current(run: Int, since start: Date) -> SpokenTip? {
        tips.first { $0.runID != nil && $0.run == run && $0.time >= start }
    }

    /// A sentence begins. Short words and numbers are no tips. The same sentence twice in a row stays one entry.
    /// `adds` false: the sentence is only noted if it belongs to a tip that is already there.
    public mutating func begin(_ tip: SpokenTip, adds: Bool = true, calendar: Calendar = .current) {
        if let open {
            if open.spoken == tip.text { return }       // the system voice takes over from a broken recording
            end(completed: false)
        }
        if let id = expected.removeValue(forKey: tip.text), let i = tips.firstIndex(where: { $0.id == id }) {
            start(i, tip.text)
            return
        }
        guard adds, tip.text.count > 12, !plain.contains(tip.text) else { return }
        tips.removeAll { !calendar.isDate($0.time, inSameDayAs: tip.time) }
        if tips.first?.text == tip.text { start(0, tip.text); return }
        tips.insert(tip, at: 0)
        start(0, tip.text)
    }
    /// What was heard once stays heard, also if a repetition is cut off.
    private mutating func start(_ i: Int, _ spoken: String) {
        let counts = tips[i].playback != .completed
        if counts { tips[i].playback = .started }
        open = Open(id: tips[i].id, spoken: spoken, counts: counts)
    }
    /// The end of the sentence that began last. Without an open one nothing changes, so a second call does no harm.
    public mutating func end(completed: Bool) {
        guard let now = open else { return }
        open = nil
        guard now.counts, let i = tips.firstIndex(where: { $0.id == now.id }) else { return }
        tips[i].playback = completed ? .completed : .interrupted
    }
}
