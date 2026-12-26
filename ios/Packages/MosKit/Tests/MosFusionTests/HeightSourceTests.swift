import XCTest
@testable import MosFusion

final class HeightSourceTests: XCTestCase {
    func testTheBarometerIsSetToSeaLevelOnce() {
        var h = HeightSource(hasBarometer: true, start: 100)
        XCTAssertNil(h.barometer(0, t: 101))
        XCTAssertEqual(h.height(at: 101), 0)
        XCTAssertNil(h.location(altitude: 1800, accuracy: 30, t: 101))      // too rough so early
        XCTAssertNil(h.location(altitude: 1800, accuracy: 5, t: 102))       // the barometer is what counts
        XCTAssertEqual(h.barometer(-10, t: 103), 1790)
        XCTAssertNil(h.location(altitude: 1700, accuracy: 5, t: 104))
        XCTAssertEqual(h.height(at: 104), 1790)
    }

    func testARoughPositionHasToDoAfterAWhile() {
        var h = HeightSource(hasBarometer: true, start: 0)
        _ = h.barometer(0, t: 21)
        XCTAssertNil(h.location(altitude: 1800, accuracy: 60, t: 21))
        XCTAssertEqual(h.barometer(-1, t: 22), 1799)
    }

    func testABarometerThatNeverSendsLeavesItToGPS() {
        var h = HeightSource(hasBarometer: true, start: 0)
        XCTAssertNil(h.location(altitude: 1800, accuracy: 5, t: 10))
        XCTAssertEqual(h.height(at: 10), 1800)
        XCTAssertEqual(h.location(altitude: 1795, accuracy: 5, t: 21), 1795)
        XCTAssertNil(h.location(altitude: 1790, accuracy: 25, t: 22))
        XCTAssertNil(h.location(altitude: 1790, accuracy: -1, t: 23))
        XCTAssertFalse(h.barometerWorks)
        // it begins late: no step, whatever GPS says by now
        XCTAssertEqual(h.location(altitude: 1780, accuracy: 5, t: 24), 1780)
        XCTAssertEqual(h.barometer(0.5, t: 25), 1780)
        XCTAssertNil(h.location(altitude: 1772, accuracy: 5, t: 25))
        XCTAssertEqual(h.barometer(-1.5, t: 26), 1778)
        var none = HeightSource(hasBarometer: false, start: 0)
        XCTAssertEqual(none.location(altitude: 1800, accuracy: 5, t: 1), 1800)
    }

    func testAFrozenBarometerIsNoHeightAndNoJump() {
        var h = HeightSource(hasBarometer: true, start: 0)
        _ = h.barometer(0, t: 1)
        _ = h.location(altitude: 1800, accuracy: 5, t: 1)
        XCTAssertEqual(h.height(at: 6), 1800)
        // neither the old value nor GPS yet
        XCTAssertNil(h.location(altitude: 1750, accuracy: 5, t: 20))
        XCTAssertEqual(h.height(at: 20), 0)
        XCTAssertEqual(h.barometer(-52, t: 21), 1748)
        XCTAssertEqual(h.height(at: 21), 1748)
    }

    func testGPSGoesOnWhereTheBarometerFellSilent() {
        var h = HeightSource(hasBarometer: true, start: 0)
        _ = h.barometer(0, t: 1)
        _ = h.location(altitude: 1800, accuracy: 5, t: 1)
        for t in 2...20 { _ = h.barometer(0, t: Double(t)); XCTAssertNil(h.location(altitude: 1830, accuracy: 5, t: Double(t))) }
        XCTAssertNil(h.location(altitude: 1790, accuracy: 5, t: 40))
        // 60 m lower than beside the last value of the barometer, however far off GPS is
        XCTAssertEqual(h.location(altitude: 1770, accuracy: 5, t: 41) ?? 0, 1740, accuracy: 4)
        XCTAssertNil(h.location(altitude: 1500, accuracy: 30, t: 42))
        XCTAssertEqual(h.height(at: 42), 1740, accuracy: 4)
        XCTAssertEqual(h.height(at: 48), 0)
        let last = h.location(altitude: 1760, accuracy: 5, t: 50)
        XCTAssertEqual(h.barometer(-55, t: 51), last)
        XCTAssertEqual(h.barometer(-58, t: 52) ?? 0, (last ?? 0) - 3, accuracy: 1e-9)
        XCTAssertNil(h.location(altitude: 1700, accuracy: 5, t: 53))
        // GPS is lost as well: the barometer still knows how far it has come
        XCTAssertEqual(h.barometer(-108, t: 200) ?? 0, (last ?? 0) - 53, accuracy: 1e-9)

        var never = HeightSource(hasBarometer: true, start: 0, base: 0)
        _ = never.barometer(1800, t: 1)
        XCTAssertEqual(never.location(altitude: 1700, accuracy: 5, t: 60), 1800)
        XCTAssertEqual(never.location(altitude: 1690, accuracy: 5, t: 61), 1790)
    }

