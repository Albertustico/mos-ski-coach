import XCTest
@testable import MosCore

/// Straight line to the north with constant speed, one point per second.
func line(speed: Double, seconds: Int, from lat: Double = 47, t0: Double = 1000) -> [GeoPoint] {
    (0...seconds).map { i in GeoPoint(lat: lat + Double(i) * speed / 111_195, lon: 12, alt: 1000, time: t0 + Double(i), speed: speed) }
}

final class TrackTests: XCTestCase {
    func testDistanceAndBearing() {
        XCTAssertEqual(GeoMath.distance(47, 12, 48, 12), 111_195, accuracy: 50)
        XCTAssertEqual(GeoMath.bearing(47, 12, 48, 12), 0, accuracy: 0.01)
        XCTAssertEqual(GeoMath.bearing(0, 0, 0, 1), 90, accuracy: 0.01)
        XCTAssertEqual(GeoMath.paceText(GeoMath.pace(1000.0 / 330)), "5:30")
        XCTAssertEqual(GeoMath.paceText(GeoMath.pace(0)), "–")
    }
    func testFilter() {
        var f = GpsFilter()
        XCTAssertEqual(f.check(GeoPoint(lat: 47, lon: 12, time: 0, accuracy: 200)), .inaccurate)
        XCTAssertEqual(f.check(GeoPoint(lat: 47, lon: 12, time: 0, accuracy: -1)), .inaccurate)
        XCTAssertEqual(f.check(GeoPoint(lat: 47, lon: 12, time: 1)), .accepted)
        XCTAssertEqual(f.check(GeoPoint(lat: 47, lon: 12, time: 1)), .old)
        XCTAssertEqual(f.check(GeoPoint(lat: 47.01, lon: 12, time: 2)), .jump)
        XCTAssertEqual(f.check(GeoPoint(lat: 47.0001, lon: 12, time: 3)), .accepted)
    }
    func testFilterRecoversAfterAWrongStart() {
        var f = GpsFilter()
        _ = f.check(GeoPoint(lat: 47, lon: 12, time: 0))
        let v = (1...5).map { f.check(GeoPoint(lat: 47.1, lon: 12, time: Double($0))) }
        XCTAssertEqual(v.last, .accepted)
    }
    func testStats() {
        let s = TrackBuilder.stats(line(speed: 4, seconds: 300))
        XCTAssertEqual(s.distance, 1200, accuracy: 2)
        XCTAssertEqual(s.average, 4, accuracy: 0.02)
        XCTAssertEqual(s.moving, 300, accuracy: 1e-6)
        XCTAssertEqual(s.ascent, 0)
        let still = TrackBuilder.stats(line(speed: 0, seconds: 60))
        XCTAssertEqual(still.moving, 0)
        XCTAssertEqual(TrackBuilder.stats([]).distance, 0)
    }
    func testSplits() {
        let s = Splits.perKilometre(line(speed: 4, seconds: 600))
        XCTAssertEqual(s.count, 2)
        XCTAssertEqual(s[0], 250, accuracy: 1)
        XCTAssertEqual(s[1], 250, accuracy: 1)
    }
    func testGhost() throws {
        let g = try XCTUnwrap(Ghost(points: line(speed: 3, seconds: 400), name: "alt"))
        let l = g.lead(distance: 400, time: 100)
        XCTAssertEqual(l.metres, 100, accuracy: 1)
        XCTAssertEqual(l.seconds, 33.3, accuracy: 0.5)
        XCTAssertLessThan(Ghost(pace: 300).lead(distance: 900, time: 300).metres, 0)
        XCTAssertNil(Ghost(points: [], name: "leer"))
    }
    func testRunCompare() throws {
        let a = line(speed: 5, seconds: 200), b = line(speed: 10, seconds: 100, t0: 9000)
        let r = try XCTUnwrap(RunCompare.compare(reference: a, own: b))
        XCTAssertEqual(r.coverage, 1, accuracy: 0.02)
        XCTAssertEqual(r.gates.last?.reference ?? 0, 2 * (r.gates.last?.own ?? 0), accuracy: 10)
        XCTAssertNil(RunCompare.compare(reference: a, own: line(speed: 5, seconds: 200, from: 48)))
    }
    func testGpxRoundTrip() throws {
        let f = GPXFile(name: "Tal & Berg <1>", points: line(speed: 4, seconds: 3), waypoints: [.init(name: "Hütte", lat: 47.5, lon: 12.5)])
        let g = try XCTUnwrap(GPXFile.parse(f.data()))
        XCTAssertEqual(g.name, f.name)
        XCTAssertEqual(g.waypoints, f.waypoints)
        XCTAssertEqual(g.points.count, 4)
        XCTAssertEqual(g.points[3].lat, f.points[3].lat, accuracy: 1e-6)
        XCTAssertEqual(g.points[3].time, 1003)
        XCTAssertNil(GPXFile.parse(Data("kein xml".utf8)))
        XCTAssertEqual(GPXFile.csv(f.points).split(separator: "\n").count, 5)
    }
}

