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
    func testEveryModuleOpensFromItsArea() {
        let app = launch()
        for (area, modules) in [("activity", ["alpine", "athlete", "cognitive"]), ("explore", ["explore"]), ("life", ["academy", "finance", "life", "legal"]), ("control", ["audio", "shield", "operations"])] {
            for m in modules {
                let tab = any(app, "tab-\(area)")
                XCTAssertTrue(tab.waitForExistence(timeout: 15)); tab.tap()
                if modules.count > 1 { // an area with one module shows it at once
                    let e = any(app, "module-\(m)")
                    XCTAssertTrue(e.waitForExistence(timeout: 5), m)
                    for _ in 0..<4 where !e.isHittable { app.swipeUp() }
                    e.tap()
                }
                XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'feature-'")).firstMatch.waitForExistence(timeout: 5), m)
                tab.tap()
            }
        }
    }
    /// The tab bar must not cover the button that ends a recording.
    func testSkiStopButtonIsReachable() {
        let app = launch("-startFeature", "ski", "-startSession", "YES")
        // the recording asks for location and motion the first time
        let alerts = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts
        for _ in 0..<4 {
            guard alerts.firstMatch.waitForExistence(timeout: 5) else { break }
            alerts.firstMatch.buttons.element(boundBy: 0).tap()
        }
        let stop = app.buttons["STOP"]
        XCTAssertTrue(stop.waitForExistence(timeout: 20))
        let tab = any(app, "tab-home")
        XCTAssertTrue(tab.waitForExistence(timeout: 5))
        XCTAssertTrue(stop.isHittable)
        XCTAssertLessThanOrEqual(stop.frame.maxY, tab.frame.minY)
    }
    func testThemeCanBeChanged() {
        let app = launch("-startFeature", "settings")
        let t = any(app, "theme-executive")
        XCTAssertTrue(t.waitForExistence(timeout: 15)); t.tap()
        XCTAssertTrue(t.isSelected)
        any(app, "theme-stealth").tap()
    }
    func testDrillStarts() {
        let app = launch("-startFeature", "math")
        let s = any(app, "start-drill")
        XCTAssertTrue(s.waitForExistence(timeout: 15)); s.tap()
        XCTAssertTrue(app.buttons["OK"].waitForExistence(timeout: 5))
    }
    /// Opens every function once. A crash or a missing screen fails here.
    func testEveryScreenOpens() { open(["ski", "skiday", "skihistory", "run", "strength", "lab", "memos", "homework", "timetable", "grades", "cards", "documents", "bookings", "markets", "transit", "maps", "flights", "sensors", "planner", "wardrobe", "products", "browser", "vault", "alarm", "privacy", "backup", "contacts", "reaction", "math", "reading", "shorttraining", "terms", "knowledge", "ideas", "projects", "bridge", "automation", "settings"]) }
    func testTheOtherScreensOpen() {
        open(["skicompare", "skicoach", "skicrew", "skisetup", "runplan", "reps", "pose", "jump", "sportarchive", "monitor", "studio", "translate", "music", "exams", "reader", "pdf", "rhetoric", "notes", "import", "report", "goals", "accounts", "recurring", "paper", "deals", "compass", "hud", "vision", "measure", "tasks", "routines", "meals", "outfits", "care", "posture", "balance", "aim", "memory", "attention", "periphery", "rhythm", "deadlines", "duties", "questions", "talks", "jarvis"])
    }
    private func open(_ ids: [String]) {
        for f in ids {
            let app = launch("-startFeature", f)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), f)
            XCTAssertTrue(app.staticTexts.firstMatch.waitForExistence(timeout: 10), f)
            sleep(1)
            XCTAssertEqual(app.state, .runningForeground, f)
        }
    }
}
