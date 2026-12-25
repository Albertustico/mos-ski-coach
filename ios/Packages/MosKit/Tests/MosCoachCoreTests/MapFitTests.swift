import XCTest
import MosMapCore

final class MapFitTests: XCTestCase {
    func testAMapUnderTheStatusBarGetsTheDeviceInset() {
        XCTAssertEqual(MapFit.extraTop(windowInset: 62, mapTop: 0, viewInset: 62, applied: 0), 62)
        // SwiftUI may tell the view nothing, the place on the screen still does
        XCTAssertEqual(MapFit.extraTop(windowInset: 62, mapTop: 0, viewInset: 0, applied: 0), 62)
        XCTAssertEqual(MapFit.extraTop(windowInset: 50, mapTop: 20, viewInset: 0, applied: 0), 30)
    }

    func testNothingIsAddedTwiceOrToAMapFurtherDown() {
        XCTAssertEqual(MapFit.extraTop(windowInset: 62, mapTop: 0, viewInset: 62, applied: 62), 0)
        XCTAssertEqual(MapFit.extraTop(windowInset: 62, mapTop: 300, viewInset: 0, applied: 0), 0)
        // scrolled above the screen: not more than the covered height
        XCTAssertEqual(MapFit.extraTop(windowInset: 62, mapTop: -500, viewInset: 0, applied: 0), 62)
    }
}