final class DescentTests: XCTestCase {
    /// Lift 200 m up, then a descent with a 40 s stop, then the lift again.
    func testLiftDescentStopLift() {
        var d = DescentDetector(), t = 0.0, alt = 1000.0, events: [DescentDetector.Event] = []
        d.start(at: 0)
        func run(_ seconds: Int, _ rate: Double, _ v: Double) {
            for _ in 0..<seconds { t += 1; alt += rate; events += d.add(t: t, altitude: alt, speed: v) }
        }
        run(100, 2, 4)
        XCTAssertEqual(d.state, .lift)
        run(60, -2, 10); run(40, 0, 0); run(40, -2, 10)
        XCTAssertEqual(d.state, .descent)
        run(60, 2, 4)
        let done = events.compactMap { e -> DescentDetector.Descent? in if case .finished(let x) = e { return x }; return nil }
        XCTAssertEqual(done.count, 1, "a short stop does not split the descent")
        XCTAssertEqual(done.first?.drop ?? 0, 200, accuracy: 10)
        XCTAssertGreaterThan(d.liftTime, 60)
        XCTAssertGreaterThan(d.descentTime, 60)
    }
    func testStopEndsOpenDescent() {
        var d = DescentDetector()
        d.start(at: 0)
        for i in 1...60 { _ = d.add(t: Double(i), altitude: 2000 - Double(i) * 2, speed: 10) }
        XCTAssertEqual(d.stop(at: 60).count, 1)
        XCTAssertEqual(d.state, .idle)
    }
    func testNoiseIsNoDescent() {
        var d = DescentDetector()
        d.start(at: 0)
        for i in 1...300 { XCTAssertFalse(d.add(t: Double(i), altitude: 1000 + (i % 2 == 0 ? 2 : -2), speed: 0.2).contains { if case .finished = $0 { return true }; return false }) }
        XCTAssertTrue(d.stop(at: 300).isEmpty)
    }
    func testSpeedAnnouncer() {
        var a = SpeedAnnouncer(interval: 60, change: 15)
        XCTAssertNil(a.update(speed: 10, accuracy: 80, t: 0))
        XCTAssertEqual(a.update(speed: 10, accuracy: 5, t: 0), "36 Kilometer pro Stunde.")
        XCTAssertNil(a.update(speed: 20, accuracy: 5, t: 10))
        XCTAssertNotNil(a.update(speed: 20, accuracy: 5, t: 16))
        XCTAssertNil(a.update(speed: 20, accuracy: 5, t: 40))
        XCTAssertNil(a.update(speed: 200, accuracy: 5, t: 400))
    }
}

final class TransitTests: XCTestCase {
    let stop = TransitAlarmLogic.Stop(name: "Markt", lat: 47.1, lon: 12)
    func point(_ metres: Double, _ t: Double, accuracy: Double = 10) -> GeoPoint { GeoPoint(lat: 47.1 - metres / 111_195, lon: 12, time: t, accuracy: accuracy) }

