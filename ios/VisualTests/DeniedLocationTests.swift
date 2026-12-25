import XCTest

/// The workflow takes the location permission away before these tests. The app must say so and show no invented numbers.
final class DeniedLocationTests: AppTestCase {
    @MainActor func testDeniedLocationIsNamedAndShowsNoNumbers() throws {
        launch("-review", "52")      // takes the made-up runs away, their numbers would stand here too
        see(app.staticTexts["No runs yet. Open Ski and press START."], "empty history", timeout: 120)
        app.terminate()

        launch()
        try tab("Ski").tap()
        see(button("START"), "START")
        button("START").tap()
        see(app.staticTexts["Recording"], "recording")
        see(element("label BEGINSWITH 'Alto may not use your location. Allow it under Settings'"), "reason and way out")
        see(element("label == 'SPEED, --'"), "unknown speed")
        see(element("label == 'VERT, --'"), "unknown height")
        see(element("label == 'TURNS, 0'"), "no turns")
        XCTAssertEqual(numbers, 0)
        stopWithoutDescent()
        see(element("label ENDSWITH 'Location, not received'"), "location in the report")
        XCTAssertEqual(numbers, 0)
        XCTAssertFalse(app.staticTexts["Saved"].exists)
    }

    /// Texts like "12 km/h" or "340 m". The explanation in the report ends differently.
    @MainActor private var numbers: Int {
        app.staticTexts.matching(NSPredicate(format: "label MATCHES '.*[0-9] (km/h|m)'")).count
    }
}
