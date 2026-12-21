import XCTest

final class MotionTests: XCTestCase {
    @MainActor func testMotion() {
        let app = XCUIApplication()
        app.launchArguments = ["-checkMotion","YES"]
        app.launch()
        let system = XCUIApplication(bundleIdentifier:"com.apple.springboard")
        let authorized = app.staticTexts["motion-authorized"]
        for i in 0..<8 {
            if authorized.exists { break }
            if i == 1 || i == 6 { print(app.debugDescription); print(system.debugDescription) }
            for host in [system,app] {
                let allow = host.buttons["Allow"].firstMatch
                if allow.exists && allow.isHittable {
                    let description = host.debugDescription.lowercased()
                    if ["motion & fitness","motion and fitness","bewegung","bluetooth"].contains(where:{ description.contains($0) }) {
                        print("Granting simulator permission",description.prefix(1200))
                        allow.tap()
                    }
                }
                let location = host.buttons["Allow While Using App"].firstMatch
                if location.exists && location.isHittable { location.tap() }
            }
            if authorized.waitForExistence(timeout:2) { break }
        }
        XCTAssertTrue(authorized.exists, "Core Motion authorization missing")
        if authorized.exists { print("Motion authorization verified") }
        app.terminate()
    }
}
