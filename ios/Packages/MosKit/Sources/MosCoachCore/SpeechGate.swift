import Foundation

/// Decides which announcement may be heard. Exactly one is active; the player only carries out the answers.
public struct SpeechGate: Sendable {
    public struct Item: Equatable, Sendable {
        public let ticket: Int
        public var cues: [Cue]
        public var priority: VoicePriority
        /// nil: no phase was reported yet, so nothing is filtered.
        public var phases: Set<VoicePhase>?
        public var expires: Double
    }
    public enum Hold: Hashable, Sendable { case muted, interruption, headphones }
    /// What the player has to do now. `stop` always comes before `start`.
    public struct Step: Equatable, Sendable {
        public var stop = false
        public var start: Item?
        public static let nothing = Step()
    }

    public static let capacity = 3
    /// iOS does not promise the end of an interruption. After this time a new announcement may try again.
    public static let interruptionLimit = 60.0

    public private(set) var phase: VoicePhase?
    public private(set) var active: Item?
    public private(set) var waiting: [Item] = []
    private var holds: [Hold: Double] = [:]
    private var tickets = 0
    public init() {}

    public func held(_ now: Double) -> Bool {
        holds.contains { $0.key != .interruption || now - $0.value < Self.interruptionLimit }
    }
    /// Tones without an announcement: the reward, the edge ping and the beat.
    public func allowsTone(_ now: Double) -> Bool { !held(now) && phase != .uncertain }
    private func fits(_ item: Item) -> Bool {
        guard let phase, let phases = item.phases else { return true }
        return phase != .uncertain && phases.contains(phase)
    }

    /// `patience`: seconds after which the announcement is out of date.
    public mutating func submit(_ cues: [Cue], priority: VoicePriority, phases: Set<VoicePhase>? = nil,
                                patience: Double, now: Double) -> Step {
        guard !cues.isEmpty, !held(now) else { return .nothing }
        tickets += 1
        let item = Item(ticket: tickets, cues: cues, priority: priority, phases: phases, expires: now + patience)
        guard fits(item) else { return .nothing }
        guard let running = active else {
            active = item
            return Step(start: item)
        }
        // only an answer cuts a sentence off, everything else waits
        if priority == .answer && running.priority < .answer {
            active = item
            return Step(stop: true, start: item)
        }
        waiting.append(item)
        if waiting.count > Self.capacity, let least = waiting.indices.min(by: {
            (waiting[$0].priority, waiting[$0].ticket) < (waiting[$1].priority, waiting[$1].ticket)
        }) { waiting.remove(at: least) }
        return .nothing
    }

    /// The player is through with an announcement. Late or repeated messages of older ones change nothing.
    public mutating func finished(_ ticket: Int, now: Double) -> Step {
        guard active?.ticket == ticket else { return .nothing }
        active = nil
        return Step(start: next(now))
    }

    private mutating func next(_ now: Double) -> Item? {
        waiting = waiting.filter { $0.expires >= now && fits($0) }
        guard !held(now), let best = waiting.indices.min(by: {
            waiting[$0].priority != waiting[$1].priority ? waiting[$0].priority > waiting[$1].priority
                : waiting[$0].ticket < waiting[$1].ticket
        }) else { return nil }
        active = waiting.remove(at: best)
        return active
    }

    /// A lift debrief ends as soon as the descent begins, and the other way round.
    public mutating func enter(_ phase: VoicePhase, now: Double) -> Step {
        guard phase != self.phase else { return .nothing }
        self.phase = phase
        waiting = waiting.filter { fits($0) }
        guard let running = active, !fits(running) else { return .nothing }
        active = nil
        return Step(stop: true, start: next(now))
    }

    /// Everything is dropped: an announcement from before a call or before the AirPods were taken out is out of date.
    public mutating func hold(_ reason: Hold, now: Double) -> Step {
        holds[reason] = now
        return cancel()
    }
    public mutating func release(_ reason: Hold) { holds[reason] = nil }

    public mutating func cancel() -> Step {
        let stop = active != nil
        active = nil
        waiting = []
        return Step(stop: stop)
    }
}
