import XCTest
import MosFusion
@testable import MosMapCore

/// Synthetic runs with known answers. They check the calculation, not the accuracy of the sensors on snow.
final class MotionReplayTests: XCTestCase {
    /// Alternating turns of 2 s starting with a right turn at t = 10. The edge angle follows half a sine.
    private func turns(_ n: Int, outside: Double = 40, inside: Double = 30, reliable: Bool? = true) -> [TurnMetrics] {
        (0..<n).map { i in
            var m = TurnMetrics()
            m.start = 10 + 2 * Double(i); m.duration = 2; m.isRight = i % 2 == 0
            m.maxEdge = outside; m.maxEdgeInside = inside; m.reliable = reliable
            return m
        }
    }

    private func rows(_ turns: [TurnMetrics], insidePeak: Double? = nil, without gap: ClosedRange<Double>? = nil) -> [TrackPoint] {
        let end = turns.last?.end ?? 12
        return (0...Int(((end - 10) * 10).rounded())).compactMap { i in
            let t = 10 + Double(i) / 10
            if let gap, gap.contains(t) { return nil }
            let turn = turns.last { $0.start <= t + 1e-9 }
            let wave = turn.map { max(sin(.pi * (t - $0.start) / $0.duration), 0.01) } ?? 0.01
            let out = (turn?.maxEdge ?? 0) * wave, into = (insidePeak ?? turn?.maxEdgeInside ?? 0) * wave
            let right = turn?.isRight ?? true
            return TrackPoint(t: t, lat: 47, lon: 12, speed: 10, alt: 1000, edgeLeft: right ? out : into, edgeRight: right ? into : out, g: 1.3)
        }
    }

    private func replay(_ n: Int = 4, reliable: Bool? = true) -> MotionReplay {
        let t = turns(n, reliable: reliable)
        return MotionReplay(track: rows(t), turns: t, phone: false, measured: true, hasGap: false)
    }

    func testRightTurnTipsBothBootsToTheRight() {
        let p = replay().reading(at: 11)
        XCTAssertEqual(p.left.tilt ?? 0, 40, accuracy: 1e-6)        // outside
        XCTAssertEqual(p.right.tilt ?? 0, 30, accuracy: 1e-6)
        XCTAssertEqual(p.turn, 0)
        XCTAssertFalse(p.doubtful)
        XCTAssertEqual(p.speed, 10)
        XCTAssertEqual(p.g, 1.3)
    }

    func testLeftTurnWith40Degrees() {
        let p = replay().reading(at: 13)
        XCTAssertEqual(p.right.tilt ?? 0, -40, accuracy: 1e-6)      // outside boot of a left turn is the right one
        XCTAssertEqual(p.left.tilt ?? 0, -30, accuracy: 1e-6)
        XCTAssertEqual(p.right.angle ?? 0, 40, accuracy: 1e-6)
    }

    func testPoseIsSmoothButNumbersAreNot() {
        let r = replay()
        let a = r.reading(at: 10.5).left.angle ?? 0, b = r.reading(at: 10.6).left.angle ?? 0
        XCTAssertEqual(r.pose(at: 10.55).left.tilt ?? 0, (a + b) / 2, accuracy: 1e-6)
        XCTAssertEqual(r.reading(at: 10.53).left.angle ?? 0, a, accuracy: 1e-9)
        // through the edge change the boot passes the flat position, it does not jump
        var last = r.pose(at: 11.5).left.tilt ?? 0
        for t in stride(from: 11.5, through: 12.5, by: 0.02) {
            guard let now = r.pose(at: t).left.tilt else { return XCTFail("unknown at \(t)") }
            XCTAssertLessThan(abs(now - last), 2.5)
            last = now
        }
        XCTAssertLessThan(last, 0)
    }

    func testMissingRowsAreNotBridged() {
        let t = turns(4)
        let r = MotionReplay(track: rows(t, without: 12.55...13.45), turns: t, phone: false, measured: true, hasGap: false)
        XCTAssertEqual(r.state, .ready)
        for time in [12.7, 13.0, 13.3] {
            XCTAssertEqual(r.pose(at: time), MotionPose())
            XCTAssertTrue(r.trail(until: time, seconds: 3).isEmpty)
        }
        XCTAssertNotNil(r.pose(at: 13.6).left.angle)
        XCTAssertNil(r.pose(at: 13.6).left.tilt)        // the peak of the turn is in the gap, so the side is open
        let trail = r.trail(until: 13.8, seconds: 3)
        XCTAssertFalse(trail.isEmpty)
        XCTAssertGreaterThan(trail[0].t, 13.4)          // nothing from before the gap
    }

