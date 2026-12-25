import XCTest
@testable import MosMapCore

final class WholeTests: XCTestCase {
    func testOrdinaryValuesAreRoundedOrCut() {
        XCTAssertEqual(Whole.rounded(36.5), 37)
        XCTAssertEqual(Whole.cut(59.9), 59)
        XCTAssertEqual(Whole.rounded(0), 0)
    }

    func testValuesThatWouldStopTheAppHaveNoNumber() {
        for v in [Double.nan, .infinity, -.infinity, 1e30, 1e308 * 3.6, Double(Int.max)] {
            XCTAssertNil(Whole.rounded(v))
            XCTAssertNil(Whole.cut(v))
        }
    }
}