    func testOneValueWithoutABaseDoesNotBlockGPS() {
        var h = HeightSource(hasBarometer: true, start: 0)
        _ = h.barometer(3, t: 1)
        XCTAssertNil(h.location(altitude: 1800, accuracy: 5, t: 15))
        XCTAssertEqual(h.location(altitude: 1800, accuracy: 5, t: 30), 1800)
        XCTAssertEqual(h.height(at: 30), 1800)
    }

    func testOnlyMeasuredSpeedAndCourseCount() {
        func fix(_ v: Double, _ va: Double, _ c: Double, _ ca: Double) -> LocationFix {
            LocationFix(t: 0, lat: 47, lon: 12, speed: v, speedAccuracy: va, course: c, courseAccuracy: ca, accuracy: 5)
        }
        XCTAssertEqual(fix(9, 0.5, 180, 4), LocationFix(t: 0, lat: 47, lon: 12, speed: 9, course: 180, accuracy: 5))
        XCTAssertEqual(fix(9, -1, 180, 4).speed, -1)
        XCTAssertEqual(fix(9, -1, 180, 4).course, 180)
        XCTAssertEqual(fix(9, 0.5, 180, -1).course, -1)
        XCTAssertEqual(fix(9, 0.5, 180, -1).speed, 9)
        XCTAssertEqual(fix(-1, 0.5, -1, 4).speed, -1)
        XCTAssertEqual(fix(0, 0, 0, 0), LocationFix(t: 0, lat: 47, lon: 12, speed: 0, course: 0, accuracy: 5))
    }

    /// A phone run where GPS gives positions but no speed from 60 s to 80 s, or always one.
    private func ride(lost: ClosedRange<Double>?, error: Double = 4, barometerUntil: Double = .infinity) -> (track: [TrackPoint], live: [LiveState], distance: Double) {
        let e = SessionEngine(phone: true)
        var live: [LiveState] = []
        for i in 0..<12_000 {
            let t = Double(i) / 100, s = sin(.pi * t / 1.2)
            _ = e.phone(PhoneSample(t: t, gravity: Vec3(0, -1, 0), rotation: Vec3(0, -0.8 * s, 0), acceleration: Vec3(0.9 * s, -1, 0)))
            guard i % 100 == 0 else { continue }
            if t <= barometerUntil { _ = e.barometer(altitude: 2000 - 3 * t, t: t) }
            let unknown = lost?.contains(t) == true
            _ = e.location(LocationFix(t: t, lat: 47 - t * 10 / Geo.metersPerDegree, lon: 12, speed: unknown ? -1 : 10, course: 180, accuracy: error))
            live.append(e.live)
        }
        let all = e.wholeSession()
        return (all?.track ?? [], live, all?.summary.distance ?? 0)
    }

