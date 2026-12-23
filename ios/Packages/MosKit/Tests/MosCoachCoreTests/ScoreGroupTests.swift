import XCTest
@testable import MosCoachCore
@testable import MosFusion

final class ScoreGroupTests: XCTestCase {
    func testOldRunsShareAGroupAndNewVersionsDoNot() {
        let old = RunSummary()
        var new = RunSummary()
        new.scoreVersion = AltoScore.currentVersion
        XCTAssertEqual(old.scoreGroup, RunSummary().scoreGroup)
        XCTAssertNotEqual(old.scoreGroup, new.scoreGroup)
    }
}
