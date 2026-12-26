import XCTest
import MosFusion
@testable import MosMapCore

final class TrackReplayTests: XCTestCase {
    /// 10 rows per second, one GPS fix per second, straight north at `speed`.
    private func track(_ seconds: Int, speed: Double = 10, without gap: ClosedRange<Double>? = nil, edge: Double = 30) -> [TrackPoint] {
        (0...seconds * 10).compactMap { i in
            let t = Double(i) / 10
            if let gap, gap.contains(t) { return nil }
            return TrackPoint(t: 100 + t, lat: 47 + (t + 1e-9).rounded(.down) * speed / 111_195, lon: 12, speed: speed, alt: 1000 - t,
                              edgeLeft: edge, edgeRight: edge / 2, g: 1.2)
        }
    }

    func testPositionBetweenFixes() throws {
        let r = TrackReplay(track(10))
        XCTAssertEqual(r.fixes.count, 11)
        let fix = try XCTUnwrap(r.position(at: 103))
        XCTAssertTrue(fix.isFix)
        XCTAssertEqual(fix.spread, 0)
        let mid = try XCTUnwrap(r.position(at: 103.5))
        XCTAssertFalse(mid.isFix)
        XCTAssertEqual(metres(47, 12, mid.lat, mid.lon), 35, accuracy: 0.01)
        XCTAssertEqual(mid.spread, 0, accuracy: 0.2)        // full speed on a straight line leaves no room
        XCTAssertNil(r.position(at: 99))
        XCTAssertNil(r.position(at: 200))
        XCTAssertNil(r.position(at: .nan))
    }

    func testOnlyUsableGPSMarksAPlace() throws {
        for (accuracy, marks) in [(6.0, true), (20.0, true), (35.0, false)] {
            var rows = track(3)
            for i in rows.indices { rows[i].accuracy = accuracy }
            XCTAssertEqual(try XCTUnwrap(TrackReplay(rows).position(at: 101.5)).marksPlace, marks)
        }
        // older tracks without accuracy keep their places
        XCTAssertTrue(try XCTUnwrap(TrackReplay(track(3)).position(at: 101.5)).marksPlace)
    }

    /// The reported spread has to contain every path that fits the recorded speed.
    func testSpreadContainsEveryPossiblePath() throws {
        var rows = track(1, speed: 10)
        for i in rows.indices { rows[i].speed = 18 }
        let r = TrackReplay(rows)
        for step in 1...9 {
            let f = Double(step) / 10, p = try XCTUnwrap(r.position(at: 100 + f))
            var worst = 0.0
            for a in stride(from: 0.0, to: 2 * .pi, by: 0.01) {
                for q in stride(from: 0.0, through: 18 * f, by: 0.1) {
                    let x = q * cos(a), y = q * sin(a)
                    if hypot(x - 10, y) <= 18 * (1 - f) { worst = max(worst, hypot(x - 10 * f, y)) }
                }
            }
            XCTAssertGreaterThanOrEqual(p.spread, worst - 0.02)
            XCTAssertLessThan(p.spread, worst + 0.5)
        }
    }

    func testNothingIsInventedInGaps() {
        let r = TrackReplay(track(30, without: 10.05...18.95))
        XCTAssertNotNil(r.position(at: 109))
        XCTAssertNil(r.position(at: 114))
        XCTAssertNil(r.row(at: 114))
        XCTAssertNotNil(r.row(at: 119.0))
        XCTAssertFalse(r.steps().contains { $0.from.t < 111 && $0.to.t > 118 })
        // GPS jump of 1 km
        var jump = track(5)
        for i in jump.indices where jump[i].t >= 103 { jump[i].lat += 0.009 }
        XCTAssertNil(TrackReplay(jump).position(at: 102.5))
        XCTAssertNotNil(TrackReplay(jump).position(at: 103.5))
        // GPS lost while the sensors go on: the old position is not repeated for ever
        var lost = track(20)
        for i in lost.indices where lost[i].t > 105 { lost[i].lat = lost[50].lat }
        XCTAssertNotNil(TrackReplay(lost).position(at: 107))
        XCTAssertNil(TrackReplay(lost).position(at: 112))
        XCTAssertNil(TrackReplay([]).range)
    }

