import XCTest
@testable import MosCoachCore
@testable import MosFusion

final class TechniqueLayoutTests: XCTestCase {
    private func turn(_ kind: SwingKind, reliable: Bool = true) -> TurnMetrics {
        var t = TurnMetrics()
        t.reliable = reliable
        t.quality = TurnQuality(balance: 60, edging: 60, rotary: 60, rhythm: 60)
        let json = #"{"kind":"\#(kind.rawValue)","confidence":90,"highBand":0}"#
        t.prediction = try! JSONDecoder().decode(SwingPrediction.self, from: Data(json.utf8))
        return t
    }

    func testEveryKindHasTheThreeGroups() {
        for kind in Discipline.allCases.map(Optional.some) + [nil] {
            let groups = TechniqueLayout.groups(for: kind)
            XCTAssertEqual(groups.map(\.category), TechniqueLayout.Category.allCases)
            XCTAssertTrue(groups.allSatisfy { !$0.items.isEmpty })
        }
    }

    func testLineIsNeverMeasured() {
        for kind in Discipline.allCases {
            let line = TechniqueLayout.groups(for: kind)[2]
            for item in line.items {
                guard case .notMeasured = item else { return XCTFail("\(kind): line must not claim a value") }
            }
        }
    }

    func testBumpsAndPowderHaveNoEdgeValues() {
        for kind in [Discipline.moguls, .powder] {
            let items = TechniqueLayout.groups(for: kind).flatMap(\.items)
            XCTAssertFalse(items.contains(.metric(.angle)))
            XCTAssertFalse(items.contains(.metric(.early)))
            XCTAssertFalse(items.contains(.heldEdge))
        }
    }

    func testUnreliableTurnsGiveNoValue() {
        var bad = turn(.short, reliable: false)
        bad.gPeak = 2
        XCTAssertNil(TechniqueLayout.Item.peakG.value([bad]))
        var good = turn(.short)
        good.gPeak = 1.5
        XCTAssertEqual(TechniqueLayout.Item.peakG.value([bad, good]), 1.5)
        XCTAssertNil(TechniqueLayout.Item.smoothness.value([good]))
        XCTAssertNil(TechniqueLayout.Item.heldEdge.value([good]))
        good.heldEdge = 80; bad.heldEdge = 20; bad.bootTurn = 90; bad.speed = 10; bad.duration = 2
        XCTAssertEqual(TechniqueLayout.Item.heldEdge.value([bad, good]), 80)
        XCTAssertEqual(TechniqueLayout.Item.heldEdge.role, .shownOnly)
        for figure in [TurnFigure.heldEdge, .bootTurn, .distance] { XCTAssertNil(figure.reading(bad)) }
    }

    func testKindOfMostTurns() {
        XCTAssertEqual(TechniqueLayout.discipline(of: [turn(.short), turn(.short), turn(.gs)]), .short)
        XCTAssertNil(TechniqueLayout.discipline(of: [turn(.short), turn(.gs)]))
        XCTAssertNil(TechniqueLayout.discipline(of: []))
    }
}
