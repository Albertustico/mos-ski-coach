import XCTest

/// Taps through the real app in the simulator. The review screens use made-up runs that exist only in debug builds,
/// the recording is fed with a calculated run, because the simulator has no motion sensor. No test proves anything about snow.
/// The waiting times are upper limits for a slow free Mac, a view that is there goes on at once.
final class FlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
    }

    @MainActor private func launch(_ arguments: String...) {
        app.launchArguments = ["-riderSetup", "YES", "-skiBootSensors", "NO"] + arguments
        app.launch()
    }

    /// SwiftUI joins the texts of a button to one label, sometimes with the name of its symbol.
    @MainActor private func button(_ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// The lowest button that ends with the title is the one in the bar.
    @MainActor private func tab(_ title: String) throws -> XCUIElement {
        let all = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", title))
        XCTAssertTrue(all.firstMatch.waitForExistence(timeout: 60), "no tab \(title)")
        return try XCTUnwrap(all.allElementsBoundByIndex.max { $0.frame.minY < $1.frame.minY })
    }

    @MainActor private func see(_ element: XCUIElement, _ what: String, timeout: Double = 60) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "missing: \(what)")
    }

    @MainActor private func scrollTo(_ element: XCUIElement, _ what: String) {
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
        XCTAssertTrue(element.exists && element.isHittable, "not reachable: \(what)")
    }

    @MainActor private func waitForValue(of element: XCUIElement, toDifferFrom old: String) -> String {
        let changed = expectation(for: NSPredicate(format: "value != %@", old), evaluatedWith: element)
        wait(for: [changed], timeout: 30)
        return element.value as? String ?? ""
    }

    // MARK: navigation

    @MainActor func testEveryTabOpensAndSkiLeadsBack() throws {
        launch()
        for title in ["Coaching", "Community", "More", "Home"] {
            try tab(title).tap()
            XCTAssertTrue(try tab(title).isSelected, "\(title) is not selected")
        }
        try tab("Ski").tap()
        see(app.buttons["Back to Home"], "ski screen")
        see(button("START"), "START")
        app.buttons["Back to Home"].tap()
        XCTAssertTrue(try tab("Home").isSelected)
    }

    // MARK: statistics

    /// Run, all metrics, one metric, one turn: the chart must answer to the finger.
    @MainActor func testRunOpensMetricAndTurnReactsToTouch() {
        launch("-review", "19")
        let all = button("All metrics")
        see(all, "run with metrics", timeout: 120)
        scrollTo(all, "All metrics")
        all.tap()
        see(app.navigationBars["Run Details"], "list of metrics")
        let angle = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Edge Angle, '")).firstMatch
        see(angle, "edge angle")
        XCTAssertFalse(angle.label.contains("not measured"), angle.label)
        scrollTo(angle, "edge angle")
        angle.tap()
        see(app.navigationBars["Metric Details"], "metric")
        let bars = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Edge Angle for '")).firstMatch
        see(bars, "bars of the turns")
        scrollTo(bars, "bars of the turns")
        let before = bars.value as? String ?? ""
        bars.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5)).tap()
        let after = waitForValue(of: bars, toDifferFrom: before)
        XCTAssertTrue(after.hasPrefix("Turn "), after)
    }

    @MainActor func testTrackChartFollowsFingerAndValue() {
        launch("-review", "38")
        let altitude = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Altitude' AND value ENDSWITH 'm'")).firstMatch
        see(altitude, "altitude chart", timeout: 120)
        let before = altitude.value as? String ?? ""
        altitude.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        XCTAssertNotEqual(waitForValue(of: altitude, toDifferFrom: before), "Nothing selected")
        app.segmentedControls.buttons["Speed"].tap()
        see(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Speed' AND value ENDSWITH 'km/h'")).firstMatch, "speed chart")
    }

    @MainActor func testNoRunsShowsNoNumbers() {
        launch("-review", "52")
        see(app.staticTexts["No runs yet. Open Ski and press START."], "empty history", timeout: 120)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'km/h' OR label ENDSWITH ' turns'")).count, 0)
    }

    // MARK: recording

    /// START, a calculated run, STOP, report, day, and the run is still there after a restart.
    @MainActor func testRecordingReachesReportAndSurvivesRestart() throws {
        launch("-review", "52")      // takes the made-up runs away
        see(app.staticTexts["No runs yet. Open Ski and press START."], "empty history", timeout: 120)
        app.terminate()

        launch("-skiDemo", "YES")
        try tab("Ski").tap()
        see(button("START"), "START")
        button("START").tap()
        let started = Date()
        see(app.staticTexts["Recording"], "recording")
        Thread.sleep(until: started.addingTimeInterval(30))       // the calculated run ends by itself after 50 s
        button("STOP").tap()
        see(app.buttons["Stop"], "question before the end")
        app.buttons["Stop"].tap()
        see(app.staticTexts["Saved"], "report")
        let day = button("Open the day")
        see(day, "saved run in the report")
        XCTAssertFalse(day.label.contains("--"), "report without values: \(day.label)")
        day.tap()
        see(app.buttons["Open run"], "run on its day")
        see(button("Recorded with the iPhone only"), "note that technique was not measured")
        app.terminate()

        launch()
        see(button("1 run"), "run after a restart")
    }

    /// At home only the leg moves. That is no descent, and nothing may be saved without asking.
    /// The demo saves its recording some time after the report if nobody discards it. XCTest runs the tests by name, so this one
    /// comes after those that need an empty history: a recording left behind here must not fail them as well.
    @MainActor func testStandingAtHomeIsNoRun() throws {
        launch("-skiStill", "YES")
        try tab("Ski").tap()
        see(button("START"), "START")
        button("START").tap()
        see(app.staticTexts["No descent detected"], "report", timeout: 120)      // ends by itself after 12 s
        app.buttons["Discard"].tap()        // at once, see above. It fails if the button cannot be reached.
        XCTAssertTrue(app.staticTexts["No descent detected"].waitForNonExistence(timeout: 30))
    }
}
