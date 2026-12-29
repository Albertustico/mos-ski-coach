import XCTest

final class PhoneAcceptanceTests: AppTestCase {
    @MainActor func testPhoneCoachOpensSki() {
        launch("-review", "4")
        let coach = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "iPhone coach")).firstMatch
        XCTAssertTrue(coach.waitForExistence(timeout: 45), app.debugDescription)
        let open = button("OPEN SKI")
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        for _ in 0..<3 where !open.isHittable { app.swipeUp() }
        open.tap()
        XCTAssertTrue(button("START").waitForExistence(timeout: 30), app.debugDescription)
    }
}
