import XCTest
@testable import MosCoachCore
@testable import MosFusion
@testable import MosMapCore

final class DayMapTests: XCTestCase {
    private func track(_ times: [Double], lat: Double = 47.4) -> [TrackPoint] {
        times.enumerated().map { i, t in
            TrackPoint(t: t, lat: lat + Double(i) * 0.00001, lon: 12.2, speed: 5, alt: 1000, edgeLeft: 0, edgeRight: 0, g: 1, fixTime: t)
        }
    }

    func testRunsStaySeparateEvenWhenTheirClocksStartAgain() {
        let joined = DayTrack.join([.init(start: 500, points: track([10, 11])), .init(start: 100, points: track([900, 901]))])
        XCTAssertEqual(joined.map(\.t), [100, 101, 500, 501])
        XCTAssertEqual(joined.map(\.fixTime), [100, 101, 500, 501])
    }

    func testRunsCloseInTimeAreNotConnected() {
        let joined = DayTrack.join([.init(start: 100, points: track([0, 1])), .init(start: 102, points: track([0, 1]))])
        XCTAssertEqual(joined.count, 4)
        XCTAssertGreaterThan(joined[2].t - joined[1].t, TrackReplay.maxGap)
        XCTAssertEqual(TrackReplay(joined).steps().count, 2)
    }

    func testEmptyPartsAreLeftOut() {
        XCTAssertTrue(DayTrack.join([.init(start: 1, points: [])]).isEmpty)
    }

    func testBestSegmentOfEachStyle() {
        let best = DayBest.perStyle([(style: .short, score: 90, key: "a"), (style: .carving, score: 80, key: "b"),
                                     (style: .short, score: 110, key: "c"), (style: .short, score: 110, key: "d")])
        XCTAssertEqual(best.map(\.key), ["b", "c"])
        XCTAssertTrue(DayBest.perStyle([(style: Discipline, score: Int, key: Int)]()).isEmpty)
    }
}
