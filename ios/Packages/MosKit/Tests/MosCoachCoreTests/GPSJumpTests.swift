import XCTest
import MosFusion
@testable import MosMapCore

/// A GPS jump is no path, however close together the two fixes are (audit A02).
final class GPSJumpTests: XCTestCase {
    /// Two fixes `metres` apart after `dt` seconds.
    private func joined(_ metres: Double, _ dt: Double, accuracy: Double? = nil) -> Bool {
        let track = [(0.0, 0.0), (dt, metres)].map { t, north in
            TrackPoint(t: 100 + t, lat: 47 + north / 111_195, lon: 12, speed: 10, alt: 1000, edgeLeft: 0, edgeRight: 0, g: 1,
                       fixTime: 100 + t, accuracy: accuracy)
        }
        return !TrackReplay(track).steps().isEmpty
    }

    func testAJumpInAShortTimeIsNotConnected() {
        for dt in [0.1, 0.2, 0.5] { XCTAssertFalse(joined(50, dt), "\(dt) s") }
        XCTAssertFalse(joined(50, 0.1, accuracy: 65))       // a poor fix is no reason to accept more
        XCTAssertFalse(joined(200, 1))
    }

    func testRealFixesStayConnected() {
        XCTAssertTrue(joined(30, 1))                        // 108 km/h at the usual rate
        XCTAssertTrue(joined(100, 3))                       // two fixes missing
        XCTAssertTrue(joined(8, 0.2, accuracy: 5))          // 30 km/h plus the error of the fixes
        XCTAssertTrue(joined(3, 0.1))
        XCTAssertFalse(joined(30, 5))
    }
}