    func testFiresOnceInsideTheRadius() {
        var a = TransitAlarmLogic(stop: stop)
        guard case .far = a.update(point(2000, 0)) else { return XCTFail() }
        guard case .alarm(let d, .radius) = a.update(point(290, 300)) else { return XCTFail() }
        XCTAssertEqual(d, 290, accuracy: 2)
        XCTAssertEqual(a.update(point(100, 301)), .alreadyFired)
        a.rearm()
        guard case .alarm = a.update(point(100, 302)) else { return XCTFail() }
    }
    func testFastBusIsPredicted() {
        var a = TransitAlarmLogic(stop: stop)
        _ = a.update(point(460, 0))
        guard case .alarm(_, .predicted) = a.update(point(340, 5)) else { return XCTFail() }
    }
    func testPoorSignalNeverAlarmsTooEarly() {
        var a = TransitAlarmLogic(stop: stop)
        XCTAssertEqual(a.update(point(200, 0, accuracy: 1500)), .poorSignal)
        XCTAssertEqual(a.update(point(200, 1, accuracy: -1)), .poorSignal)
        XCTAssertFalse(a.fired)
    }
    func testDrivingAwayDoesNotAlarm() {
        var a = TransitAlarmLogic(stop: stop)
        for i in 0..<20 { if case .alarm = a.update(point(400 + Double(i) * 50, Double(i) * 5)) { XCTFail() } }
    }
    func testMessage() { XCTAssertTrue(TransitAlarmLogic.message("Markt", distance: 287).contains("300 Meter")) }
}

final class BodyTests: XCTestCase {
    func testAngle() {
        XCTAssertEqual(BodyMath.angle(JointPoint(0, 1), JointPoint(0, 0), JointPoint(1, 0)) ?? 0, 90, accuracy: 1e-6)
        XCTAssertNil(BodyMath.angle(JointPoint(0, 1, 0.1), JointPoint(0, 0), JointPoint(1, 0)))
        XCTAssertNil(BodyMath.angle(JointPoint(0, 0), JointPoint(0, 0), JointPoint(1, 0)))
    }
    func testJumpHeight() {
        XCTAssertEqual(BodyMath.jumpHeight(flightTime: 0.5) ?? 0, 0.3066, accuracy: 0.001)
        XCTAssertNil(BodyMath.jumpHeight(flightTime: 3))
        XCTAssertEqual(BodyMath.jumpError(flightTime: 0.5, fps: 240), 0.0102, accuracy: 0.001)
    }
    func testJumpFinder() {
        let s = (0..<240).map { i -> (t: Double, y: Double) in
            let t = Double(i) / 120, x = t - 0.8
            return (t, x > 0 && x < 0.5 ? 4.9 * x * (0.5 - x) : 0)
        }
        let j = JumpFinder.find(s)
        XCTAssertEqual(j.count, 1)
        XCTAssertEqual(j.first?.flight ?? 0, 0.5, accuracy: 0.06)
        XCTAssertTrue(JumpFinder.find(s.map { ($0.t, 0) }).isEmpty)
    }
    func testReps() {
        var c = RepCounter(.pushup), n = 0
        for i in 0..<600 { if c.add(angle: 125 + 45 * cos(Double(i) / 30 * 2 * .pi / 2), t: Double(i) / 30) { n += 1 } }
        XCTAssertEqual(n, 10, accuracy: 1)
        XCTAssertEqual(c.count, n)
        XCTAssertGreaterThan(c.reps[2].quality, 0.5)
        c.correct(by: -100)
        XCTAssertEqual(c.count, 0)
    }
    func testHalfRepsDoNotCount() {
        var c = RepCounter(.squat)
        for i in 0..<300 { XCTAssertFalse(c.add(angle: 150 + 25 * cos(Double(i) / 15), t: Double(i) / 30)) }
        XCTAssertFalse(c.add(angle: nil, t: 20))
    }
    func testCredit() {
        let r = CreditRule(minutesPerRep: 0.5, dailyLimit: 20)
        XCTAssertEqual(r.credit(reps: 30, earnedToday: 0), 15)
        XCTAssertEqual(r.credit(reps: 30, earnedToday: 15), 5)
        XCTAssertEqual(r.credit(reps: 30, earnedToday: 99), 0)
    }
    func testIntervals() {
        let p = IntervalPlan(warmup: 60, work: 30, rest: 20, rounds: 2, cooldown: 60)
        XCTAssertEqual(p.steps.map(\.title), ["Einlaufen", "Schnell 1 von 2", "Locker", "Schnell 2 von 2", "Auslaufen"])
        XCTAssertEqual(p.steps.last?.end, 200)
        XCTAssertEqual(p.step(at: 95)?.title, "Locker")
        XCTAssertNil(p.step(at: 200))
    }
}

