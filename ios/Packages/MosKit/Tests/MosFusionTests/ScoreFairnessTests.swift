import XCTest
@testable import MosFusion

/// Nobody gets a higher Alto:IQ for the same turns by stopping, by cutting a descent into pieces or by losing data.
final class ScoreFairnessTests: XCTestCase {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state >> 16 | state << 48 }
    }
    /// A descent as it is measured: uneven, with changes of the rhythm and of the style.
    private func descent(_ seed: UInt64, turns n: Int) -> [TurnMetrics] {
        var dice = Dice(state: seed), base = 1.5, kind = SwingKind.short, t = 100.0
        return rated((0..<n).map { i in
            if Double.random(in: 0...1, using: &dice) < 0.08 { base = .random(in: 1...2.4, using: &dice) }
            if Double.random(in: 0...1, using: &dice) < 0.04 { kind = kind == .short ? .gs : .short }
            var m = TurnMetrics()
            m.start = t; m.duration = base * .random(in: 0.8...1.2, using: &dice); m.isRight = i % 2 == 0
            t += m.duration
            m.reliable = true; m.maxEdge = 40; m.transitionMS = .random(in: 150...500, using: &dice)
            func part() -> Double { .random(in: 40...100, using: &dice) }
            m.quality = TurnQuality(balance: part(), edging: part(), rotary: part(), rhythm: 0)
            m.prediction = SwingPrediction(kind: kind, confidence: 90, highBand: 0.1, chopped: false)
            return m
        })
    }
    /// Each turn is timed by the ones before it, as in `SessionEngine`.
    private func rated(_ turns: [TurnMetrics]) -> [TurnMetrics] {
        turns.indices.map { i in
            var m = turns[i]
            var q = m.quality
            q?.time(m, previous: Array(turns[..<i]))
            m.quality = q
            return m
        }
    }
    private func assertNoGain(_ part: [TurnMetrics], from whole: [TurnMetrics], _ message: String, line: UInt = #line) {
        guard let score = AltoScore.best(rated(part)) else { return }
        let same = AltoScore.windows(whole).filter { $0.style == score.style }.map(\.value).max() ?? -1
        XCTAssertLessThanOrEqual(score.value, same, message, line: line)
        if let all = AltoScore.best(whole), all.style == score.style { XCTAssertLessThanOrEqual(score.value, all.value, message, line: line) }
    }

    func testCuttingADescentIntoPiecesGivesNoHigherScore() {
        for seed in 1...150 {
            let whole = descent(UInt64(seed), turns: 24)
            for k in 1..<whole.count {
                assertNoGain(Array(whole[..<k]), from: whole, "\(seed): first \(k)")
                assertNoGain(Array(whole[k...]), from: whole, "\(seed): from \(k)")
            }
        }
    }

    func testAStopGivesNoHigherScore() {
        for seed in 1...150 {
            let whole = descent(UInt64(seed), turns: 24)
            for k in 1..<whole.count {
                let stopped = whole.indices.map { i in var m = whole[i]; if i >= k { m.start += 15 }; return m }
                assertNoGain(stopped, from: whole, "\(seed): stop before \(k)")
            }
        }
    }

    func testLostTurnsGiveNoHigherScore() {
        for seed in 1...150 {
            let whole = descent(UInt64(seed), turns: 24)
            for k in whole.indices {
                var rejected = whole
                rejected[k].reliable = false; rejected[k].duration *= 1.6; rejected[k].quality = nil
                assertNoGain(rejected, from: whole, "\(seed): turn \(k) rejected")
                var gone = whole
                gone.remove(at: k)
                assertNoGain(gone, from: whole, "\(seed): turn \(k) not recognised")
            }
        }
    }

    /// The same eight turns are worth the same, whatever came before them.
    func testAWindowKnowsNothingOfTheTurnsBeforeIt() throws {
        let eight = Array(descent(7, turns: 8))
        let alone = try XCTUnwrap(TurnQuality.window(rated(eight)[...]))
        for seed in 20..<30 {
            let before = descent(UInt64(seed), turns: 9), all = rated(before + eight)
            XCTAssertNotEqual(all[9].quality?.rhythm, rated(eight)[0].quality?.rhythm, "a single turn is timed by the ones before")
            XCTAssertEqual(TurnQuality.window(all[9...]), alone)
        }
        // even turns with a quick change are the best rhythm, half the length of the others is none
        var even = eight
        for i in even.indices { even[i].duration = 1.5; even[i].transitionMS = 150 }
        XCTAssertEqual(TurnQuality.window(even[...])?.rhythm, 100)
        even[3].duration = 0.75
        XCTAssertEqual(try XCTUnwrap(TurnQuality.window(even[...])).rhythm, 100 - 60 / 8, accuracy: 1e-9)
        for i in even.indices { even[i].transitionMS = nil }
        XCTAssertEqual(try XCTUnwrap(TurnQuality.window(even[...])).rhythm, 100 - 100 / 8, accuracy: 1e-9, "an unknown edge change does not count as a bad one")
        even[2].quality = nil
        XCTAssertNil(TurnQuality.window(even[...]))
    }

    /// Scores of earlier versions are still found among their turns.
    func testTheTurnsOfAnEarlierVersionKeepTheirMean() {
        let turns = descent(3, turns: 8)
        XCTAssertEqual(AltoScore.quality(of: turns[...], version: "alto-iq.best8.4"), TurnQuality.average(turns.compactMap(\.quality)))
        XCTAssertNotEqual(AltoScore.quality(of: turns[...], version: AltoScore.currentVersion), TurnQuality.average(turns.compactMap(\.quality)))
        XCTAssertEqual(AltoScore.quality(of: turns[...], version: "alto-iq.best8.5"), TurnQuality.window(turns[...]))
    }
}
