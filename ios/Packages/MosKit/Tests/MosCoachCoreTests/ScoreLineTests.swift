import XCTest
@testable import MosFusion
@testable import MosMapCore

/// The score line of the video coach and the score burned into a video (matrix 9.2, 9.3).
final class ScoreLineTests: XCTestCase {
    private func turns(_ level: Double, _ n: Int = 8, from: Double = 100, kind: SwingKind = .short) -> [TurnMetrics] {
        (0..<n).map { i in
            var m = TurnMetrics()
            m.start = from + Double(i); m.duration = 1; m.isRight = i % 2 == 0
            m.maxEdge = 40; m.speed = 10; m.gPeak = 2; m.reliable = true
            m.quality = TurnQuality(balance: level, edging: level, rotary: level, rhythm: level)
            m.prediction = SwingPrediction(kind: kind, confidence: 90, highBand: 0.1, chopped: false)
            return m
        }
    }
    func testTheScoreLineBreaksAtGapsAndUnreliableTurns() {
        var rows = turns(70, 3, from: 10) + turns(90, 2, from: 20)
        rows[1].reliable = false
        let sync = VideoSync(offset: 10, uncertainty: 0.2)
        let line = ScoreLine(turns: rows, rated: true, sync: sync)
        XCTAssertEqual(line.parts.map { $0.map(\.id) }, [[0], [2], [3, 4]])
        XCTAssertEqual(line.marks.count, 5)
        XCTAssertEqual(line.value(at: 0.5), 112)
        XCTAssertNil(line.value(at: 5))
        XCTAssertNil(line.point(near: 6))
        XCTAssertEqual([line.low, line.high], [80, 160])
        XCTAssertTrue(ScoreLine(turns: rows, rated: false, sync: sync).isEmpty)
        XCTAssertTrue(ScoreLine(turns: [], rated: true, sync: sync).isEmpty)
    }

    func testTheScoreLineStaysBetweenTheConfirmedTurns() throws {
        let rows = turns(70, 6, from: 10)      // 10...16
        XCTAssertTrue(ScoreLine(turns: rows, rated: true, sync: nil).marks.isEmpty)
        let sync = try XCTUnwrap(VideoSync.measuring(anchors: [.init(video: 1, track: 11), .init(video: 4, track: 14)], runConfirmed: true))
        let line = ScoreLine(turns: rows, rated: true, sync: sync)
        XCTAssertEqual(line.parts.map { $0.map(\.id) }, [[1, 2, 3]])
        XCTAssertEqual(line.marks.map(\.id), [1, 2, 3])
        XCTAssertNil(line.value(at: 0.9))
        XCTAssertNil(line.value(at: 4.1))
    }

    func testTheTurnOnScreenIsOnlyNamedWhenItIsSure() throws {
        let sync = try XCTUnwrap(VideoSync.measuring(anchors: [.init(video: 0, track: 10), .init(video: 6, track: 16)], runConfirmed: true))
        var rows = turns(70, 6, from: 10)
        rows[4].reliable = false
        let line = ScoreLine(turns: rows, rated: true, sync: sync)
        XCTAssertEqual([0.1, 0.5, 0.9, 1.1, 1.5].map(line.turn), [nil, 0, nil, nil, 1])
        XCTAssertEqual([0.5, 0.9, 4.5].map(line.score), [112, nil, nil])
        XCTAssertEqual(line.turn(at: 4.5), 4)
        XCTAssertNotNil(line.value(at: 0.9))        // the line itself goes on
        XCTAssertNil(ScoreLine(turns: rows, rated: true, sync: .init(offset: 10, uncertainty: .nan)).turn(at: 0.5))
    }

    /// Both the preview and the export ask the line. At 0.81 s the picture may already belong to the second turn.
    func testAPictureNearATurnChangeHasNoScore() throws {
        var rows = turns(70, 1, from: 10) + turns(90, 1, from: 11)
        let sync = try XCTUnwrap(VideoSync.measuring(anchors: [.init(video: 0, track: 10), .init(video: 2, track: 12)], runConfirmed: true))
        XCTAssertEqual([0.5, 0.81, 1.5].map(ScoreLine(turns: rows, rated: true, sync: sync).score), [112, nil, 144])
        // nobody said that this turn was measured well
        rows[0].reliable = nil
        XCTAssertEqual([0.5, 1.5].map(ScoreLine(turns: rows, rated: true, sync: sync).score), [nil, 144])
    }
}
