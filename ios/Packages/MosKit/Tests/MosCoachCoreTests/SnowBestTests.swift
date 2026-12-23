import XCTest
@testable import MosCoachCore

final class SnowBestTests: XCTestCase {
    private typealias Run = SnowBest.Run<String>

    func testNotesAndEstimatesStayApart() {
        let runs = [Run(score: 90, noted: [.ice, .bumps], estimated: "Soft snow", key: "a"),
                    Run(score: 110, noted: [.ice], estimated: nil, key: "b"),
                    Run(score: 100, noted: [], estimated: "Soft snow", key: "c"),
                    Run(score: 100, noted: [], estimated: "Soft snow", key: "d"),
                    Run(score: 120, noted: [], estimated: nil, key: "e")]
        XCTAssertEqual(SnowBest.noted(runs).map(\.key), ["b", "a"])
        XCTAssertEqual(SnowBest.noted(runs).map(\.snow), [.ice, .bumps])
        XCTAssertEqual(SnowBest.estimated(runs).map(\.key), ["c"])
    }

    func testEstimateNeedsMoreThanHalf() {
        XCTAssertEqual(SnowBest.estimate(["Ice", "Ice", "Soft snow"]), "Ice")
        XCTAssertNil(SnowBest.estimate(["Ice", "Soft snow"]))
        XCTAssertNil(SnowBest.estimate([]))
    }
}
