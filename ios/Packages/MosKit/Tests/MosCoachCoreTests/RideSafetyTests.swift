import MosFusion
import XCTest
@testable import MosCoachCore

/// Silence at speed, on difficult snow and without a known speed, in every mode. The values are made up.
final class RideSafetyTests: XCTestCase {
    private func turn(_ surface: Surface? = nil, chopped: Bool? = nil, confidence: Int = 80) throws -> TurnMetrics {
        var p = try JSONDecoder().decode(SwingPrediction.self, from: Data(#"{"kind":"\#(SwingKind.allCases[0].rawValue)","confidence":90,"highBand":0}"#.utf8))
        p.surface = surface; p.chopped = chopped; p.surfaceConfidence = confidence
        var m = TurnMetrics()
        m.duration = 2; m.reliable = true; m.prediction = p
        return m
    }

    func testRideNeedsAKnownSpeedBelowTheLimit() {
        for v in [0, 5, 17.0] { XCTAssertEqual(VoicePhase(state: .run, speed: v, turn: nil), .ride) }
        for v in [nil, 17.1, 40, -1, .nan, .infinity] as [Double?] {
            XCTAssertEqual(VoicePhase(state: .run, speed: v, turn: nil), .uncertain, "\(String(describing: v))")
        }
    }

    func testTheLiveStateDecides() {
        var live = LiveState()
        for state in [SkiState.run, .pause] {
            live.state = state
            live.speed = 0
            live.knownSpeed = nil
            XCTAssertEqual(VoicePhase(live, turn: nil), .uncertain, "0 without a measurement is not a speed")
        }
        live.knownSpeed = 0
        XCTAssertEqual(VoicePhase(live, turn: nil), .stopped)
        live.state = .run
        live.knownSpeed = 12
        XCTAssertEqual(VoicePhase(live, turn: nil), .ride)
    }

    func testDifficultSnowIsSilence() throws {
        for m in [try turn(.ice), try turn(chopped: true)] { XCTAssertEqual(VoicePhase(state: .run, speed: 8, turn: m), .uncertain) }
        for m in [try turn(.soft), try turn(.ice, confidence: 54), try turn()] { XCTAssertEqual(VoicePhase(state: .run, speed: 8, turn: m), .ride) }
        XCTAssertEqual(VoicePhase(state: .lift, speed: nil, turn: try turn(.ice)), .lift, "the snow does not matter on the chair")
    }

    func testUnknownSpeedIsNotStandingStill() {
        XCTAssertEqual(VoicePhase(state: .pause, speed: 0.5, turn: nil), .stopped)
        for v in [nil, 1, .nan] as [Double?] { XCTAssertEqual(VoicePhase(state: .pause, speed: v, turn: nil), .uncertain) }
        XCTAssertFalse(Wake.allowed(speed: nil, lift: false, wind: false))
        XCTAssertFalse(Wake.allowed(speed: 2, lift: false, wind: false))
        XCTAssertTrue(Wake.allowed(speed: 1, lift: false, wind: false))
        XCTAssertTrue(Wake.allowed(speed: nil, lift: true, wind: false))
    }

    /// Monitor, Active, Pro, Beat and Challenge speak through the same gate as Flow.
    func testTheGateSilencesEveryMode() {
        var g = SpeechGate()
        _ = g.enter(.ride, now: 0)
        XCTAssertTrue(g.allowsTone(0))
        XCTAssertNotNil(g.submit([.speech("47 degrees")], priority: .system, phases: [.ride], patience: 4, now: 0).start)
        let fast = g.enter(VoicePhase(state: .run, speed: 20, turn: nil), now: 1)
        XCTAssertTrue(fast.stop, "a running announcement ends")
        XCTAssertNil(fast.start)
        XCTAssertFalse(g.allowsTone(1))
        for phases in [[.ride], [.lift, .stopped]] as [Set<VoicePhase>] {
            XCTAssertEqual(g.submit([.speech("12 in a row.")], priority: .answer, phases: phases, patience: 60, now: 2), .nothing)
        }
        XCTAssertEqual(g.enter(.ride, now: 3), .nothing, "nothing is made up for later")
        XCTAssertTrue(g.allowsTone(3))
    }

    func testRideCoachIsSilentWithoutSpeed() {
        for speed in [nil, 18, .nan, 11] as [Double?] {
            var c = RideCoach()
            let said = (0..<30).compactMap { i -> VoiceEvent? in
                var m = TurnMetrics()
                m.start = Double(i) * 2; m.duration = 2; m.isRight = i % 2 == 0; m.reliable = true; m.backseat = true
                m.maxEdge = 45; m.earlyEdging = 80; m.speed = 5
                return c.turn(m, now: m.end, speed: speed)
            }
            XCTAssertEqual(said.isEmpty, speed != 11, "\(String(describing: speed))")
        }
    }

    func testTopSpeedOnlyAtRest() {
        XCTAssertEqual(TopSpeed.sentence(15, phase: .lift), "Top speed 54 kilometers per hour.")
        XCTAssertNotNil(TopSpeed.sentence(15, phase: .stopped))
        XCTAssertNil(TopSpeed.sentence(15, phase: .ride))
        XCTAssertNil(TopSpeed.sentence(15, phase: .uncertain))
        for v in [nil, 0, .nan] as [Double?] { XCTAssertNil(TopSpeed.sentence(v, phase: .lift)) }
    }

    func testUnknownIsNotZero() {
        var a = RunSummary(), b = RunSummary()
        a.turnCount = 10; b.turnCount = 12; b.descent = 300; b.topSpeed = 10
        func chat(_ q: String, _ r: [RunSummary]) -> String { CoachChat.answer(q, runs: r, memory: CoachMemory()) }
        XCTAssertEqual(chat("How fast was I?", [a]), "I have no speed reading for today.")
        XCTAssertEqual(chat("How fast was I?", [a, b]), "Top speed today: 36 km/h.")
        XCTAssertTrue(chat("How was my day?", [a]).contains("10 turns, vertical meters unknown."))
        XCTAssertTrue(chat("How was my day?", [a, b]).contains("22 turns, at least 300 vertical meters."))
        XCTAssertTrue(chat("How was my day?", [b]).contains("12 turns, 300 vertical meters."))
        var missed = b
        missed.turnCount = 0
        XCTAssertTrue(chat("How was my day?", [missed]).contains("1 run, no turns recognized, 300 vertical meters."))
        XCTAssertTrue(chat("How was my day?", [missed, b]).contains("2 runs, at least 12 turns, 600 vertical meters."))
        XCTAssertTrue(CoachCommand.report(missed).hasPrefix("Last run: no turns recognized, top speed 36"))
        XCTAssertTrue(CoachCommand.report(b).hasPrefix("Last run: 12 turns,"))
        missed.phone = PhoneSummary()
        XCTAssertTrue(chat("How was my run?", [missed]).hasPrefix("Last run: no turns recognized, 300 vertical meters"))
        XCTAssertTrue(CoachCommand.report(a).contains("top speed unknown"))
        XCTAssertTrue(CoachCommand.report(b).contains("top speed 36 kilometers per hour"))
        var phone = a
        phone.phone = PhoneSummary()
        XCTAssertTrue(chat("How was my run?", [phone]).contains("vertical meters unknown, top speed unknown."))
    }
}
