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
        /// About something that was just measured. It must also start before `expires`, not only leave the queue.
        public var live = false
        /// Only `test` sets it.
        fileprivate(set) public var isTest = false
        func isFresh(_ now: Double) -> Bool { live ? expires > now : expires >= now }
    }
    /// `silentMode`: the mode without audio. Nothing gets past it, whoever asks.
    public enum Hold: Hashable, Sendable { case muted, silentMode, interruption, headphones }
    /// What the player has to do now. `stop` always comes before `start`.
    public struct Step: Equatable, Sendable {
        public var stop = false
        public var start: Item?
        public static let nothing = Step()
    }

    public static let capacity = 3
    /// iOS does not promise the end of an interruption. After this time a new announcement may try again.
    public static let interruptionLimit = 60.0
    /// Boots send ten times a second, GPS and barometer once. Two missed seconds in a row during a descent mean that
    /// every source is silent. At rest the phase lasts as long as a speed counts as current (`FusionConfig.speedAge`).
    public static func trust(_ phase: VoicePhase) -> Double { phase == .ride ? 2 : 3 }

    public private(set) var phase: VoicePhase?
    public private(set) var active: Item?
    public private(set) var waiting: [Item] = []
    private var holds: [Hold: Double] = [:]
    private var tickets = 0
    /// When a measurement last confirmed the phase. nil: the app itself knows it, for example before the start.
    private var measured: Double?
    private var testAllowed = true
    public static let testCue = Cue("sys_002")
    public init() {}

    public func held(_ now: Double) -> Bool {
        holds.contains { $0.key != .interruption || now - $0.value < Self.interruptionLimit }
    }
    /// The own music waits for as long as one of its reasons is there. Another one that ends does not start it.
    public var stopsMusic: Bool { holds[.interruption] != nil || holds[.headphones] != nil }
    /// The audio session needed another attempt. false: by now the active announcement is out of date.
    public func stillFresh(_ now: Double) -> Bool { active.map { $0.isFresh(now) } ?? false }
    /// Asked right before the output, when the audio session is ours: a live hint that has become too old on the way is dropped.
    public func mayStart(_ now: Double) -> Bool { active.map { !$0.live || $0.isFresh(now) } ?? true }
    /// Tones without an announcement: the reward, the edge ping and the beat.
    public func allowsTone(_ now: Double) -> Bool { !held(now) && !stale(now) && phase != .uncertain }
    /// The phase rests on measurements, and they stopped coming.
    private func stale(_ now: Double) -> Bool {
        guard let measured, let phase, phase != .uncertain else { return false }
        return now - measured > Self.trust(phase)
    }
    /// True while `check` has to be called regularly.
    public var needsCheck: Bool { measured != nil && phase != .uncertain }
    /// Without new measurements nobody calls `enter`, so the player asks here twice a second.
    public mutating func check(_ now: Double) -> Step {
        guard stale(now) else { return .nothing }
        return change(.uncertain, testAllowed: testAllowed, now: now)
    }

    private func fits(_ item: Item) -> Bool {
        if item.isTest { return testAllowed }
        guard phase != .uncertain else { return false }
        guard let phase, let phases = item.phases else { return true }
        return phases.contains(phase)
    }

    /// `patience`: seconds after which the announcement is out of date. `live`: they are what is left of a `LiveMoment`.
    public mutating func submit(_ cues: [Cue], priority: VoicePriority, phases: Set<VoicePhase>? = nil,
                                patience: Double, live: Bool = false, now: Double) -> Step {
        guard !cues.isEmpty, !stale(now), !live || patience > 0 else { return .nothing }
        tickets += 1
        return submit(Item(ticket: tickets, cues: cues, priority: priority, phases: phases, expires: now + patience, live: live), now: now)
    }

    /// The rider tapped "Test voice" on the screen. This is the only way past an unknown speed, and it takes no text,
    /// so that no announcement of the app can use it. A run, a lift ride or a measured movement ends it at once.
    public mutating func test(now: Double) -> Step {
        guard active?.isTest != true else { return .nothing }
        tickets += 1
        return submit(Item(ticket: tickets, cues: [Self.testCue], priority: .answer, phases: nil, expires: now + 3, isTest: true), now: now)
    }

    private mutating func submit(_ item: Item, now: Double) -> Step {
        guard !held(now) else { return .nothing }
        guard fits(item) else { return .nothing }
        guard let running = active else {
            active = item
            return Step(start: item)
        }
        // only an answer cuts a sentence off, everything else waits
        if item.priority == .answer && running.priority < .answer {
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
        waiting = waiting.filter { $0.isFresh(now) && fits($0) && ($0.isTest || !stale(now)) }
        guard !held(now), let best = waiting.indices.min(by: {
            waiting[$0].priority != waiting[$1].priority ? waiting[$0].priority > waiting[$1].priority
                : waiting[$0].ticket < waiting[$1].ticket
        }) else { return nil }
        active = waiting.remove(at: best)
        return active
    }

    /// A lift debrief ends as soon as the descent begins, and the other way round.
    /// The app knows the phase by itself, it stays until the next call.
    public mutating func enter(_ phase: VoicePhase, now: Double) -> Step {
        measured = nil
        return change(phase, testAllowed: phase == .stopped, now: now)
    }

    /// The phase comes from a measurement and has to be confirmed by the next ones, see `check`.
    public mutating func follow(_ moment: RideMoment, now: Double) -> Step {
        measured = now
        return change(moment.phase, testAllowed: moment.allowsVoiceTest, now: now)
    }

    private mutating func change(_ phase: VoicePhase, testAllowed: Bool, now: Double) -> Step {
        guard phase != self.phase || testAllowed != self.testAllowed else { return .nothing }
        self.phase = phase
        self.testAllowed = testAllowed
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
