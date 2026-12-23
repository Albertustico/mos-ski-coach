import Foundation
import XCTest
@testable import MosFusion

/// The recorded orientation of the boots. Everything here is calculated, nothing was measured on snow.
final class BootPoseTests: XCTestCase {
    private func attitude(yaw: Double, pitch: Double, roll: Double) -> Mat3 {
        BootPose(roll: roll, pitch: pitch).rotation(turned: yaw).matrix
    }

    // the skier stands for 5 s, then makes turns of 1 s and flexes the boots
    private func roll(_ t: Double) -> Double { t < 5 ? 0 : 40 * sin(.pi * (t - 5)) }
    private func pitch(_ t: Double) -> Double { t < 5 ? 0 : 8 * sin(.pi * (t - 5) / 3) }
    private func yaw(_ t: Double) -> Double { t < 5 ? 0 : 25 - 25 * cos(.pi * (t - 5)) }      // right turns first

    /// Two crooked sensors whose own worlds are turned against each other. `drift`: error of the heading in degrees per second.
    private func ride(_ e: SessionEngine, seconds: Double = 40, drift: Double = 0, silent: Range<Double>? = nil,
                      change: (inout SensorSample, Side) -> Void = { _, _ in }) -> [FinishedRun] {
        let mounts: [Side: Mat3] = [
            .left: MountCalibration.matrix(x: Vec3(1, 0.4, 0), z: Vec3(0.2, -0.3, 0.9)),
            .right: MountCalibration.matrix(x: Vec3(-0.8, 0.5, 0.1), z: Vec3(-0.1, 0.2, 1)),
        ]
        var events: [SessionEngine.Event] = []
        for i in 0..<Int(seconds * 104) {
            let t = Double(i) / 104, h = 1e-4
            for side in Side.allCases where silent?.contains(t) != true {
                let own = side == .left ? 70.0 : -120       // where the sensor thinks north is
                let r = attitude(yaw: own + yaw(t) + drift * t, pitch: pitch(t), roll: roll(t))
                let a = attitude(yaw: yaw(t), pitch: pitch(t), roll: roll(t)), b = attitude(yaw: yaw(t + h), pitch: pitch(t + h), roll: roll(t + h))
                let d = a.transposed * b, m = mounts[side]!, toSensor = m.transposed
                var s = SensorSample(t: t, q: Quat(matrix: r * m), acc: toSensor * (r.transposed * Vec3(0, 0, 9.81)),
                                     gyro: toSensor * Vec3(d.r2.y - d.r1.z, d.r0.z - d.r2.x, d.r1.x - d.r0.y) * (1 / (2 * h)))
                change(&s, side)
                events += e.sensor([s], side: side)
            }
            if i % 104 == 0 {
                events += e.barometer(altitude: 2000 - 3 * max(0, t - 5), t: t)
                events += e.location(LocationFix(t: t, lat: 47 - t * 9e-5, lon: 12, speed: t < 5 ? 0 : 10, course: 180))
            }
        }
        return (events + e.finish()).compactMap { if case .runFinished(let r) = $0 { return r }; return nil }
    }

    func testRotationHasTheSignsOfTheAngles() {
        let right = BootPose(roll: 30, pitch: 0).rotation().matrix, forward = BootPose(roll: 0, pitch: 20).rotation().matrix
        XCTAssertEqual(right.r2.y, 0.5, accuracy: 1e-9)             // the left side of the boot goes up
        XCTAssertLessThan(forward.r2.x, 0)                          // the toe goes down
        let turned = BootPose(roll: 0, pitch: 0).rotation(turned: 90).matrix
        XCTAssertEqual(turned.r1.x, -1, accuracy: 1e-9)             // the toe points to the right
        XCTAssertTrue(BootPose(roll: 50, pitch: -20).rotation(turned: 170).isUnit)
    }

    func testTheRunKeepsAllThreeAxes() throws {
        let e = SessionEngine()
        let run = try XCTUnwrap(ride(e).first)
        let points = run.track.filter { $0.boots != nil }
        XCTAssertGreaterThan(points.count, 200)
        XCTAssertEqual(points.count, run.track.count)
        for p in points {
            for side in Side.allCases {
                let b = try XCTUnwrap(p.pose(side))
                XCTAssertEqual(b.roll, roll(p.t), accuracy: 3)
                XCTAssertEqual(b.pitch, pitch(p.t), accuracy: 3)
                XCTAssertEqual(b.quality, .measured)
                XCTAssertEqual(abs(b.roll - p.boots!.crossSlope), side == .left ? p.edgeLeft : p.edgeRight, accuracy: 1e-9)
            }
        }
        // a right turn from 21 s to 22 s, a left turn after it
        let turn = run.track.headingChange(.left, from: 21, to: 22)
        XCTAssertEqual(try XCTUnwrap(turn), 50, accuracy: 4)
        XCTAssertEqual(try XCTUnwrap(run.track.headingChange(.right, from: 21, to: 22)), 50, accuracy: 4)
        XCTAssertEqual(try XCTUnwrap(run.track.headingChange(.right, from: 22, to: 23)), -50, accuracy: 4)
    }

