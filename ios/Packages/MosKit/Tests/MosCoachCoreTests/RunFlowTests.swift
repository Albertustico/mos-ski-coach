import XCTest
@testable import MosCoachCore
@testable import MosFusion

/// Which run is open, and what the screen shows about the last one.
final class RunFlowTests: XCTestCase {
    func testAShortStopBelongsToTheRun() {
        var c = RunCounter()
        XCTAssertEqual(c.number, 0)
        XCTAssertTrue(c.moving(turns: 0))
        XCTAssertEqual(c.number, 1)
        XCTAssertFalse(c.moving(turns: 27), "28 s of standing: the engine goes on with the same run")
        XCTAssertFalse(c.moving(turns: 40))
        XCTAssertEqual(c.number, 1)
        c.closed(as: 1)
        XCTAssertEqual(c.number, 1, "still the last one, until the next one begins")
        XCTAssertTrue(c.moving(turns: 0))
        XCTAssertEqual(c.number, 2)
    }

    func testTheNumberIsTheOneOfTheSavedRun() {
        var c = RunCounter()
        XCTAssertTrue(c.moving(turns: 0))
        // the engine dropped a slide of a few metres without a word
        XCTAssertTrue(c.moving(turns: 0))
        XCTAssertEqual(c.number, 1)
        c.closed(as: 1)
        // a descent without turns is saved with the number of the last run that counts, until the rider confirms it
        XCTAssertTrue(c.moving(turns: 0))
        c.closed(as: 1)
        XCTAssertTrue(c.moving(turns: 0))
        XCTAssertEqual(c.number, 2)
    }

    private func run(_ quality: TurnQuality, turns: Int = 9, _ change: (inout RunSummary) -> Void = { _ in }) -> RunSummary {
        let all = (0..<turns).map { i -> TurnMetrics in
            var m = TurnMetrics()
            m.start = Double(i) * 1.8; m.duration = 1.8; m.isRight = i % 2 == 0; m.maxEdge = 40; m.reliable = true
            m.transitionMS = 550 - Int(10 * (quality.rhythm - 60)); m.quality = quality
            m.prediction = SwingPrediction(kind: .medium, confidence: 90, highBand: 0)
            return m
        }
        var s = RunSummary(turns: all, config: FusionConfig())
        change(&s)
        return s
    }
    private func review(_ s: RunSummary, before: RunSummary? = nil) throws -> LiftReview {
        func make(_ s: RunSummary) throws -> LiftReview {
            var r = LiftReview(iq: try XCTUnwrap(s.altoIQ), previous: nil, left: 40, right: 41, scores: try XCTUnwrap(s.scoredQuality).axes)
            r.context = ScoreContext(s, conditions: "x")
            return r
        }
        var r = try make(s)
        r.analyze(s.turnCount >= 6 ? (0..<6).map { _ in TurnMetrics() } : [], prior: try before.map(make))
        return r
    }

