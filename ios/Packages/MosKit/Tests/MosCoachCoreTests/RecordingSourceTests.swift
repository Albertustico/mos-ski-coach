import XCTest
@testable import MosCoachCore

/// The rider chooses what measures, and it stays that way from START to STOP.
final class RecordingSourceTests: XCTestCase {
    func testMissingSensorsNeverBecomeTheIPhone() {
        let choice = SourceChoice(preferred: .bootSensors)
        XCTAssertEqual(choice.start(connected: 0), .ask)
        XCTAssertEqual(choice.start(connected: 1), .ask)
        XCTAssertEqual(choice.start(connected: 2), .record(.bootSensors))
        XCTAssertEqual(choice.current, .bootSensors, "the screens go on naming the choice")
        XCTAssertEqual(SourceChoice(preferred: .iPhone).start(connected: 2), .record(.iPhone))
    }

    func testTheSourceIsFixedUntilStop() {
        for (source, other) in [(RecordingSource.bootSensors, RecordingSource.iPhone), (.iPhone, .bootSensors)] {
            var choice = SourceChoice(preferred: source)
            XCTAssertTrue(choice.begin(source))
            XCTAssertFalse(choice.prefer(other))
            XCTAssertFalse(choice.begin(other))
            XCTAssertEqual(choice.current, source)
            XCTAssertEqual(choice.preferred, source, "nothing waits for the next session either")
            choice.end()
            XCTAssertTrue(choice.prefer(other))
            XCTAssertEqual(choice.current, other)
        }
    }

    func testTheIPhoneForOneRecordingKeepsTheChoice() {
        var choice = SourceChoice(preferred: .bootSensors)
        XCTAssertTrue(choice.begin(.iPhone))
        XCTAssertEqual(choice.current, .iPhone)
        choice.end()
        XCTAssertEqual(choice.current, .bootSensors)
        XCTAssertEqual(choice.start(connected: 0), .ask, "asked again next time")
    }

    func testConnectedSensorsAreOfferedButNeverTaken() {
        var choice = SourceChoice(preferred: .iPhone)
        XCTAssertFalse(choice.offersSensors(connected: 1))
        XCTAssertTrue(choice.offersSensors(connected: 2))
        XCTAssertEqual(choice.current, .iPhone)
        XCTAssertTrue(choice.begin(.iPhone))
        XCTAssertFalse(choice.offersSensors(connected: 2), "not during a recording")
        XCTAssertFalse(SourceChoice(preferred: .bootSensors).offersSensors(connected: 2))
    }
}