    func testUnknownAnglesStayUnknown() {
        let t = turns(2)
        var track = rows(t)
        for i in track.indices where track[i].t > 10.75 && track[i].t < 11.25 { track[i].edgeLeft = 0; track[i].edgeRight = 0; track[i].g = 0; track[i].speed = -1 }
        let p = MotionReplay(track: track, turns: t, phone: false, measured: true, hasGap: false).pose(at: 11)
        XCTAssertNil(p.left.angle)
        XCTAssertNil(p.right.tilt)
        XCTAssertNil(p.g)
        XCTAssertNil(p.speed)
        XCTAssertEqual(p.turn, 0)
    }

    /// In a snowplough the inside boot stands on the other edge. The track stores no sign, the turn shows it.
    func testSnowploughInsideBoot() {
        let t = turns(2, outside: 20, inside: 5)
        let r = MotionReplay(track: rows(t, insidePeak: 18), turns: t, phone: false, measured: true, hasGap: false)
        let apex = r.reading(at: 11)
        XCTAssertEqual(apex.left.tilt ?? 0, 20, accuracy: 1e-6)
        XCTAssertEqual(apex.right.tilt ?? 0, -18, accuracy: 1e-6)
        let early = r.reading(at: 10.2)                 // 5.6 degrees fit either side
        XCTAssertNotNil(early.right.angle)
        XCTAssertNil(early.right.tilt)
    }

    /// Stem turn: the inside boot starts on its old edge, comes flat after 0.5 s and then follows. Only the sizes are stored.
    func testInsideBootOnItsOldEdgeIsNeverDrawnOnTheWrongSide() {
        for old in [5.0, 10, 15, 21, 25] {
            for tail in [0.0, 8] {
                let t = turns(1, outside: 35, inside: 20)
                let truth: [Double] = (0...20).map { i in
                    let u = Double(i) / 10
                    return u < 0.5 ? -old * (1 - u / 0.5) : u < 1.7 ? 20 * sin(.pi * (u - 0.5) / 1.2) : -tail * (u - 1.7) / 0.3
                }
                var track = rows(t)
                for i in track.indices { track[i].edgeRight = abs(truth[i]) }
                let r = MotionReplay(track: track, turns: t, phone: false, measured: true, hasGap: false)
                for i in truth.indices {
                    let p = r.reading(at: track[i].t).right
                    if let tilt = p.tilt { XCTAssertEqual(tilt, truth[i], accuracy: 4.01, "old edge \(old), row \(i)") }
                    XCTAssertNotNil(p.angle)
                }
                if old < 15 { XCTAssertEqual(r.reading(at: 11.1).right.tilt ?? 0, 20, accuracy: 0.01) }
            }
        }
    }

    /// The edge changes between two rows, so no row shows a flat boot.
    func testUnseenEdgeChange() {
        XCTAssertEqual(MotionReplay.sides([6, 6, 15, 25, 30, 25, 12, 5], limit: 30), [nil, nil, 1, 1, 1, 1, 1, nil])
        XCTAssertEqual(MotionReplay.sides([1, 8, 20, 30, 8, 1], limit: 30), [1, 1, 1, 1, 1, 1])
        XCTAssertEqual(MotionReplay.sides([20, 1, 20], limit: 20), [nil, 1, nil])       // two equal hills
        XCTAssertEqual(MotionReplay.sides([nil, nil], limit: 20), [nil, nil])
        XCTAssertEqual(MotionReplay.sides([], limit: 20), [])
    }

    /// With the stored orientation nothing has to be guessed.
    func testStoredOrientation() throws {
        let t = turns(2, outside: 20, inside: 5)
        var track = rows(t, insidePeak: 18)
        for i in track.indices {
            let u = track[i].t - 10
            let quality = u > 1.45 && u < 1.55 ? BootPose.Quality.doubtful : u > 0.45 && u < 0.55 ? .filled : .measured
            track[i].boots = BootPoses(left: BootPose(roll: -4, pitch: 12, heading: remainder(170 + 30 * u, 360)),
                                       right: BootPose(roll: 9, pitch: -3, heading: 30 * u, quality: quality), crossSlope: 3)
        }
        let r = MotionReplay(track: track, turns: t, phone: false, measured: true, hasGap: false)
        XCTAssertTrue(r.oriented)
        let p = r.pose(at: 11, turning: 0)
        XCTAssertEqual(p.left.tilt ?? 0, -7, accuracy: 1e-9)
        XCTAssertEqual(p.right.tilt ?? 0, 6, accuracy: 1e-9)
        XCTAssertEqual(p.left.pitch ?? 0, 12, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(r.rotation(ofTurn: 0, .left)), 60, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(p.left.turned), 0, accuracy: 1e-6)         // halfway
        XCTAssertEqual(try XCTUnwrap(r.pose(at: 11.95, turning: 0).left.turned), 28.5, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(r.pose(at: 10, turning: 0).left.turned), -30, accuracy: 1e-6)
        XCTAssertNil(r.pose(at: 11).left.turned)                                // no turn chosen
        XCTAssertNil(r.pose(at: 13, turning: 0).left.turned)
        XCTAssertNil(r.reading(at: 11.5).right.tilt)                            // doubtful
        XCTAssertNil(r.reading(at: 11.5).right.pitch)
        XCTAssertTrue(r.reading(at: 10.5).filled)
        XCTAssertFalse(replay().oriented)
        XCTAssertNil(replay().rotation(ofTurn: 0, .left))
        // no pose without a rated run
        XCTAssertNil(MotionReplay(track: track, turns: t, phone: false, measured: true, hasGap: true).pose(at: 11, turning: 0).left.pitch)
    }

