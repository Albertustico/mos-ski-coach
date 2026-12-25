import XCTest
@testable import MosFusion

final class CalibrationHintTests: XCTestCase {
    private func status(_ phase: Calibrator.Phase, _ progress: Double) -> CalibrationStatus {
        CalibrationStatus(text: phase.rawValue, progress: progress)
    }

    func testEachBootThatIsNotReadyGetsItsLine() {
        XCTAssertEqual(CalibrationHint.lines([.left: status(.stand, 0), .right: status(.ride, 0.4)], connected: [.left, .right]),
                       ["Left: Stand still …", "Right: Start skiing …"])
        XCTAssertEqual(CalibrationHint.lines([.left: status(.done, 1), .right: status(.stand, 0.1)], connected: [.left, .right]), ["Right: Stand still …"])
    }

    func testNothingOnceBothAreReadyOrBeforeAnythingIsKnown() {
        XCTAssertTrue(CalibrationHint.lines([.left: status(.done, 1), .right: status(.done, 1)], connected: [.left, .right]).isEmpty)
        XCTAssertTrue(CalibrationHint.lines([:], connected: [.left, .right]).isEmpty)
    }

    func testNoLineForABootThatIsNotConnected() {
        XCTAssertEqual(CalibrationHint.lines([.left: status(.stand, 0), .right: status(.stand, 0)], connected: [.right]), ["Right: Stand still …"])
    }
}