final class CognitiveTests: XCTestCase {
    func testReaction() {
        let r = ReactionSummary(times: [50, 200, 300, 250, 4000])
        XCTAssertEqual(r.median, 250)
        XCTAssertEqual(r.falseStarts, 1)
        XCTAssertEqual(r.misses, 1)
        XCTAssertEqual(r.spread ?? 0, 50, accuracy: 1e-9)
        XCTAssertNil(ReactionSummary(times: []).median)
    }
    func testLevel() {
        var l = AdaptiveLevel(level: 3, in: 1...4)
        l.answer(true); l.answer(true); XCTAssertEqual(l.level, 4)
        l.answer(true); l.answer(true); XCTAssertEqual(l.level, 4)
        for _ in 0..<9 { l.answer(false) }
        XCTAssertEqual(l.level, 1)
    }
    func testMathTasks() {
        var r = SeededRandom(7)
        for op in MathTask.Operation.allCases { for level in 1...10 { for _ in 0..<50 {
            let t = MathTask.make(op, level: level, using: &r)
            if op == .divide { XCTAssertEqual(t.result * t.b, t.a) }
            if op == .subtract { XCTAssertGreaterThanOrEqual(t.result, 0) }
        } } }
        var a = SeededRandom(1), b = SeededRandom(1)
        XCTAssertEqual(MathTask.make(.add, level: 3, using: &a), MathTask.make(.add, level: 3, using: &b))
    }
}

final class AudioTests: XCTestCase {
    func tone(_ f: Double, _ n: Int = 4096) -> [Float] { (0..<n).map { Float(0.3 * sin(2 * .pi * f * Double($0) / 48000)) } }
    func testPitch() {
        for f in [82.41, 110, 146.83, 196, 246.94, 329.63, 440] { XCTAssertEqual(AudioMath.pitch(tone(f), rate: 48000) ?? 0, f, accuracy: f * 0.003) }
        XCTAssertNil(AudioMath.pitch([Float](repeating: 0, count: 4096), rate: 48000))
        var r = SeededRandom(3)
        XCTAssertNil(AudioMath.pitch((0..<4096).map { _ in Float.random(in: -0.3...0.3, using: &r) }, rate: 48000))
    }
    func testNotes() {
        XCTAssertEqual(AudioMath.note(440).name, "A4")
        XCTAssertEqual(AudioMath.note(261.63).name, "C4")
        XCTAssertEqual(AudioMath.note(445).cents, 19.6, accuracy: 0.1)
        XCTAssertEqual(AudioMath.dbfs(1), 0)
        XCTAssertEqual(AudioMath.tempo(taps: [0, 0.5, 1, 1.5]) ?? 0, 120, accuracy: 1e-9)
        XCTAssertNil(AudioMath.tempo(taps: [0, 5]))
    }
    func testMotionAlarm() {
        var a = MotionAlarmLogic()
        a.arm(at: 0, delay: 2)
        _ = a.add(t: 2, gravity: (0, 0, -1), acceleration: 0)
        XCTAssertEqual(a.state, .armed)
        _ = a.add(t: 3, gravity: (0, 0, -1), acceleration: 2)
        for i in 0..<40 { _ = a.add(t: 4 + Double(i) / 10, gravity: (0, 0, -1), acceleration: 0.01) }
        XCTAssertEqual(a.state, .armed, "one bump is no theft")
        for i in 0..<20 { _ = a.add(t: 10 + Double(i) / 10, gravity: (1, 0, 0), acceleration: 0.1) }
        guard case .warning = a.state else { return XCTFail() }
        _ = a.add(t: 30, gravity: (1, 0, 0), acceleration: 0)
        XCTAssertEqual(a.state, .alarm)
        a.disarm()
        XCTAssertEqual(a.state, .off)
    }
}

