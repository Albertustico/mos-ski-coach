import XCTest
import MosFusion
@testable import MosMapCore

final class TrackProjectionTests: XCTestCase {
    private func point(_ i: Int, east: Double, north: Double, up: Double) -> TrackPoint {
        TrackPoint(t: Double(i), lat: 47 + north / 111_195, lon: 12 + east / (111_195 * cos(47 * .pi / 180)), speed: 10, alt: up, edgeLeft: 0, edgeRight: 0, g: 1)
    }
    private func picture(_ t: TrackProjection, _ i: Int, _ azimuth: Double, _ elevation: Double) -> (x: Double, y: Double) {
        TrackProjection.project(t.places[i] ?? Vec3(.nan), azimuth: azimuth, elevation: elevation)
    }

    /// 300 m straight north and 100 m down.
    func testStraightSlope() {
        let t = TrackProjection((0...10).map { point($0, east: 0, north: Double($0) * 30, up: 1500 - Double($0) * 10) })
        XCTAssertEqual(t.radius, hypot(150, 50), accuracy: 0.01)
        XCTAssertEqual(t.ground, -50, accuracy: 0.01)
        let top = (picture(t, 0, 0, .pi / 2), picture(t, 10, 0, .pi / 2))
        XCTAssertEqual(top.1.y - top.0.y, 300, accuracy: 0.01)          // from above only the length is visible
        XCTAssertEqual(top.1.x - top.0.x, 0, accuracy: 0.01)
        let side = (picture(t, 0, .pi / 2, 0), picture(t, 10, .pi / 2, 0))
        XCTAssertEqual(side.1.x - side.0.x, -300, accuracy: 0.01)
        XCTAssertEqual(side.1.y - side.0.y, -100, accuracy: 0.01)       // heights are not exaggerated
    }

    func testScaleStaysWhileTurning() {
        let circle = TrackProjection((0..<72).map { point($0, east: 50 * cos(Double($0) * .pi / 36), north: 50 * sin(Double($0) * .pi / 36), up: 1000) })
        XCTAssertEqual(circle.radius, 50, accuracy: 0.05)
        for a in stride(from: 0.0, to: 6.3, by: 0.3) {
            for e in [0.1, 0.8, 1.5] {
                let xs = circle.places.indices.map { picture(circle, $0, a, e).x }
                XCTAssertEqual((xs.max() ?? 0) - (xs.min() ?? 0), 100, accuracy: 0.3)
                XCTAssertTrue(circle.places.indices.allSatisfy { let p = picture(circle, $0, a, e); return hypot(p.x, p.y) <= circle.radius + 1e-6 })
            }
        }
    }

    func testUnknownPlaces() {
        var rows = (0...3).map { point($0, east: Double($0) * 10, north: 0, up: 1000) }
        rows[1].alt = 0
        rows[2].lat = 0; rows[2].lon = 0
        let t = TrackProjection(rows)
        XCTAssertNil(t.places[1])
        XCTAssertNil(t.places[2])
        XCTAssertEqual(t.radius, 15, accuracy: 0.01)
        for i in rows.indices { rows[i].alt = 0 }
        let flat = TrackProjection(rows)
        XCTAssertFalse(flat.hasHeight)
        XCTAssertNotNil(flat.places[1])
        XCTAssertEqual(TrackProjection([]).radius, 1)
        XCTAssertNil(TrackProjection([]).nearest(x: 0, y: 0, azimuth: 0, elevation: 1, within: 10, current: 0))
    }

    /// The rows go on at 10 Hz with the old position while there is no GPS, and a jump is one step like any other.
    func testNoLineOverAGapOrAJump() {
        func row(_ t: Double, fix: Double, north: Double) -> TrackPoint {
            var p = point(0, east: 0, north: north, up: 1000)
            p.t = t; p.fixTime = fix; p.accuracy = 5
            return p
        }
        // a fix every second for 5 s, none for 10 s, again for 5 s, then one 2 km away
        var rows = [TrackPoint]()
        for i in 0..<200 {
            let t = Double(i) / 10, fix = t < 5 ? t.rounded(.down) : t < 15 ? 4 : t.rounded(.down)
            rows.append(row(t, fix: fix, north: fix * 10))
        }
        rows.append(row(20, fix: 20, north: 2200))
        let s = TrackProjection(rows).stretches
        XCTAssertEqual(s[0], 0); XCTAssertEqual(s[49], 0)
        XCTAssertNil(s[100], "the position is 6 s old")
        XCTAssertEqual(s[150], 1); XCTAssertEqual(s[199], 1)
        XCTAssertEqual(s[200], 2)
        XCTAssertEqual(TrackProjection((0...5).map { point($0, east: 0, north: Double($0) * 10, up: 1000) }).stretches, Array(repeating: 0, count: 6))
    }

    func testTapFindsThePointAndPrefersTheCurrentPass() {
        // there and back on the same line
        let t = TrackProjection((0...20).map { point($0, east: Double($0 <= 10 ? $0 : 20 - $0) * 10, north: 0, up: 1000) })
        let p = picture(t, 4, 0.3, 0.7)
        XCTAssertEqual(t.nearest(x: p.x, y: p.y, azimuth: 0.3, elevation: 0.7, within: 8, current: 0), 4)
        XCTAssertEqual(t.nearest(x: p.x, y: p.y, azimuth: 0.3, elevation: 0.7, within: 8, current: 20), 16)
        XCTAssertNil(t.nearest(x: 500, y: 500, azimuth: 0.3, elevation: 0.7, within: 8, current: 0))
    }
}
