import XCTest
@testable import MosCoachCore

/// Carving Training under Legacy Mode (matrix 1.13).
final class CarvingTrainingTests: XCTestCase {
    func testCarvingTrainingStartsAtTheNextLevel() {
        let card = PathSkill(.grip, .carving)
        var levels = SkillLevels()
        let report = SkillReport(newestFirst: [], discipline: .carving)
        XCTAssertEqual(levels.next(card, report), 1)
        levels.earn(12, card)
        XCTAssertEqual(levels.next(card, report), 13)
        XCTAssertEqual(SkillTraining(level: 13).level, 13)
    }
}