    /// The zero of the heading is different for each boot and it drifts. Over one turn that hardly matters, over the run it does.
    func testHeadingIsOnlyRelative() throws {
        let run = try XCTUnwrap(ride(SessionEngine(), drift: 0.5).first)
        let p = try XCTUnwrap(run.track.first { $0.t > 20 })
        let difference = try XCTUnwrap(p.pose(.left)?.heading) - XCTUnwrap(p.pose(.right)?.heading)
        XCTAssertGreaterThan(abs(remainder(difference, 360)), 90)       // although the skis are parallel
        XCTAssertEqual(try XCTUnwrap(run.track.headingChange(.left, from: 21, to: 22)), 50, accuracy: 5)
        XCTAssertNil(run.track.headingChange(.left, from: 12, to: 32))
        XCTAssertNil(run.track.headingChange(.left, from: 22, to: 21))
        XCTAssertNil([TrackPoint]().headingChange(.left, from: 0, to: 1))
    }

    func testSilenceLeavesAGap() throws {
        let run = try XCTUnwrap(ride(SessionEngine(), silent: 25..<29).first)
        let inside = run.track.filter { $0.t > 25.2 && $0.t < 29 }
        XCTAssertFalse(inside.isEmpty)      // the way goes on
        XCTAssertTrue(inside.allSatisfy { $0.boots == nil })
        XCTAssertNil(run.track.headingChange(.left, from: 24, to: 30))
        XCTAssertNotNil(run.track.headingChange(.left, from: 30, to: 32))
    }

    func testFilledAndDoubtfulSamplesAreMarked() throws {
        let run = try XCTUnwrap(ride(SessionEngine()) { s, side in
            if side == .left, (25..<26).contains(s.t) { s.reconstructed = true }
            if side == .right, (30..<31).contains(s.t) { s.clockUncertain = true }
        }.first)
        let filled = run.track.filter { $0.t > 25.05 && $0.t < 25.95 }, doubtful = run.track.filter { $0.t > 30.05 && $0.t < 30.95 }
        XCTAssertFalse(filled.isEmpty || doubtful.isEmpty)
        XCTAssertTrue(filled.allSatisfy { $0.pose(.left)?.quality == .filled && $0.pose(.right)?.quality == .measured })
        XCTAssertTrue(doubtful.allSatisfy { $0.boots?.right?.quality == .doubtful && $0.pose(.right) == nil && $0.pose(.left) != nil })
        XCTAssertNil(run.track.first { $0.pose(.left) != nil }?.pose(.left, measured: false))
    }

    /// Swapped sensors: the same rule as for the rating of the turns.
    func testSwappedSidesAreDoubtful() throws {
        let e = SessionEngine()
        e.enforceQuality = true
        e.wrongSide = true
        let run = try XCTUnwrap(ride(e).first)
        XCTAssertTrue(run.track.contains { $0.boots != nil })
        XCTAssertTrue(run.track.allSatisfy { $0.pose(.left) == nil && $0.pose(.right) == nil })
    }

    /// The orientation from before a pause by hand is neither shown during it nor counted into the next run, and the links are judged again.
    func testAPauseByHandSeparatesTheOrientation() throws {
        let e = SessionEngine()
        e.enforceQuality = true
        let feed: (inout SensorSample, Side) -> Void = { s, side in e.health.add([s], side: side, arrival: s.t + 0.02) }
        var first: FinishedRun?
        var resumed = 0.0
        let runs = ride(e, seconds: 80) { s, side in
            feed(&s, side)
            if side == .left, s.t >= 35, first == nil {
                XCTAssertNotNil(e.live.boots)
                for case .runFinished(let r) in e.pause() { first = r }
                XCTAssertNil(e.live.boots)
            }
            if side == .left, s.t >= 38, resumed == 0 {
                XCTAssertNil(e.live.boots)
                e.resume()
                resumed = s.t
            }
        }
        let a = try XCTUnwrap(first), b = try XCTUnwrap(runs.last)
        XCTAssertEqual(runs.count, 1)
        XCTAssertLessThanOrEqual(try XCTUnwrap(a.track.last?.t), 35)
        XCTAssertGreaterThan(try XCTUnwrap(b.track.first?.t), resumed)
        XCTAssertNotNil(a.track.headingChange(.left, from: 30, to: 32))
        XCTAssertNil((a.track + b.track).headingChange(.left, from: 33, to: resumed + 5))
        XCTAssertNotNil(b.track.headingChange(.left, from: 60, to: 62))
        XCTAssertNotEqual(b.summary.hasGap, true)
        XCTAssertNotNil(b.summary.quality)
        XCTAssertTrue(b.track.filter { $0.t > resumed + 12 }.allSatisfy { $0.pose(.left) != nil && $0.pose(.right) != nil })
    }

