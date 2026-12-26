import XCTest
@testable import MosFusion

/// The selection while riding, its progress, the charts and the export have to mean the same 8 turns (ASTRA 84303a1).
final class ScoreWindowTests: XCTestCase {
    private func row(_ n: Int, from start: Double = 100, level: Double = 70, _ change: (Int, inout TurnMetrics) -> Void = { _, _ in }) -> [TurnMetrics] {
        (0..<n).map { i in
            var m = TurnMetrics()
            m.start = start + Double(i); m.duration = 1; m.isRight = i % 2 == 0
            m.maxEdge = 40; m.speed = 10; m.reliable = true
            m.quality = TurnQuality(balance: level, edging: level, rotary: level, rhythm: level)
            m.prediction = SwingPrediction(kind: .medium, confidence: 85, highBand: 0.1, chopped: false)
            change(i, &m)
            return m
        }
    }
    private func check(_ turns: [TurnMetrics], file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let ends = AltoScore.windows(turns).contains { $0.turnRange.upperBound == turns.count }
        return (AltoScore.warmUp(turns) == 8) == ends
    }

    /// Every order of 4 styles and of 3 kinds of ground over 8 turns.
    func testEightOfEightOnlyWithAWindow() {
        var kinds = [SwingKind.short, .gs, .drift, .medium].map { SwingPrediction(kind: $0, confidence: 85, highBand: 0.1, chopped: false) }
        kinds[3].styleConfidence = 50; kinds[3].cleanConfidence = 85        // not skidded for sure, but neither short nor long
        XCTAssertEqual(kinds.map(\.style), [.short, .long, .skidded, .medium])
        var wrong = 0
        for code in 0..<65536 {
            if !check(row(8) { i, m in m.prediction = kinds[code >> (2 * i) & 3] }) { wrong += 1 }
        }
        XCTAssertEqual(wrong, 0, "styles")
        wrong = 0
        let ground: [Bool?] = [false, true, nil]
        for code in 0..<6561 {
            var digits = [Int](), rest = code
            for _ in 0..<8 { digits.append(rest % 3); rest /= 3 }
            if !check(row(8) { i, m in m.prediction = SwingPrediction(kind: .medium, confidence: 85, highBand: 0.1, chopped: ground[digits[i]]) }) { wrong += 1 }
        }
        XCTAssertEqual(wrong, 0, "ground")
    }

    func testProgressAfterAChangeOfGround() {
        let turns = row(20) { i, m in if i >= 12 { m.prediction = SwingPrediction(kind: .medium, confidence: 85, highBand: 0.3, chopped: true) } }
        XCTAssertEqual((12...20).map { AltoScore.warmUp(Array(turns.prefix($0))) }, [8, 1, 2, 3, 4, 5, 6, 7, 8])
        XCTAssertEqual(AltoScore.open(Array(turns.prefix(15))), 12..<15)
        XCTAssertEqual(AltoScore.open([]), 0..<0)
    }

    func testTheTurnsOfAScoreStayFoundByTheirIdentity() throws {
        let turns = row(6, level: 40) + row(12, from: 200, level: 80)
        let score = try XCTUnwrap(AltoScore.best(turns))
        XCTAssertEqual(score.turnStarts, turns[score.turnRange].map(\.start))
        XCTAssertEqual(score.turns(in: turns), 6..<14)
        XCTAssertEqual(score.turns(in: Array(turns.dropFirst(3))), 3..<11)      // earlier rows are gone, the 8 are not
        var some = turns; some.remove(at: 9)
        XCTAssertNil(score.turns(in: some))
        some = turns; some[8].start += 0.02                                    // another turn in its place
        XCTAssertNil(score.turns(in: some))
        some = turns; some[8].reliable = false
        XCTAssertNil(score.turns(in: some))
        some = turns; some[8].prediction = SwingPrediction(kind: .medium, confidence: 85, highBand: 0.3, chopped: true)
        XCTAssertNil(score.turns(in: some))
        XCTAssertNil(score.turns(in: []))
        XCTAssertNil(score.turns(in: Array(turns.prefix(10))))
    }

    /// Scores of earlier runs know no identities and must still find their turns.
    func testStoredScoresWithoutIdentities() throws {
        let turns = row(12), score = try XCTUnwrap(AltoScore.best(turns))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(score)) as? [String: Any])
        XCTAssertEqual(try JSONDecoder().decode(AltoScore.self, from: JSONEncoder().encode(score)).turns(in: turns), 0..<8)
        json["turnStarts"] = nil
        func read(_ o: [String: Any]) throws -> AltoScore { try JSONDecoder().decode(AltoScore.self, from: JSONSerialization.data(withJSONObject: o)) }
        XCTAssertNil(try read(json).turnStarts)
        XCTAssertEqual(try read(json).turns(in: turns), 0..<8)
        for broken in [Int.max, Int.max - 7, -1] {      // a damaged file must not end the app
            json["firstTurn"] = broken
            XCTAssertEqual(try read(json).turnRange, 0..<0)
        }
        json["firstTurn"] = 2
        json["version"] = "alto-iq.best8.7"
        XCTAssertEqual(try read(json).turns(in: turns), 0..<8)
    }
}
