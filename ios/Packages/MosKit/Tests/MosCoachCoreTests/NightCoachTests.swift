import XCTest
@testable import MosCoachCore
@testable import MosFusion

/// Answers for the whole day, holds of the sound, uneven snow and turns that are taken back. All values are made up.
final class NightCoachTests: XCTestCase {
    /// The fast run was the first one of the day.
    func testAQuestionAboutTheLastRunIsNotAnsweredWithTheDay() {
        func run(_ speed: Double, turns: Int) -> RunSummary {
            var s = RunSummary()
            s.turnCount = turns; s.topSpeed = speed; s.distance = 500; s.descent = 100
            return s
        }
        let day = [run(20, turns: 20), run(5, turns: 9)]
        XCTAssertEqual(chat("How fast was my last run?", day), "Top speed on your last run: 18 km/h.")
        XCTAssertEqual(chat("Wie schnell war mein letzter Lauf?", day), "Top speed on your last run: 18 km/h.")
        XCTAssertEqual(chat("How fast was I today?", day), "Top speed today: 72 km/h.")
        XCTAssertTrue(chat("How was my last run?", day).hasPrefix("Last run: 9 turns"), chat("How was my last run?", day))
        XCTAssertTrue(chat("How was my day?", day).hasPrefix("Today: 2 runs"))
        let open = run(9, turns: 0)
        XCTAssertTrue(open.needsConfirmation)
        XCTAssertTrue(chat("How fast was my last run?", day + [open]).hasPrefix("Your last descent has no recognized turns."))
        XCTAssertEqual(chat("How fast was I today?", day + [open]), "Top speed today: 72 km/h.")
    }
    private func chat(_ q: String, _ runs: [RunSummary]) -> String { CoachChat.answer(q, runs: runs, memory: CoachMemory()) }
    private var boots: RunSummary { var r = RunSummary(); r.turnCount = 12; r.descent = 300; r.topSpeed = 10; return r }
    private var phone: RunSummary { var r = RunSummary(); r.turnCount = 20; r.descent = 400; r.topSpeed = 8; r.phone = PhoneSummary(); return r }

    func testTheDayIsMoreThanTheLastPhoneRun() {
        for q in ["How did I ski today?", "Wie war ich heute?"] {
            XCTAssertTrue(chat(q, [boots, phone]).contains("Today: 2 runs, 32 turns, 700 vertical meters."), chat(q, [boots, phone]))
            XCTAssertTrue(chat(q, [phone]).hasPrefix("Last run: 20 turns"))
        }
        XCTAssertTrue(chat("How was my last run today?", [boots, phone]).hasPrefix("Last run: 20 turns"))
        XCTAssertTrue(chat("How good are my edges today?", [boots, phone]).contains("can't measure that with the iPhone"))
        XCTAssertEqual(chat("How fast was I?", [boots, phone]), "Top speed today: 36 km/h.")
        let focus = chat("What's my focus?", [boots, phone])
        XCTAssertTrue(focus.hasPrefix("Your focus: "), focus)
        XCTAssertEqual(focus.contains("both boot sensors"), CoachMemory().plan.focus != .rhythm)
        XCTAssertFalse(chat("What's my focus?", [boots]).contains("both boot sensors"))
    }

    func testAnOlderScoreIsNotTheOneOfTheLastRun() throws {
        let scored = Self.scored()
        let score = try XCTUnwrap(scored.altoIQ)
        XCTAssertTrue(chat("How did I ski today?", [scored]).contains("most recent \(score)."))
        let after = chat("How did I ski today?", [scored, boots])
        XCTAssertTrue(after.contains("the last one with a score \(score). Your last run has none."), after)
    }
    private static func scored() -> RunSummary {
        let turns = (0..<12).map { i -> TurnMetrics in
            var m = TurnMetrics()
            m.start = Double(i)*2; m.duration = 2; m.isRight = i % 2 == 0; m.speed = 10; m.reliable = true
            m.maxEdge = 40; m.parallelism = 95; m.edgeSimilarity = 95
            m.quality = TurnQuality(balance: 80, edging: 80, rotary: 80, rhythm: 80)
            m.prediction = SwingPrediction(kind: .gs, confidence: 90, highBand: 0.1, chopped: false)
            return m
        }
        return RunSummary(turns: turns, config: FusionConfig())
    }

