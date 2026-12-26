import MosMapCore
import XCTest

final class FilmedTurnsTests: XCTestCase {
    func testCountsUp() {
        var f = FilmedTurns(total: 12)
        f.update(total: 13, at: 2)
        f.update(total: 13, at: 3)
        f.update(total: 15, at: 5)
        XCTAssertEqual(f.ends, [2, 5, 5])
    }

    /// Turns the engine takes back must not be added as new ones.
    func testTurnsTakenBack() {
        var f = FilmedTurns(total: 4)
        f.update(total: 5, at: 1)
        f.update(total: 6, at: 3)
        f.update(total: 5, at: 4)
        XCTAssertEqual(f.ends, [1])
        f.update(total: 6, at: 6)
        XCTAssertEqual(f.ends, [1, 6])
        // more than were filmed
        f.update(total: 2, at: 7)
        XCTAssertEqual(f.ends, [])
        f.update(total: 3, at: 9)
        XCTAssertEqual(f.ends, [9])
    }
}