final class NetTests: XCTestCase {
    func testBackoff() {
        XCTAssertEqual(Backoff.delay(attempt: 1), 2)
        XCTAssertEqual(Backoff.delay(attempt: 3), 8)
        XCTAssertNil(Backoff.delay(attempt: 4))
        XCTAssertEqual(Backoff.delay(attempt: 1, retryAfter: 10), 10)
        XCTAssertNil(Backoff.delay(attempt: 1, retryAfter: 3600))
        XCTAssertTrue(Backoff.retryable(status: 429))
        XCTAssertFalse(Backoff.retryable(status: 404))
    }
    func testMarkets() {
        let q = MarketParser.coinGecko(Data(#"{"bitcoin":{"eur":75000.5,"eur_24h_change":-1.25,"last_updated_at":1768400000},"kaputt":{}}"#.utf8))
        XCTAssertEqual(q.count, 1)
        XCTAssertEqual(q.first?.price, 75000.5)
        XCTAssertEqual(MarketParser.frankfurter(Data(#"{"base":"EUR","date":"2026-01-14","rates":{"USD":1.1,"CHF":0.93}}"#.utf8), calendar: cal).map(\.id), ["EUR/CHF", "EUR/USD"])
        XCTAssertEqual(MarketParser.chart(Data(#"{"prices":[[1000,1.5],[2000,2]]}"#.utf8)).map(\.price), [1.5, 2])
        XCTAssertTrue(MarketParser.coinGecko(Data("Fehler".utf8)).isEmpty)
        let h = MarketParser.history(csv: "Datum;Schluss\n02.01.2026;1.234,50\n01.01.2026;99,5", calendar: cal)
        XCTAssertEqual(h.map(\.price), [99.5, 1234.5])
        XCTAssertEqual(MarketParser.history(csv: "Date,Open,Close\n2026-01-02,1,1234.5", calendar: cal).map(\.price), [1234.5])
    }
    func testAlert() {
        let a = PriceAlert(limit: 100, above: true)
        XCTAssertTrue(a.fires(previous: 99, now: 101))
        XCTAssertFalse(a.fires(previous: 101, now: 102), "only when the limit is crossed")
        XCTAssertFalse(a.fires(previous: nil, now: 99))
    }
    func testFlights() {
        let s = #"{"time":1768400000,"states":[["3c6444","DLH123  ","Germany",1768399990,1768399995,12.1,47.5,3000.5,false,200.1,90.0,0,null,3100,"1000",false,0],["abc","","X",null,1,null,null,null,true,null,null,0,null,null,null,false,0]]}"#
        let f = FlightParser.openSky(Data(s.utf8))
        XCTAssertEqual(f?.aircraft.count, 1)
        XCTAssertEqual(f?.aircraft.first?.callsign, "DLH123")
        XCTAssertEqual(f?.aircraft.first?.onGround, false)
        XCTAssertEqual(FlightParser.openSky(Data(#"{"time":1,"states":null}"#.utf8))?.aircraft.count, 0)
        XCTAssertNil(FlightParser.openSky(Data("x".utf8)))
    }
    func testProducts() {
        let p = ProductParser.parse(Data(#"{"code":"1","status":1,"product":{"product_name_de":"Keks","brands":"B","allergens_tags":["en:milk","en:gluten"]}}"#.utf8), source: "OFF")
        XCTAssertEqual(p?.name, "Keks")
        XCTAssertEqual(p?.allergens, ["Milch", "Gluten"])
        XCTAssertNil(ProductParser.parse(Data(#"{"status":0}"#.utf8), source: "OFF"))
        XCTAssertTrue(ProductParser.validCode("3017620422003"))
        XCTAssertFalse(ProductParser.validCode("3017620422004"))
        XCTAssertFalse(ProductParser.validCode("12a"))
    }
}

#if canImport(CryptoKit)
import CryptoKit
final class CryptoTests: XCTestCase {
    func testVault() throws {
        let k = SymmetricKey(size: .bits256), d = Data("geheim".utf8)
        let c = try VaultCrypto.seal(d, key: k, context: "a")
        XCTAssertNil(c.range(of: d))
        XCTAssertEqual(try VaultCrypto.open(c, key: k, context: "a"), d)
        XCTAssertThrowsError(try VaultCrypto.open(c, key: k, context: "b"))
        XCTAssertThrowsError(try VaultCrypto.open(c, key: SymmetricKey(size: .bits256), context: "a"))
    }
    func testBackup() throws {
        let d = Data((0..<5000).map { UInt8(truncatingIfNeeded: $0) })
        var f = try BackupFile.seal(d, password: "Größe 12", rounds: 2000)
        XCTAssertEqual(try BackupFile.open(f, password: "Größe 12"), d)
        XCTAssertThrowsError(try BackupFile.open(f, password: "falsch")) { XCTAssertEqual($0 as? VaultError, .wrongPassword) }
        XCTAssertThrowsError(try BackupFile.open(Data("x".utf8), password: "a")) { XCTAssertEqual($0 as? VaultError, .damaged) }
        f[4] = 9
        XCTAssertThrowsError(try BackupFile.open(f, password: "Größe 12")) { XCTAssertEqual($0 as? VaultError, .unsupportedVersion(9)) }
    }
}
#endif
