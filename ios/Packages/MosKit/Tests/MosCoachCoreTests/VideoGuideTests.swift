import XCTest
import MosFusion
@testable import MosMapCore

final class VideoGuideTests: XCTestCase {
    /// Turns of 1 s each, the first at 50 s on the clock of the run.
    private let turns: [TurnMetrics] = (0..<12).map { i in
        var m = TurnMetrics()
        m.start = 50 + Double(i); m.duration = 1
        return m
    }

    private func sync(_ from: Double, _ to: Double) -> VideoSync? {
        VideoSync.measuring(anchors: [.init(video: from - 49, track: from), .init(video: to - 49, track: to)], runConfirmed: true)
    }

    func testTheWindowScoreNeedsAllEightTurnsInTheVideo() {
        // turns 2...9 last from 52 to 60 s
        XCTAssertEqual(VideoLabel.windowScore(120, range: 2..<10, turns: turns, sync: sync(52, 60)), 120)
        XCTAssertNil(VideoLabel.windowScore(120, range: 2..<10, turns: turns, sync: sync(53, 61)))
        XCTAssertNil(VideoLabel.windowScore(120, range: 2..<10, turns: turns, sync: sync(52, 59)))
        XCTAssertNil(VideoLabel.windowScore(120, range: 2..<10, turns: turns, sync: nil))
        XCTAssertNil(VideoLabel.windowScore(nil, range: 2..<10, turns: turns, sync: sync(52, 60)))
        XCTAssertNil(VideoLabel.windowScore(120, range: nil, turns: turns, sync: sync(52, 60)))
        XCTAssertNil(VideoLabel.windowScore(120, range: 2..<9, turns: turns, sync: sync(50, 62)))
        XCTAssertNil(VideoLabel.windowScore(120, range: 6..<14, turns: turns, sync: sync(50, 62)))
    }

    func testTheLabelsAreApart() {
        XCTAssertEqual(VideoLabel.turnQuality, "Turn quality")
        XCTAssertEqual(VideoLabel.window, "Alto:IQ · 8-turn window")
        XCTAssertFalse(VideoLabel.turnQuality.contains(ScoreName.title))
    }
}
