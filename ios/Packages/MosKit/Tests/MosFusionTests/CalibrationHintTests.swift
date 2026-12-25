import XCTest
@testable import MosFusion

final class CalibrationHintTests: XCTestCase {
    private func status(_ phase: Calibrator.Phase, _ progress: Double) -> CalibrationStatus {
        CalibrationStatus(text: phase.rawValue, progress: progress)
    }

    func testEachBootThatIsNotReadyGetsItsLine() {
        XCTAssertEqual(CalibrationHint.lines([.left: status(.stand, 0), .right: status(.ride, 0.4)]),
                       ["Left: Stand still …", "Right: Start skiing …"])
        XCTAssertEqual(CalibrationHint.lines([.left: status(.done, 1), .right: status(.stand, 0.1)]), ["Right: Stand still …"])
    }

    func testNothingOnceBothAreReadyOrBeforeAnythingIsKnown() {
        XCTAssertTrue(CalibrationHint.lines([.left: status(.done, 1), .right: status(.done, 1)]).isEmpty)
        XCTAssertTrue(CalibrationHint.lines([:]).isEmpty)
    }
}