    /// Uneven snow is measured, a type of snow is guessed. A bad guess must not hide the measurement.
    func testUnevenSnowIsSilenceWhateverTheTypeOfSnow() {
        for sure in [nil, 10, 54, 55, 90] as [Int?] {
            var m = TurnMetrics(), p = SwingPrediction(kind: .gs, confidence: 80, highBand: 0)
            p.surface = .hard; p.surfaceConfidence = sure
            for (uneven, sound) in [(true, false), (false, true), (nil, true)] as [(Bool?, Bool)] {
                p.chopped = uneven; m.prediction = p
                XCTAssertEqual(RideSafety.allowsSound(speed: 8, turn: m), sound, "\(String(describing: sure)) \(String(describing: uneven))")
            }
        }
    }

    /// Headphones that come back during a call must not start the music, and the other way round.
    func testEveryReasonKeepsTheMusicOffOnItsOwn() {
        for (first, second) in [(SpeechGate.Hold.interruption, SpeechGate.Hold.headphones), (.headphones, .interruption)] {
            var gate = SpeechGate()
            _ = gate.hold(first, now: 0); _ = gate.hold(second, now: 1)
            gate.release(second)
            XCTAssertTrue(gate.stopsMusic)
            gate.release(first)
            XCTAssertFalse(gate.stopsMusic)
        }
        var gate = SpeechGate()
        _ = gate.hold(.muted, now: 0)
        XCTAssertFalse(gate.stopsMusic, "the mute button silences the coach, not the music")
    }

    /// The audio session may need a second. A hint about the last turn is then too old.
    func testALateStartIsNoStart() {
        var gate = SpeechGate()
        _ = gate.enter(.ride, now: 0)
        _ = gate.submit([Cue("a")], priority: .system, phases: [.ride], patience: 3, now: 0)
        XCTAssertTrue(gate.stillFresh(3))
        XCTAssertFalse(gate.stillFresh(3.1))
        _ = gate.cancel()
        XCTAssertFalse(gate.stillFresh(0))
    }

    func testTurnsAreTakenBackFromATimeOn() {
        var marks = TurnMarks<Int>()
        for i in 0..<5 { marks.keep(i, before: Double(i)) }
        XCTAssertEqual(marks.withdraw(from: 9), [])
        XCTAssertEqual(marks.withdraw(from: 2.5), [3, 4], "the state before the first of them comes first")
        XCTAssertEqual(marks.withdraw(from: 2.5), [], "only once")
        marks.keep(7, before: 6)
        XCTAssertEqual(marks.withdraw(from: 2), [2, 7])
        marks.clear()
        for i in 0..<4 { marks.keep(i, before: Double(i)) }
        marks.change(after: 1) { $0 += 10 }
        XCTAssertEqual(marks.withdraw(from: 0), [0, 1, 12, 13], "earned by the turn at 1, it stays for the later ones")
        marks.keep(1, before: 1)
        marks.clear()
        XCTAssertEqual(marks.withdraw(from: 0), [])
    }

    func testAnEmptyWindowIsNoBeginner() {
        let old = SkillSegment(discipline: .short, iq: 84, metrics: [:]), new = SkillSegment(discipline: .carving, iq: 90, metrics: [:])
        XCTAssertEqual(SkillReport(newestFirst: Array(repeating: new, count: 49) + [old], discipline: .short).included, 1)
        let gone = SkillReport(newestFirst: Array(repeating: new, count: 50) + [old], discipline: .short)
        XCTAssertEqual(gone.included, 0)
        XCTAssertEqual(gone.best[.short], 84)
        XCTAssertTrue(gone.emptyNote.contains("among your last 50"))
        XCTAssertTrue(SkillReport(newestFirst: [new], discipline: .short).emptyNote.contains("this season yet"))
    }
}
