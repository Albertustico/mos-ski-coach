import XCTest
import MosFusion

/// What counts as measured in a stored track (audit A01, A03).
final class KnownValueTests: XCTestCase {
    private func point(_ lat: Double, _ lon: Double, speed: Double = 5) -> TrackPoint {
        TrackPoint(t: 1, lat: lat, lon: lon, speed: speed, alt: 0, edgeLeft: 0, edgeRight: 0, g: 1)
    }

    func testOnlyPossiblePositionsCount() {
        for (lat, lon) in [(47.4, 12.4), (-90, 180), (0, 12), (47, 0)] { XCTAssertTrue(point(lat, lon).hasPosition) }
        for (lat, lon) in [(0, 0), (91, 12), (47.4, 181), (.nan, 12), (47, .infinity), (-.infinity, 12)] {
            XCTAssertFalse(point(lat, lon).hasPosition, "\(lat), \(lon)")
        }
    }

    func testOnlyFiniteSpeedsAreKnown() {
        for v in [Double.infinity, -.infinity, .nan, -1] { XCTAssertNil(point(47, 12, speed: v).knownSpeed) }
        XCTAssertEqual(point(47, 12, speed: 0).knownSpeed, 0)
        XCTAssertEqual(point(47, 12, speed: 12.5).knownSpeed, 12.5)
        var m = TurnMetrics()
        for v in [Double.infinity, -.infinity, .nan, -1, 0] { m.speed = v; XCTAssertNil(m.knownSpeed) }
        m.speed = 12.5
        XCTAssertEqual(m.knownSpeed, 12.5)
    }

    /// Audit A17.
    func testATurnFromTheFutureHasNotJustEnded() {
        var m = TurnMetrics()
        m.start = 99; m.duration = 1
        for now in [100, 100.5, 99.95] { XCTAssertTrue(m.justEnded(at: now)) }
        for now in [101, 99.5, 50, -.infinity, .nan] { XCTAssertFalse(m.justEnded(at: now)) }
        m.start = .nan
        XCTAssertFalse(m.justEnded(at: 100))
    }
}
