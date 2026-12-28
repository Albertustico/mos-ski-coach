import XCTest
import Foundation
@testable import MosFusion
@testable import MosCoachCore

final class AdaptiveTests: XCTestCase {
    private func sample(_ i: Int, steep: Bool, rear: Bool) -> TurnMetrics {
        var m = TurnMetrics()
        m.isRight = i.isMultiple(of: 2)
        m.maxEdge = steep && m.isRight ? 25 : 45
        m.duration = 1.4
        m.parallelism = 95
        m.edgeSimilarity = 95
        m.engagementMS = -80
        m.backseat = rear
        m.prediction = SwingPrediction(kind: .medium,confidence: 81,grade: steep ? 24 : 10,highBand: 0.1)
        return m
    }
    func testContextLearningAndReload() throws {
        var a = AdaptiveCoachAgent()
        for i in 0..<32 { _ = a.observe(sample(i,steep: true,rear: false),afternoon: false) }
        a.end()
        for i in 0..<32 { _ = a.observe(sample(i,steep: false,rear: true),afternoon: true) }
        a.end()
        let data = try a.profile.encoded()
        XCTAssertTrue(data.starts(with: Data("bplist".utf8)))
        let profile = try RiderProfile.decode(data)
        XCTAssertEqual(profile.runs,2)
        var b = AdaptiveCoachAgent(profile: profile)
        XCTAssertEqual(b.start(steep: true,afternoon: false,challenge: false,focus: .automatic).drill,.symmetry)
        XCTAssertEqual(b.start(steep: false,afternoon: true,challenge: false,focus: .automatic).drill,.center)
        XCTAssertThrowsError(try RiderProfile.decode(Data([0])))
    }
    func testLateEngagementAndImmediateDrillResult() throws {
        var a = AdaptiveCoachAgent()
        for i in 0..<16 {
            var m = sample(i,steep: false,rear: false)
            m.engagementMS = 150
            _ = a.observe(m,afternoon: false)
        }
        a.end()
        let d = a.start(steep: false,afternoon: false,challenge: false,focus: .automatic)
        XCTAssertEqual(d.drill,.early)
        for i in 0..<9 {
            let p = try XCTUnwrap(a.observe(sample(i,steep: false,rear: false),afternoon: false))
            XCTAssertEqual(p.complete,i >= 7)
            XCTAssertEqual(p.hits,min(8,i+1))
        }
    }
    func testChallengeAndRecords() throws {
        var a = AdaptiveCoachAgent()
        _ = a.start(steep: false,afternoon: false,challenge: true,focus: .rhythm)
        for i in 0..<8 {
            var m = sample(i,steep: false,rear: false)
            m.drift = i < 2
            _ = a.observe(m,afternoon: false)
        }
        let p = try XCTUnwrap(a.progress)
        XCTAssertEqual(p.hits,6)
        XCTAssertLessThan(p.hits,p.target)
        var one = RunSummary(), two = RunSummary()
        one.turnCount = 10; two.turnCount = 10       // a run without turns waits for the confirmation
        one.topSpeed = 14; one.descent = 500
        two.maxEdge = 55; two.topSpeed = 9
        let records = PersonalRecords([one,two])
        XCTAssertEqual(records.speed,14)
        XCTAssertEqual(records.edge,55)
        XCTAssertEqual(records.descent,500)
        XCTAssertNil(records.iq)
    }
    func testGermanCommands() {
        XCTAssertEqual(CoachCommand("Wie war mein letzter Run?"),.lastRun)
        XCTAssertEqual(CoachCommand("Fokus auf Symmetrie"),.focus(.symmetry))
        XCTAssertEqual(CoachCommand("Fokus auf Kantenwinkel"),.focus(.angle))
        XCTAssertEqual(CoachCommand("Fokus auf Rhythmus"),.focus(.rhythm))
        XCTAssertEqual(CoachCommand("Flow-Modus"),.mode(.flow))
        XCTAssertEqual(CoachCommand(""),.unknown)
        var s = RunSummary()
        s.quality = TurnQuality(balance: 40,edging: 94,rotary: 88,rhythm: 90)
        s.maxEdge = 52; s.topSpeed = 10
        let answer = CoachCommand.report(s)
        XCTAssertTrue(answer.contains("52 degrees") && answer.contains("36 kilometers per hour"))
        XCTAssertTrue(answer.contains("centered"))
    }
}