    func testUnreliableTurnHasAPaleTrack() {
        func strongest(_ r: MotionReplay) -> Double {
            MotionDash.make(r.trail(until: 13, seconds: 2), seconds: 2, width: 0.1).map(\.strength).max() ?? 0
        }
        XCTAssertEqual(strongest(replay(reliable: false)), strongest(replay()) * 0.35, accuracy: 1e-9)
    }

    func testBetweenTurnsTheSideIsUnknown() {
        var t = turns(2)
        t[1].start = 14
        let r = MotionReplay(track: rows(turns(4)), turns: t, phone: false, measured: true, hasGap: false)
        let p = r.pose(at: 13)
        XCTAssertNil(p.turn)
        XCTAssertNotNil(p.left.angle)
        XCTAssertNil(p.left.tilt)
        XCTAssertTrue(r.trail(until: 13, seconds: 3).isEmpty)
    }

    func testUnreliableTurnIsMarked() {
        XCTAssertTrue(replay(reliable: false).pose(at: 11).doubtful)
        XCTAssertTrue(replay(reliable: nil).pose(at: 11).doubtful)
    }

    func testStates() {
        let t = turns(2), track = rows(t)
        func state(_ track: [TrackPoint], _ t: [TurnMetrics], phone: Bool = false, measured: Bool = true, gap: Bool = false) -> MotionReplay {
            MotionReplay(track: track, turns: t, phone: phone, measured: measured, hasGap: gap)
        }
        XCTAssertEqual(state([], t).state, .empty)
        XCTAssertNil(state([], []).range)
        XCTAssertEqual(state(track, []).state, .unmeasured)
        XCTAssertEqual(state(track, t, measured: false).state, .unmeasured)
        // neither of these may show an edge angle, even if the rows contain one
        for r in [state(track, t, phone: true), state(track, t, gap: true), state(track, t, measured: false)] {
            XCTAssertNotEqual(r.state, .ready)
            XCTAssertNil(r.pose(at: 11).left.angle)
            XCTAssertNil(r.pose(at: 11).g)
            XCTAssertTrue(r.trail.isEmpty)
            XCTAssertTrue(r.turns.isEmpty)
        }
        XCTAssertEqual(state(track, t, phone: true).state, .phone)
        XCTAssertEqual(state(track, t, gap: true).state, .gap)
        var broken = t
        broken[0].duration = .nan
        XCTAssertEqual(state(track, broken).turns.count, 1)
        XCTAssertEqual(replay().pose(at: .nan), MotionPose())
        XCTAssertEqual(replay().pose(at: 500), MotionPose())
    }

