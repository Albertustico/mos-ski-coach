import Foundation
import XCTest
@testable import MosFusion
@testable import MosBLE

final class QualityTests: XCTestCase {
    private func turn(_ modify: (Int, inout BodySample, inout BodySample) -> Void = { _,_,_ in }) throws -> TurnMetrics {
        var rows: [PairedSample] = []
        for i in -30...100 {
            let t = Double(i)/100
            let wave = sin(t * Double.pi)
            var a = BodySample(roll: 45*wave, pitch: 1, yawRate: -40, g: 1+0.7*abs(wave))
            var b = a
            modify(i,&a,&b)
            rows.append(PairedSample(t: t, left: a, right: b))
        }
        return try XCTUnwrap(TurnAnalyzer.analyze(rows, span: TurnSpan(start: 0,end: 1,sign: 1)))
    }

    func testBalanceApexAndExit() throws {
        let good = try turn()
        let rear = try turn { i,a,b in
            if i >= 80 { a.pitch = -6; b.pitch = -6 }
        }
        let braking = try turn { i,a,b in
            if (39...61).contains(i) { a.linX = -5; b.linX = -5 }
        }
        XCTAssertFalse(good.backseat)
        XCTAssertTrue(rear.backseat)
        XCTAssertLessThan(rear.quality!.balance,good.quality!.balance)
        XCTAssertLessThan(braking.quality!.balance,good.quality!.balance)
    }

    func testEngagementAtEqualPeak() throws {
        let early = try turn()
        let late = try turn { i,a,b in
            if i >= 0 {
                let v = 45*sin(Double.pi * pow(Double(i)/100,3))
                a.roll = v; b.roll = v
                if i < 65 { a.g = 1; b.g = 1 }
            }
        }
        XCTAssertEqual(early.maxEdge,late.maxEdge,accuracy: 0.1)
        XCTAssertLessThan(try XCTUnwrap(early.engagementMS),0)
        XCTAssertGreaterThan(try XCTUnwrap(late.engagementMS),0)
        XCTAssertGreaterThan(early.quality!.edging,late.quality!.edging)
    }

    func testRotaryDetectsJerkWedgeAndAFrame() throws {
        let good = try turn()
        let chatter = try turn { i,a,b in
            a.linY = i.isMultiple(of: 2) ? 4 : -4; b.linY = a.linY
        }
        let wedge = try turn { _,a,b in
            a.roll = a.roll/5 + 11; b.roll = b.roll/5 - 11       // both on their inside edges
        }
        let apart = try turn { _,a,b in a.roll *= 0.5; b.roll *= 0.5; b.yawRate = 0 }
        let frame = try turn { _,_,b in b.roll *= 0.25 }
        XCTAssertTrue(chatter.drift == true)
        XCTAssertTrue(wedge.wedge == true)
        XCTAssertFalse(wedge.aFrame, "the same difference has one name")
        XCTAssertTrue(apart.wedge == false, "boots that turn differently on the same edges are no snowplough")
        XCTAssertTrue(good.wedge == false && frame.wedge == false)
        XCTAssertTrue(frame.aFrame)
        for t in [chatter,wedge,apart,frame] { XCTAssertLessThan(t.quality!.rotary,good.quality!.rotary) }
    }

    /// With more edge the inside boot of a snowplough comes over, as in an A-frame. Only the edge change tells them apart, and the
    /// score is the same either way.
    func testASnowploughWithMoreEdgeIsNoClearAFrame() throws {
        let steep = try turn { _,a,b in a.roll = a.roll*0.4 + 7; b.roll = b.roll*0.4 - 7 }
        let frame = try turn { _,a,b in a.roll *= 0.5; b.roll *= 0.12 }
        let stem = try turn { i,a,b in if i < 50 { a.roll = a.roll*0.4 + 7; b.roll = b.roll*0.4 - 7 } else { a.roll *= 0.5; b.roll *= 0.12 } }
        XCTAssertTrue(steep.aFrame && steep.wedge == false && steep.apartAtChange == true && !steep.isClearAFrame)
        for m in [frame, stem] { XCTAssertTrue(m.aFrame && m.apartAtChange == false && m.isClearAFrame) }
        XCTAssertFalse(try turn().isClearAFrame)
        var old = frame
        old.apartAtChange = nil
        XCTAssertTrue(old.isClearAFrame)
    }

    func testRhythmAndWeights() throws {
        var m = try turn()
        XCTAssertEqual(try XCTUnwrap(m.transitionMS),160)
        var q = try XCTUnwrap(m.quality)
        let previous = [m,m,m]
        q.time(m,previous: previous)
        let consistent = q.rhythm
        m.duration = 1.4
        q.time(m,previous: previous)
        XCTAssertLessThan(q.rhythm,consistent)
        let uneven = q.rhythm
        m.transitionMS = 600
        q.time(m,previous: previous)
        XCTAssertLessThan(q.rhythm,uneven)
        XCTAssertEqual(TurnQuality(balance: 100,edging: 100,rotary: 100,rhythm: 100).iq,160)
        XCTAssertEqual(TurnQuality(balance: 100,edging: 0,rotary: 0,rhythm: 0).iq,48)
        let summary = RunSummary(turns: previous)
        XCTAssertEqual(try JSONDecoder().decode(RunSummary.self,from: JSONEncoder().encode(summary)),summary)
    }

