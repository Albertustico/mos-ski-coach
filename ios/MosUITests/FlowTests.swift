import XCTest

@MainActor
final class FlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    private func launch(_ a: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = a
        app.launch()
        return app
    }
    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    func testAllFiveAreasOpen() {
        let app = launch()
        for a in ["activity", "explore", "life", "control", "home"] {
            let t = any(app, "tab-\(a)")
            XCTAssertTrue(t.waitForExistence(timeout: 15), a)
            t.tap()
            XCTAssertTrue(t.isSelected, a)
        }
    }
    func testCreatesATask() {
        let app = launch("-startFeature", "tasks")
        let add = any(app, "add")
        XCTAssertTrue(add.waitForExistence(timeout: 15)); add.tap()
        let title = any(app, "title")
        XCTAssertTrue(title.waitForExistence(timeout: 5)); title.tap(); title.typeText("Ski wachsen")
        let save = any(app, "save")
        for _ in 0..<6 where !save.isHittable { app.swipeUp() }
        save.tap()
        XCTAssertTrue(app.staticTexts["Ski wachsen"].firstMatch.waitForExistence(timeout: 8))
    }
    func testJarvisBooksAnExpense() {
        let app = launch("-startJarvis", "YES")
        let c = any(app, "command")
        XCTAssertTrue(c.waitForExistence(timeout: 15)); c.tap(); c.typeText("Ich habe 4,80 Euro für Essen ausgegeben")
        any(app, "send").tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '4,80'")).element(boundBy: 1).waitForExistence(timeout: 8))
    }
    /// Opens every function once. A crash or a missing screen fails here.
    func testEveryScreenOpens() {
        for f in ["ski", "skiday", "skihistory", "run", "strength", "lab", "memos", "homework", "timetable", "grades", "cards", "documents", "bookings", "markets", "transit", "maps", "flights", "sensors", "planner", "wardrobe", "products", "browser", "vault", "alarm", "privacy", "backup", "contacts", "reaction", "math", "reading", "shorttraining", "terms", "knowledge", "ideas", "projects", "bridge", "automation", "settings"] {
            let app = launch("-startFeature", f)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), f)
            XCTAssertTrue(app.staticTexts.firstMatch.waitForExistence(timeout: 10), f)
            sleep(1)
            XCTAssertEqual(app.state, .runningForeground, f)
        }
    }
}