    func testTrailCurvesToTheSideOfTheTurn() throws {
        let r = replay()
        let first = try XCTUnwrap(r.trail.first), end = try XCTUnwrap(r.trail.last { $0.t <= 12 })
        XCTAssertEqual(first.heading, -40, accuracy: 1e-6)      // a right turn starts to the left of the fall line
        XCTAssertEqual(end.heading, 40, accuracy: 1e-6)
        let bottom = r.trail.filter { $0.t <= 12 }.map(\.x).min() ?? 0
        XCTAssertLessThan(bottom, -0.5)
        XCTAssertEqual(end.x, 0, accuracy: 1e-6)                // symmetric turn ends below its start
        for (a, b) in zip(r.trail, r.trail.dropFirst()) {
            XCTAssertGreaterThan(b.z, a.z)
            XCTAssertLessThan(hypot(b.x - a.x, b.z - a.z), MotionReplay.pace * 0.1 + 1e-6)
            XCTAssertEqual(a.section, b.section)
        }
        let tail = r.trail(until: 13.05, seconds: 1)
        XCTAssertEqual(tail.last?.t, 13.05)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(tail.first).t, 12.05)
    }

    /// Two turns in the same direction mean that one is missing. The drawn track must not join them.
    func testTrailBreaksWhereATurnIsMissing() {
        var t = turns(3)
        t[1].isRight = true
        let r = MotionReplay(track: rows(t), turns: t, phone: false, measured: true, hasGap: false)
        XCTAssertGreaterThan(Set(r.trail.map(\.section)).count, 1)
        XCTAssertTrue(r.trail(until: 12.5, seconds: 3).allSatisfy { $0.t >= 12 })
    }

    func testTurnSelection() {
        let r = replay()
        XCTAssertEqual(r.turn(at: 12.5), 1)
        XCTAssertNil(r.turn(at: 9))
        XCTAssertEqual(r.range(ofTurn: 1), 12...14)
        XCTAssertNil(r.range(ofTurn: 9))
        XCTAssertEqual(r.turn(from: 12.5, forward: true), 2)
        XCTAssertEqual(r.turn(from: 13, forward: false), 1)
        XCTAssertEqual(r.turn(from: 12.1, forward: false), 0)
        XCTAssertNil(r.turn(from: 17, forward: true))
    }

    func testLiveValuesKeepTheirSide() {
        var live = LiveState()
        live.t = 5; live.signedLeft = -12; live.signedRight = 8; live.g = 1.1
        let p = MotionPose(live: live, phone: false)
        XCTAssertEqual(p.left, MotionBoot(angle: 12, tilt: -12))
        XCTAssertEqual(p.right, MotionBoot(angle: 8, tilt: 8))
        XCTAssertNil(MotionPose(live: live, phone: true).left.angle)
        live.stale = true
        XCTAssertNil(MotionPose(live: live, phone: false).right.angle)
    }

    /// N20.2: each boot moves from its own data only. A boot without data stays unknown while the other goes on.
    func testTheBootsMoveIndependentlyAndOnlyFromData() {
        var live = LiveState()
        live.t = 5; live.signedLeft = -12; live.signedRight = .nan
        let p = MotionPose(live: live, phone: false)
        XCTAssertEqual(p.left.tilt, -12)
        XCTAssertEqual(p.right, MotionBoot())
        let t = turns(4)
        var track = rows(t)
        for i in track.indices { track[i].edgeRight = .nan }
        let r = MotionReplay(track: track, turns: t, phone: false, measured: true, hasGap: false).reading(at: 11)
        XCTAssertEqual(r.left.angle ?? 0, 40, accuracy: 1e-6)
        XCTAssertNil(r.right.angle)
        XCTAssertNil(r.right.tilt)
    }

    func testNothingAboveTheBootsClaimsToBeMeasured() {
        for part in [MotionPart.knees, .hips, .upperBody, .arms, .footPressure, .skiSpacing, .skiHeading] {
            XCTAssertEqual(part.source, .notMeasured)
        }
        XCTAssertEqual(MotionPart.trackShape.source, .estimated)
    }

    /// Faces that point inward would be invisible or black in the app.
    func testShapesPointOutward() {
        for (name, m) in [("shell", MotionModel.bootShell), ("trim", MotionModel.bootTrim), ("sensor", MotionModel.sensor(outward: -1)),
                          ("ski", MotionModel.ski), ("figure", MotionModel.figure), ("poles", MotionModel.poles)] {
            XCTAssertEqual(m.positions.count, m.normals.count, name)
            XCTAssertTrue(m.triangles.allSatisfy { Int($0) < m.positions.count }, name)
            XCTAssertTrue(m.normals.allSatisfy { abs($0.norm - 1) < 1e-6 }, name)
            var wrong = 0
            for k in stride(from: 0, to: m.triangles.count, by: 3) {
                let (a, b, c) = (Int(m.triangles[k]), Int(m.triangles[k + 1]), Int(m.triangles[k + 2]))
                let face = (m.positions[b] - m.positions[a]).cross(m.positions[c] - m.positions[a])
                // normals are averaged over sharp corners, so a tiny face may be slightly off
                if face.norm > 1e-9, face.unit.dot((m.normals[a] + m.normals[b] + m.normals[c]).unit) < -0.2 { wrong += 1 }
            }
            XCTAssertEqual(wrong, 0, name)
        }
    }

    func testDashesFollowTheSkier() throws {
        let r = replay(), trail = r.trail(until: 13, seconds: 2)
        let dashes = MotionDash.make(trail, seconds: 2, width: 0.1)
        XCTAssertFalse(dashes.isEmpty)
        for d in dashes {
            XCTAssertLessThanOrEqual(d.corners.map(\.z).max() ?? 9, 0.2)     // behind the skier, who moves toward +z
            XCTAssertTrue((0...1).contains(d.strength))
            XCTAssertNotNil(d.edge)
        }
        XCTAssertTrue(MotionDash.make([], seconds: 2, width: 0.1).isEmpty)
    }
}
