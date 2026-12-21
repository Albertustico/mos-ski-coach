import Foundation

struct AdaptiveRhythm {
    static func refine(period: Double, duration: Double) -> Double {
        period + max(-0.02 * period, min(0.02 * period, (duration - period) * 0.10))
    }
    enum Phase: Equatable { case off, acquiring, locked, paused }
    enum Side { case left, right }
    struct Gate {
        let activeRun, easyClearOptIn, goodStream, routeStable, handsFree: Bool
        var ok: Bool { activeRun && easyClearOptIn && goodStream && routeStable && handsFree }
    }
    struct Event {
        let t: Double
        let side: Side
        let uncertainty: Double // half-width, seconds incl. detector and alignment; not BLE resolution
        let genuine: Bool
    }
    struct Audio {
        let measuredLead, residualP95: Double // empirically validated for this route, seconds
    }
    struct Ticket: Equatable {
        let renderAt, desiredAudibleAt: Double
        let generation: UInt64
    }

    private(set) var phase: Phase = .off
    private(set) var period: Double?
    private(set) var generation: UInt64 = 0
    private var last: Event?
    private var predicted: Double?
    private var intervals: [Double] = []
    private var pending: Ticket?

    mutating func arm(gate: Gate) {
        clear(gate.ok ? .acquiring : .paused)
    }
    mutating func pause() { clear(.paused) }
    mutating func stop() { clear(.off) }
    private mutating func clear(_ next: Phase) {
        invalidate()
        phase = next
        last = nil
        predicted = nil
        period = nil
        intervals.removeAll(keepingCapacity: true)
    }
    private mutating func invalidate() {
        generation &+= 1
        pending = nil
    }
    mutating func tick(now: Double, gate: Gate) {
        guard phase == .locked || phase == .acquiring else { return }
        guard gate.ok, now.isFinite else { pause(); return }
        if let last, now - last.t > (period.map { 1.35 * $0 } ?? 4.25) { pause() }
    }

    mutating func ingest(_ e: Event, now: Double, gate: Gate, audio: Audio?) -> Ticket? {
        tick(now: now, gate: gate)
        guard phase == .acquiring || phase == .locked else { return nil }
        guard e.genuine, e.t.isFinite, (0...0.075).contains(e.uncertainty),
              (0...0.250).contains(now - e.t) else { pause(); return nil }

        if let prior = last {
            let d = e.t - prior.t
            guard prior.side != e.side, (1.0...4.0).contains(d) else { pause(); return nil }
            if let p = period, let next = predicted {
                let r = e.t - next
                guard abs(r) <= min(0.20 * p, 0.250), abs(d - p) <= 0.22 * p
                else { pause(); return nil }
                let correction = Self.refine(period:p,duration:d) - p
                let updated = max(1.0, min(4.0, p + correction))
                period = updated
                predicted = next + 0.35 * r + updated
            } else {
                intervals.append(d)
                if intervals.count > 5 { intervals.removeFirst() }
                let median = intervals.sorted()[intervals.count / 2]
                if intervals.count == 5 && intervals.allSatisfy({ abs($0 - median) <= 0.10 * median }) {
                    period = median
                    predicted = e.t + median
                    phase = .locked
                }
            }
        }
        last = e
        invalidate()

        guard phase == .locked, let next = predicted, let audio,
              (0...0.400).contains(audio.measuredLead), (0...0.120).contains(audio.residualP95),
              e.uncertainty + audio.residualP95 <= 0.120,
              next - audio.measuredLead - now >= 0.035 else { return nil }
        let ticket = Ticket(renderAt: next - audio.measuredLead, desiredAudibleAt: next, generation: generation)
        pending = ticket
        return ticket
    }

    // Invoke on a serialized audio actor just before enqueue, while there is still preroll.
    // Adapter must cancel already-enqueued buffers when generation changes.
    mutating func claim(_ ticket: Ticket, now: Double, gate: Gate) -> Bool {
        tick(now: now, gate: gate)
        guard phase == .locked, ticket == pending, (0.025...0.080).contains(ticket.renderAt - now) else { return false }
        pending = nil
        return true
    }
}

enum DrillPicker {
    enum Focus: Int { case edgeTiming, periodConsistency }
    enum Result: Equatable { case none, offerPause, suggest(Focus) }
    struct Evidence {
        let focus: Focus
        let thresholdHits: Int, validTurns: Int, left: Int, right: Int
        let contextualMatch, independentlyValidatedFeature: Bool
    }
    // Inputs describe two consecutive, same-context runs separately.
    // Never use motion proxies to infer fatigue or prescribe posture correction.
    static func choose(stationary: Bool, userReportsTired: Bool, safeOptIn: Bool,
                       first: [Evidence], second: [Evidence]) -> Result {
        guard stationary else { return .none }
        if userReportsTired { return .offerPause }
        guard safeOptIn else { return .none }
        func qualifies(_ x: Evidence) -> Bool {
            x.contextualMatch && x.independentlyValidatedFeature &&
            (10...10000).contains(x.validTurns) &&
            (0...x.validTurns).contains(x.thresholdHits) &&
            (4...x.validTurns).contains(x.left) && (4...x.validTurns).contains(x.right) &&
            x.left + x.right == x.validTurns &&
            Double(x.thresholdHits) / Double(x.validTurns) >= 0.7
        }
        for f in [Focus.edgeTiming, .periodConsistency] {
            let a = first.filter { $0.focus == f }, b = second.filter { $0.focus == f }
            if a.count == 1, b.count == 1, qualifies(a[0]), qualifies(b[0]) { return .suggest(f) }
        }
        return .none
    }
}
