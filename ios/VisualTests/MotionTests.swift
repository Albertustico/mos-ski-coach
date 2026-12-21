import XCTest

final class MotionTests: XCTestCase {
    @MainActor func testMotion() {
        let app = XCUIApplication()
        app.launchArguments = ["-checkMotion","YES"]
        app.launch()
        let authorized = app.staticTexts["motion-authorized"]
        let result = authorized.waitForExistence(timeout:30)
        XCTAssertTrue(result, "Core Motion authorization missing")
        if result { print("Motion authorization verified") }
        app.terminate()
    }
}