    func testTheScreenSaysWhatHappenedWhyAndWhatToDo() throws {
        let first = run(TurnQuality(balance: 80, edging: 80, rotary: 80, rhythm: 60)), second = run(TurnQuality(balance: 80, edging: 70, rotary: 80, rhythm: 90))
        var r = try review(second, before: first)
        r.personalBest = true; r.recordBefore = first.altoIQ
        let recap = try XCTUnwrap(RunRecap(run: 2, summary: second, review: r, mode: .flow, scoreOnly: false, hidingScore: false))
        XCTAssertEqual(recap.iq, second.altoIQ)
        XCTAssertEqual(recap.change, "3 points up. Rhythm added 7 points. Edging cost 5 points.")
        XCTAssertEqual(recap.best, "New best for carving.")
        XCTAssertEqual(recap.text, r.advice)
        XCTAssertEqual(recap.drill, .tracks, "for the area with the lowest score")
        // the card shows the exercise the voice offers, in every mode
        for mode in SkiMode.allCases {
            let card = RunRecap(run: 2, summary: second, review: r, mode: mode, scoreOnly: false, hidingScore: false)
            XCTAssertEqual(card?.drill, r.tasks(in: mode).contains(.offer(.tracks)) ? .tracks : nil, mode.rawValue)
        }
        XCTAssertNil(r.exercise(in: .pro))
        // and so does the answer to a question
        let offer = LiftReview.offer(.tracks)
        for words in ["Why was it lower?", "What should I train next?"] {
            XCTAssertTrue(LiftReview.answer(words, review: r, temperatures: [])!.hasSuffix(offer))
            for mode in [SkiMode.pro, .restart] { XCTAssertFalse(LiftReview.answer(words, review: r, temperatures: [], mode: mode)!.contains(offer)) }
        }

        // focus mode: no number and no best value, but the advice
        let hidden = try XCTUnwrap(RunRecap(run: 2, summary: second, review: r, mode: .flow, scoreOnly: false, hidingScore: true))
        XCTAssertNil(hidden.iq); XCTAssertNil(hidden.change); XCTAssertNil(hidden.best)
        XCTAssertEqual(hidden.text, r.partsWithoutScore[1])
        XCTAssertEqual(hidden.drill, .tracks)
        // "Alto:IQ only": no advice
        let bare = try XCTUnwrap(RunRecap(run: 2, summary: second, review: r, mode: .flow, scoreOnly: true, hidingScore: false))
        XCTAssertNil(bare.text); XCTAssertNil(bare.drill)
        XCTAssertNotNil(bare.change)
        XCTAssertNil(RunRecap(run: 2, summary: second, review: r, mode: .flow, scoreOnly: true, hidingScore: true))
    }

    /// A run without a score says why, and never borrows the review of an earlier run.
    func testARunWithoutAScoreSaysWhy() throws {
        let good = run(TurnQuality(balance: 80, edging: 80, rotary: 80, rhythm: 80)), old = try review(good)
        func text(_ s: RunSummary, _ r: LiftReview?) -> String? {
            let recap = RunRecap(run: 1, summary: s, review: r, mode: .flow, scoreOnly: false, hidingScore: false)
            XCTAssertNil(recap?.iq); XCTAssertNil(recap?.change); XCTAssertNil(recap?.drill)
            return recap?.text
        }
        XCTAssertEqual(text(run(TurnQuality(balance: 80, edging: 80, rotary: 80, rhythm: 80), turns: 7), old), "No Alto:IQ. It needs 8 measured turns in a row in one style.")
        XCTAssertTrue(try XCTUnwrap(text(run(TurnQuality(balance: 80, edging: 80, rotary: 80, rhythm: 80)) { $0.hasGap = true }, old)).contains("not measured reliably"))
        XCTAssertTrue(try XCTUnwrap(text(RunSummary(), nil)).contains("Confirm under Activity"))
        XCTAssertNil(RunRecap(run: 1, summary: run(TurnQuality(balance: 80, edging: 80, rotary: 80, rhythm: 80)) { $0.phone = PhoneSummary() }, review: old, mode: .flow, scoreOnly: false, hidingScore: false))
    }

    func testOnlyAnOfferHeardToTheEndIsAccepted() {
        let words = LiftReview.offer(.tracks)
        var offer = HeardOffer()
        offer.begin(words, drill: .tracks)
        XCTAssertNil(offer.drill, "still speaking")
        offer.end(completed: false)
        XCTAssertNil(offer.drill)
        offer.end(completed: true)
        XCTAssertNil(offer.drill, "there was no sentence")
        offer.begin(words, drill: .javelin); offer.end(completed: true)
        XCTAssertNil(offer.drill, "the offer of another run")
        offer.begin("Alto I Q 120. " + words, drill: .tracks); offer.end(completed: true)
        XCTAssertEqual(offer.drill, .tracks, "also at the end of an answer")
        offer.begin("GPS accuracy is low.", drill: .tracks); offer.end(completed: true)
        XCTAssertEqual(offer.drill, .tracks)
        offer.clear()
        XCTAssertNil(offer.drill)
    }
}
