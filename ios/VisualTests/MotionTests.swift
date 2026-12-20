import XCTest

final class MotionTests: XCTestCase {
    @MainActor func testMotion() {
        let app = XCUIApplication()
        app.launchArguments = ["-checkMotion","YES"]
        app.launch()
        let system = XCUIApplication(bundleIdentifier:"com.apple.springboard")
        let authorized = app.staticTexts["motion-authorized"]
        for _ in 0..<12 {
            let alert = system.alerts.firstMatch
            if alert.waitForExistence(timeout:1) {
                let message = alert.staticTexts.allElementsBoundByIndex.map { $0.label }.joined(separator:" ")
                print("Simulator dialog", message)
                if message.localizedCaseInsensitiveContains("motion") || message.localizedCaseInsensitiveContains("fitness") {
                    let button = alert.buttons["Allow"]
                    XCTAssertTrue(button.exists)
                    button.tap()
                } else if alert.buttons["Allow While Using App"].exists {
                    alert.buttons["Allow While Using App"].tap()
                } else if message.contains("Bluetooth") && alert.buttons["Allow"].exists {
                    alert.buttons["Allow"].tap()
                } else { XCTFail(message); return }
            }
            if authorized.waitForExistence(timeout:1) { break }
        }
        XCTAssertTrue(authorized.exists, "Core Motion authorization missing")
        app.terminate()
    }
}
