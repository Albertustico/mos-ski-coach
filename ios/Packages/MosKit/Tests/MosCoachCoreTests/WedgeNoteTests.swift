@testable import MosCoachCore
@testable import MosFusion
import XCTest

final class WedgeNoteTests: XCTestCase {
    private func segment(_ suspected: [Bool?]) -> SkillSegment {
        let turns = suspected.enumerated().map { i, wedge -> TurnMetrics in
            var m = TurnMetrics()
            m.start = Double(i); m.duration = 1; m.reliable = true; m.wedge = wedge
            m.quality = TurnQuality(balance: 80, edging: 60, rotary: 60, rhythm: 70)
            var p = SwingPrediction(kind: .drift, confidence: 90, highBand: 0.1, chopped: false)
            p.styleConfidence = 90
            m.prediction = p
            return m
        }
        return SkillSegment.split(turns)[0]
    }

    func testOnlyTheSnowplowDrillShowsHowOftenAWedgeWasSuspected() {
        let card = Discipline.parallel.path[0]
        let report = SkillReport(newestFirst: [segment([true, false, true, nil])], discipline: .parallel)
        XCTAssertEqual(report.wedgeNote(card), "Possible wedge in 2 of your last 3 checked turns. An estimate from the boots, not a width.")
        XCTAssertNil(report.wedgeNote(Discipline.parallel.path[1]))
        XCTAssertNil(card.level(report.average(card)))
    }

    func testAWedgeNeverLookedForIsNotShownAsNone() {
        let report = SkillReport(newestFirst: [segment([nil, nil, nil])], discipline: .parallel)
        XCTAssertNil(report.wedgeNote(Discipline.parallel.path[0]))
    }

    func testOnlyTheNewestSegmentsCount() {
        let old = segment([true, true, true])
        let new = Array(repeating: segment([false, false, false]), count: SkillReport.recentSegments)
        XCTAssertEqual(SkillReport(newestFirst: new + [old], discipline: .parallel).wedge?.suspected, 0)
    }
}