    func testMountConvergenceAndGuard() throws {
        for angle in [3.0,-3.0,12.0] {
            var c = Calibrator()
            c.restore(MountCalibration(rBS: .identity,theta0: 0))
            let q = Quat(cos(angle*rad/2),sin(angle*rad/2),0,0)
            var s = SensorSample(t: 0,q: q,acc: q.matrix.transposed * Vec3(0,0,9.81),gyro: Vec3(0.01,0,0))
            s.lowRate = true
            for i in 0...300 {
                s.t = Double(i)/10
                _ = c.process(s,speed: 0)
                if i == 19 { XCTAssertEqual(c.gyroBias,Vec3()) }
            }
            let body = try XCTUnwrap(c.body(s))
            XCTAssertEqual(body.roll,angle == 12 ? 12 : 0,accuracy: 0.5)
            XCTAssertEqual(c.gyroBias.x,0.01,accuracy: 0.001)
            let r = try XCTUnwrap(c.mount).rBS
            XCTAssertEqual(r.r0.dot(r.r2),0,accuracy: 1e-8)
            XCTAssertEqual(r.r1.norm,1,accuracy: 1e-8)
        }
    }

    func testMovingWindowRejected() {
        var c = Calibrator()
        c.restore(MountCalibration(rBS: .identity,theta0: 0))
        for i in 0...500 {
            let a = Vec3(i.isMultiple(of: 2) ? 0.6 : -0.6,0,9.81)
            _ = c.process(SensorSample(t: Double(i)/100,q: Quat(),acc: a,gyro: Vec3(0,0,0.01)),speed: 0)
        }
        XCTAssertEqual(c.gyroBias,Vec3())
    }

    private func packet(_ seq: UInt16,_ index: Int,slow: Bool = false) -> MosProtocol.ImuPacket {
        var rows: [SensorSample] = []
        for i in index..<(index+4) {
            let x = Double(i)
            var s = SensorSample(t: x/104,q: Quat(index == 0 ? 1 : -1),acc: Vec3(x,0,0),gyro: Vec3(0,x,0))
            s.lowRate = slow
            rows.append(s)
        }
        return MosProtocol.ImuPacket(seq: seq,still: false,biasKnown: true,freefall: false,samples: rows)
    }

    func testInterpolationAndWrap() {
        var r = PacketRecovery()
        _ = r.accept(packet(65535,0))
        let rows = r.accept(packet(1,8))
        XCTAssertEqual(rows.count,8)
        for i in 0..<4 {
            XCTAssertTrue(rows[i].reconstructed)
            XCTAssertEqual(rows[i].acc.x,Double(i+4),accuracy: 1e-9)
            XCTAssertEqual(rows[i].gyro.y,Double(i+4),accuracy: 1e-9)
            XCTAssertEqual(rows[i].t,Double(i+4)/104,accuracy: 1e-9)
            XCTAssertEqual(rows[i].q.matrix,.identity)
        }
        XCTAssertTrue(r.accept(packet(1,8)).isEmpty)
        XCTAssertTrue(r.accept(packet(0,4)).isEmpty)
        XCTAssertEqual(r.accept(packet(4,20)).count,4)
        XCTAssertEqual(r.accept(packet(6,28,slow: true)).count,4)
        XCTAssertEqual(r.accept(packet(8,36)).count,4)
        XCTAssertEqual(r.accept(packet(10,55)).count,4)
    }

    func testLiftRequiresContinuousQuietClimb() {
        var d = LiftDetector()
        _ = d.step(altitude: 1000)
        XCTAssertEqual(d.step(altitude: 998,speed: 12,edgeChanges: 3,quickLift: true),.run)
        for i in 1...15 {
            XCTAssertNotEqual(d.step(altitude: 998+Double(i),quickLift: true),.lift)
        }
        _ = d.step(altitude: 1014,rollVariance: 8,quickLift: true)
        var transitions = 0
        for i in 1...32 {
            let old = d.state
            let next = d.step(altitude: 1014+Double(i),quickLift: true)
            if next == .lift && old != next { transitions += 1; XCTAssertEqual(i,16) }
        }
        XCTAssertEqual(transitions,1)
    }

    func testPercentilesExpireAndSensitivity() {
        var n = SnowNormalizer()
        for i in 0..<140 { n.update(Double(i)/4,rms: i.isMultiple(of: 2) ? 35 : 80) }
        XCTAssertLessThan(n.scale,0.8)
        n.update(350,rms: 90)
        XCTAssertEqual(n.scale,1)
        var a = MotionAnalyzer()
        for i in 0...65 { a.sample(Double(i)/100,0,0x8019,0x8019,sensitivity: 1.3) }
        XCTAssertEqual(a.snow,.hard)
        for i in 66...130 { a.sample(Double(i)/100,0,0x8019,0x8019,sensitivity: 0.8) }
        XCTAssertEqual(a.snow,.grip)
    }

    func testNoPingWithOnlyMomentaryAlignment() {
        var detector = ApexDetector()
        for i in 0...100 {
            let a = BodySample(roll: 40*sin(Double(i)*Double.pi/100),g: 1.4)
            var b = a
            if i < 50 { b.yawRate = 30 }
            XCTAssertNil(detector.push(PairedSample(t: Double(i)/100,left: a,right: b)))
        }
    }

    func testSinglePingAndRearm() {
        var detector = ApexDetector()
        var hits: [Double] = []
        for i in 0...200 {
            let a = BodySample(roll: 40*sin(Double(i)*Double.pi/100),g: 1.4)
            if let peak = detector.push(PairedSample(t: Double(i)/100,left: a,right: a)) { hits.append(peak) }
        }
        XCTAssertEqual(hits,[40,40])
    }
}