    func testAPositionWithoutASpeedKeepsTheWay() throws {
        let known = ride(lost: nil), lost = ride(lost: 60...80)
        XCTAssertEqual(known.live.last?.state, .run)
        for t in 60...80 { XCTAssertNil(lost.live[t].knownSpeed, "\(t)") }
        XCTAssertNotNil(lost.live[81].knownSpeed)
        // every point has the position of its own time, none stays where the speed was lost
        let part = lost.track.filter { (62.0...80).contains($0.t) }
        XCTAssertGreaterThan(part.count, 100)
        for p in part {
            XCTAssertLessThan(abs((47 - p.lat) * Geo.metersPerDegree - p.t * 10), 12)
            XCTAssertNil(p.knownSpeed)
        }
        XCTAssertEqual(lost.distance, known.distance, accuracy: 1)
        XCTAssertEqual(ride(lost: 60...130).distance, known.distance, accuracy: 11)      // up to the last position far enough away
        // positions that wander within their error are no way
        let e = SessionEngine(phone: true)
        for i in 0..<100 { _ = e.location(LocationFix(t: Double(i), lat: 47 + (i % 2 == 0 ? 0 : 20 / Geo.metersPerDegree), lon: 12, speed: -1, course: -1, accuracy: 15)) }
        XCTAssertEqual(e.live.distance, 0)
    }

    func testTheTrackHasNoHeightFromBeforeASilence() {
        let track = ride(lost: nil, barometerUntil: 70).track
        XCTAssertTrue(track.filter { (20.0...70).contains($0.t) }.allSatisfy { $0.alt > 1700 })
        XCTAssertTrue(track.filter { $0.t > 76 }.allSatisfy { $0.alt == 0 })
        XCTAssertFalse(track.filter { $0.t > 76 }.isEmpty)
    }

    /// Two runs of 120 s with a lift of 300 s between them, heights as the app passes them on. The barometer works outside `silent`.
    /// GPS stands 35 m too high and wavers by some metres.
    private func day(silent: Range<Double>?) -> (runs: [FinishedRun], descent: Double) {
        let e = SessionEngine(phone: true)
        var h = HeightSource(hasBarometer: true, start: 0), runs: [FinishedRun] = []
        func pass(_ a: Double?, _ t: Double) -> [SessionEngine.Event] {
            guard let a else { return [] }
            return e.barometer(altitude: a, t: t)
        }
        func keep(_ events: [SessionEngine.Event]) { for case .runFinished(let r) in events { runs.append(r) } }
        for i in 0..<62_000 {
            let t = Double(i) / 100, down = t < 120 || (430..<550).contains(t), up = (125..<425).contains(t)
            let s = down ? sin(.pi * t / 1.2) : 0
            keep(e.phone(PhoneSample(t: t, gravity: Vec3(0, -1, 0), rotation: Vec3(0, -0.8 * s, 0), acceleration: Vec3(0.9 * s, -1, 0))))
            guard i % 100 == 0 else { continue }
            let first = min(t, 120), lift = min(max(t - 125, 0), 300), second = min(max(t - 430, 0), 120)
            let real = 2000 - 3 * first + 1.2 * lift - 3 * second, way = 10 * first - 4 * lift + 10 * second
            if silent?.contains(t) != true { keep(pass(h.barometer(real - 2000, t: t), t)) }
            let gps = real + 35 + 4 * sin(t / 25) + 1.5 * sin(t * 2.1)
            keep(pass(h.location(altitude: gps, accuracy: 6, t: t), t))
            keep(e.location(LocationFix(t: t, lat: 47 - way / Geo.metersPerDegree, lon: 12, speed: down ? 10 : up ? 4 : 0,
                                        course: up ? 0 : 180, accuracy: 4)))
        }
        keep(e.finish())
        return (runs, e.wholeSession()?.summary.descent ?? 0)
    }

    func testABarometerThatFailsDuringTheDayLosesNoRun() throws {
        let known = day(silent: nil)
        XCTAssertEqual(known.runs.count, 2)
        // for good in the first run, in the lift, in the second run; and for a while in a run, over the lift
        for silent in [60..<1e9, 200..<1e9, 470..<1e9, 40..<90, 100..<450, 200..<300] as [Range<Double>] {
            let r = day(silent: silent)
            XCTAssertEqual(r.runs.count, 2, "\(silent)")
            XCTAssertEqual(r.descent, known.descent, accuracy: 15, "\(silent)")
            for (a, b) in zip(r.runs, known.runs) {
                XCTAssertEqual(a.summary.descent, b.summary.descent, accuracy: 15, "\(silent)")
                XCTAssertEqual(a.summary.end, b.summary.end, accuracy: 5, "\(silent)")
                XCTAssertEqual(a.turns.count, b.turns.count, accuracy: 2, "\(silent)")
            }
        }
    }
}
