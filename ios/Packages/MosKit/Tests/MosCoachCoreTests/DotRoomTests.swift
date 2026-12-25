import MosMapCore
import XCTest

final class DotRoomTests: XCTestCase {
    /// Turns every 30 m straight down the slope.
    private let turns = (0..<20).map { (lat: 47.47 - Double($0) * 30 / 111_320, lon: 12.22) }

    func testDotsStayWhileThereIsRoomAndGoWhenTheyWouldMerge() {
        XCTAssertTrue(DotRoom.fits(turns, metresPerPoint: 1))
        XCTAssertTrue(DotRoom.fits(turns, metresPerPoint: 2.9))
        XCTAssertFalse(DotRoom.fits(turns, metresPerPoint: 3.1))
        XCTAssertFalse(DotRoom.fits(turns, metresPerPoint: 400))
    }

    func testOneGapDoesNotBringTheDotsBack() {
        let split = turns + [(lat: 47.40, lon: 12.22)]
        XCTAssertFalse(DotRoom.fits(split, metresPerPoint: 10))
    }

    func testASingleDotAlwaysShows() {
        XCTAssertTrue(DotRoom.fits(Array(turns.prefix(1)), metresPerPoint: 400))
        XCTAssertTrue(DotRoom.fits([], metresPerPoint: 400))
    }
}