    /// QA 3D-02: in a stem turn the inside boot is still on the old edge when the outside boot has already changed.
    func testEachBootHasItsOwnSide() throws {
        let e = SessionEngine()
        var events: [SessionEngine.Event] = []
        for i in 0..<4000 {
            let t = Double(i) / 100
            func roll(_ t: Double) -> Double { 35 * sin(.pi * t / 2) }
            let right = roll(t) > 0         // a right turn: the left boot is outside, the right one follows 0.3 s later
            events += e.process(t: t, BodySample(roll: roll(right ? t : t - 0.3)), BodySample(roll: roll(right ? t - 0.3 : t)))
            if i % 100 == 0 {
                events += e.barometer(altitude: 2000 - 3 * t, t: t)
                events += e.location(LocationFix(t: t, lat: 47 - t * 9e-5, lon: 12, speed: 10, course: 180))
            }
        }
        events += e.finish()
        let run = try XCTUnwrap(events.compactMap { if case .runFinished(let r) = $0 { return r }; return nil }.first as FinishedRun?)
        let stored = try XCTUnwrap(TrackCodec.decode(TrackCodec.encode(run.track)))
        for (track, limit) in [(run.track, 1e-9), (stored, 0.006)] {
            var opposite = 0
            for p in track {
                let l = try XCTUnwrap(p.signedEdge(.left)), r = try XCTUnwrap(p.signedEdge(.right))
                XCTAssertEqual(abs(l), p.edgeLeft, accuracy: limit)
                XCTAssertEqual(abs(r), p.edgeRight, accuracy: limit)
                let start = p.t.truncatingRemainder(dividingBy: 4)
                if (0.05..<0.25).contains(start) {      // a right turn begins
                    XCTAssertGreaterThan(l, 0)
                    XCTAssertLessThan(r, 0)
                    opposite += 1
                }
            }
            XCTAssertGreaterThan(opposite, 5)
        }
        XCTAssertNil(run.track[0].signedEdge(.left, measured: false))
        var old = run.track[0]
        old.boots = nil
        XCTAssertNil(old.signedEdge(.left))
    }

    /// The right link loses every fifth sample. The turns are not rated then, and the angles are no measurement to show.
    func testABadLinkIsDoubtful() throws {
        for bad in [false, true] {
            let e = SessionEngine()
            e.enforceQuality = true
            let run = try XCTUnwrap(ride(e) { s, side in
                if bad, side == .right, Int((s.t * 104).rounded()) % 5 == 0 { s.reconstructed = true }
                e.health.add([s], side: side, arrival: s.t + 0.02)
            }.first)
            let late = run.track.filter { $0.t > 20 }
            XCTAssertFalse(late.isEmpty)
            XCTAssertTrue(late.allSatisfy { ($0.pose(.left) == nil) == bad })
        }
    }

    func testThePhoneHasNoBoots() {
        let e = SessionEngine(phone: true)
        for i in 0..<500 {
            _ = e.phone(PhoneSample(t: Double(i) / 100, gravity: Vec3(0, -1, 0), rotation: Vec3(), acceleration: Vec3(0, -1, 0)))
            if i % 100 == 0 { _ = e.location(LocationFix(t: Double(i) / 100, lat: 47, lon: 12, speed: 9, course: 180)) }
        }
        XCTAssertNil(e.live.boots)
        XCTAssertEqual(e.wholeSession()?.track.isEmpty, false)
        XCTAssertEqual(e.wholeSession()?.track.allSatisfy { $0.boots == nil }, true)
    }

    func testOldLiveValuesAreNotTakenForAnotherTime() throws {
        let e = SessionEngine()
        _ = ride(e, seconds: 20)
        let t = e.live.bootsTime, fix = LocationFix(t: t, lat: 47, lon: 12, speed: 10, course: 180)
        XCTAssertNotNil(e.live.boots)
        XCTAssertNotNil(TrackPoint(t: t + 0.1, fix: fix, speed: 10, alt: 0, live: e.live).boots)
        XCTAssertNil(TrackPoint(t: t - 0.6, fix: fix, speed: 10, alt: 0, live: e.live).boots)
        _ = e.barometer(altitude: 1900, t: t + 2)
        XCTAssertNil(e.live.boots)
    }
}