    /// A fix reaches the track up to a second after it was measured, so its own time counts and not that of the row.
    func testStoredFixTimeAndAccuracy() throws {
        var rows = track(10)
        for i in rows.indices {
            rows[i].fixTime = rows[i].t.rounded(.down) - 0.4 + (rows[i].t.truncatingRemainder(dividingBy: 1) > 0.9999 ? 1 : 0)
            rows[i].accuracy = rows[i].t < 105 ? 4 : 9
        }
        let r = TrackReplay(rows)
        XCTAssertEqual(r.fixes.count, 11)
        let fix = try XCTUnwrap(r.position(at: r.fixes[3].t))
        XCTAssertEqual(r.fixes[3].t, 102.6, accuracy: 1e-6)
        XCTAssertTrue(fix.isFix)
        XCTAssertEqual(fix.radius, 4)
        let later = try XCTUnwrap(r.position(at: 103))
        XCTAssertEqual(metres(47, 12, later.lat, later.lon), 34, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(r.position(at: 104.8)).accuracy, 9)     // the worse of both fixes
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(r.time(nearLat: 47, lon: 12, within: 5, current: 100)), 100)

        // standing still: the position repeats but is measured again
        for i in rows.indices { rows[i].lat = 47; rows[i].speed = 0 }
        XCTAssertEqual(TrackReplay(rows).fixes.count, 11)
        // GPS lost for good: the last fix is not taken for a new one, also not after an interruption
        for i in rows.indices where rows[i].t > 102 { rows[i].fixTime = rows[20].fixTime }
        rows.removeAll { $0.t > 102.05 && $0.t < 108.95 }
        let lost = TrackReplay(rows)
        XCTAssertEqual(lost.fixes.count, 3)
        XCTAssertNil(lost.position(at: 109.5))
        // older tracks and unusable values have no accuracy
        rows[0].accuracy = -1; rows[0].fixTime = nil
        XCTAssertNil(TrackReplay(rows).position(at: 100)?.accuracy)
        XCTAssertNil(try XCTUnwrap(TrackReplay(track(3)).position(at: 101)).accuracy)
    }

    func testUnknownAnglesAreNotZero() {
        var p = track(1)[0]
        XCTAssertEqual(p.edges().left, 30)
        p.edgeLeft = 0
        XCTAssertEqual(p.edges().left, 0)               // flat ski in a complete run
        XCTAssertNil(p.edges(measured: false).right)    // no reliable turn in the whole run
        p.edgeRight = 0
        XCTAssertNil(p.edges().left)                    // phone only
        XCTAssertNil(p.strongestEdge())
        p.edgeLeft = .nan; p.edgeRight = 12
        XCTAssertEqual(p.strongestEdge(), 12)
    }

    func testSection() throws {
        let r = TrackReplay(track(20))
        let s = TrackSection(r, 105...115)
        XCTAssertEqual(s.duration, 10)
        XCTAssertEqual(try XCTUnwrap(s.distance), 100, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(s.descent), 10, accuracy: 0.01)
        XCTAssertEqual(s.topSpeed, 10)
        XCTAssertEqual(s.medianEdge, 30)
        XCTAssertEqual(s.coverage, 1, accuracy: 0.001)
        let gap = TrackSection(TrackReplay(track(30, without: 10.05...18.95)), 105...125)
        XCTAssertEqual(try XCTUnwrap(gap.distance), 110, accuracy: 1)
        XCTAssertLessThan(gap.coverage, 0.6)
        XCTAssertNil(TrackSection(TrackReplay(track(30, without: 10.05...18.95)), 105...115).descent)      // ends in the gap
        let phone = TrackSection(TrackReplay(track(5, edge: 0)), 100...105)
        XCTAssertNil(phone.medianEdge)
        XCTAssertNil(TrackSection(TrackReplay(track(5), rated: false), 100...105).medianEdge)
        let empty = TrackSection(r, 500...501)
        XCTAssertNil(empty.distance); XCTAssertNil(empty.descent); XCTAssertNil(empty.topSpeed)
    }

    /// Runs with a gap, tracks without a speed or a height: nothing of it may come back as 0 or as an old value.
    func testUnknownValuesDoNotLookMeasured() throws {
        let gap = TrackReplay(track(10), rated: false)
        XCTAssertTrue(gap.points.allSatisfy { $0.strongestEdge() == nil })
        XCTAssertEqual(gap.row(at: 105)?.knownSpeed, 10)

        var rows = track(10)
        for i in rows.indices { rows[i].speed = 0; rows[i].alt = 0 }
        let bare = TrackReplay(rows)
        XCTAssertNil(try XCTUnwrap(bare.row(at: 105)).knownSpeed)
        XCTAssertNil(try XCTUnwrap(bare.row(at: 105)).height)
        XCTAssertGreaterThan(try XCTUnwrap(bare.position(at: 104.5)).spread, 20)     // the way in between is unknown
        let s = TrackSection(bare, 102...108)
        XCTAssertNil(s.topSpeed); XCTAssertNil(s.descent)
        XCTAssertNotNil(s.distance)

        rows = track(10)
        rows[50].speed = 0                       // a real stop
        rows[60].speed = -1                      // no speed from GPS
        rows[70].alt = 0
        for i in 80...100 { rows[i].fixTime = 106.5 }
        let r = TrackReplay(rows)
        XCTAssertEqual(r.points[50].knownSpeed, 0)
        XCTAssertNil(r.points[60].knownSpeed)
        XCTAssertNil(r.points[70].height)
        XCTAssertEqual(r.points[90].knownSpeed, 10)
        XCTAssertNil(r.points[100].knownSpeed)
        XCTAssertEqual(try XCTUnwrap(TrackSection(r, 105...106.9).descent), 1.9, accuracy: 0.01)
        XCTAssertNil(TrackSection(r, 105...107).descent)        // no height at the end: 1.9 m belong to a shorter part
    }

    /// -1 stands for an unknown speed. It must neither shrink the uncertainty nor become the top speed of a section.
    func testNegativeSpeedIsNotCalculatedWith() throws {
        var rows = track(6)
        rows.removeLast()        // the row at 106 s would be another fix
        for i in rows.indices { rows[i].speed = -1 }
        let r = TrackReplay(rows)
        XCTAssertGreaterThan(try XCTUnwrap(r.position(at: 102.5)).spread, 20)
        XCTAssertGreaterThan(try XCTUnwrap(r.position(at: 105.9)).spread, 40)
        XCTAssertNil(TrackSection(r, 100...106).topSpeed)
        for i in rows.indices where rows[i].t < 103 { rows[i].speed = 10 }
        XCTAssertEqual(TrackSection(TrackReplay(rows), 100...106).topSpeed, 10)
        XCTAssertFalse(TrackReplay(rows).points.contains { $0.speed.isNaN || $0.alt.isNaN })
    }

    func testTapPicksThePassNextToTheCursor() throws {
        // down and back up on the same line
        var rows = track(20)
        for i in rows.indices where i > 100 { rows[i].lat = rows[200 - i].lat }
        let r = TrackReplay(rows)
        let place = rows[50]
        XCTAssertEqual(try XCTUnwrap(r.time(nearLat: place.lat, lon: 12, within: 20, current: 104)), 105, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(r.time(nearLat: place.lat, lon: 12, within: 20, current: 118)), 115, accuracy: 1.1)
        XCTAssertNil(r.time(nearLat: 47.1, lon: 12, within: 20, current: 104))
        for p in TrackReplay.ring(lat: 47, lon: 12, radius: 25) { XCTAssertEqual(metres(47, 12, p.lat, p.lon), 25, accuracy: 0.05) }
    }
}
