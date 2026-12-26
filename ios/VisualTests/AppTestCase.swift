import XCTest

/// What all tests that tap through the app share. The waiting times are upper limits for a slow free Mac, a view that is there goes on at once.
class AppTestCase: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
    }

    @MainActor func launch(_ arguments: String...) {
        app.launchArguments = ["-riderSetup", "YES", "-skiBootSensors", "NO"] + arguments
        app.launch()
    }

    /// SwiftUI joins the texts of a button to one label, sometimes with the name of its symbol.
    @MainActor func button(_ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// The lowest button that ends with the title is the one in the bar.
    @MainActor func tab(_ title: String) throws -> XCUIElement {
        let all = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", title))
        XCTAssertTrue(all.firstMatch.waitForExistence(timeout: 60), "no tab \(title)")
        return try XCTUnwrap(all.allElementsBoundByIndex.max { $0.frame.minY < $1.frame.minY })
    }

    @MainActor func see(_ element: XCUIElement, _ what: String, timeout: Double = 60) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "missing: \(what)")
    }

    @MainActor func scrollTo(_ element: XCUIElement, _ what: String) {
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
        XCTAssertTrue(element.exists && element.isHittable, "not reachable: \(what)")
    }

    @MainActor func waitForValue(of element: XCUIElement, toDifferFrom old: String) -> String {
        let changed = expectation(for: NSPredicate(format: "value != %@", old), evaluatedWith: element)
        wait(for: [changed], timeout: 30)
        return element.value as? String ?? ""
    }

    @MainActor func element(_ format: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: format)).firstMatch
    }

    @MainActor func waitForLabel(of element: XCUIElement, toDifferFrom old: String) {
        let changed = expectation(for: NSPredicate(format: "label != %@", old), evaluatedWith: element)
        wait(for: [changed], timeout: 30)
    }

    /// Visible, not under the edge of the screen, at least 44 x 44 pt and with a name for VoiceOver.
    @MainActor func check(_ control: XCUIElement, _ what: String) {
        see(control, what)
        XCTAssertTrue(control.isHittable, "not reachable: \(what)")
        XCTAssertFalse(control.label.isEmpty, "no name: \(what)")
        let frame = control.frame, screen = app.frame
        // rounded to whole pixels
        XCTAssertGreaterThanOrEqual(frame.width, 43.9, "too narrow: \(what)")
        XCTAssertGreaterThanOrEqual(frame.height, 43.9, "too low: \(what)")
        // an iPhone without home button: the notch takes at least 47 pt, the home indicator 34 pt
        let tall = screen.height > 2 * screen.width
        XCTAssertGreaterThanOrEqual(frame.minY, screen.minY + (tall ? 47 : 0), "under the status bar: \(what)")
        XCTAssertLessThanOrEqual(frame.maxY, screen.maxY - (tall ? 34 : 0), "under the home indicator: \(what)")
        XCTAssertGreaterThanOrEqual(frame.minX, screen.minX, "cut off: \(what)")
        XCTAssertLessThanOrEqual(frame.maxX, screen.maxX, "cut off: \(what)")
    }

    @MainActor func checkApart(_ controls: [(name: String, element: XCUIElement)]) {
        let frames = controls.map { ($0.name, $0.element.frame.insetBy(dx: 0.5, dy: 0.5)) }
        for (i, a) in frames.enumerated() {
            for b in frames.dropFirst(i + 1) { XCTAssertFalse(a.1.intersects(b.1), "\(a.0) lies over \(b.0)") }
        }
    }

    /// iOS 26 shows the question of STOP as a bubble without "Cancel", there a tap beside it means the same.
    @MainActor func cancelStop() {
        let stop = app.buttons["Stop"]
        see(stop, "question before the end", timeout: 180)       // the map keeps a slow Mac busy
        let cancel = app.buttons["Cancel"]
        if cancel.waitForExistence(timeout: 2) { cancel.tap() }
        else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: stop.frame.midY > app.frame.midY ? 0.3 : 0.55)).tap() }
        XCTAssertTrue(stop.waitForNonExistence(timeout: 30), "the question stays")
    }

    /// Ends a recording that stood still in the simulator.
    @MainActor func stopWithoutDescent() {
        button("STOP").tap()
        see(app.buttons["Stop"], "question before the end", timeout: 180)
        app.buttons["Stop"].tap()
        see(app.staticTexts["No descent detected"], "report")
    }

    /// Without the calculated run nothing ends or saves the recording by itself, so a slow Mac has all the time.
    @MainActor func checkControlsOfARecording() throws {
        // mode Learn with sound, whatever another test left behind: Track has no switch for the audio
        launch("-muted", "NO", "-coachSettings.v1", "{}")
        for title in ["Home", "Coaching", "Ski", "Community", "More"] {
            let item = try tab(title)
            XCTAssertGreaterThanOrEqual(item.frame.width, 43.9, title)
            XCTAssertGreaterThanOrEqual(item.frame.height, 43.9, title)
            XCTAssertTrue(item.isHittable, title)
            XCTAssertEqual(item.isSelected, title == "Home", title)
        }
        try tab("Ski").tap()
        let back = app.buttons["Back to Home"], settings = app.buttons["Settings"]
        let equipment = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Equipment, '")).firstMatch
        check(button("START"), "START")
        check(back, "Back to Home")
        check(settings, "Settings")
        check(equipment, "Equipment")
        check(app.buttons["Video studio"], "Video studio")
        checkApart([("Back", back), ("Settings", settings), ("Equipment", equipment), ("Video studio", app.buttons["Video studio"])])

        button("START").tap()
        see(app.staticTexts["Recording"], "recording")
        check(back, "Back to Home while recording")
        check(button("STOP"), "STOP")
        check(button("PAUSE"), "PAUSE")
        checkApart([("PAUSE", button("PAUSE")), ("STOP", button("STOP"))])
        let audio = app.buttons["Coach audio"]
        check(audio, "Coach audio")
        XCTAssertEqual(audio.value as? String, "On")
        audio.tap()
        XCTAssertEqual(waitForValue(of: audio, toDifferFrom: "On"), "Off")
        audio.tap()
        XCTAssertEqual(waitForValue(of: audio, toDifferFrom: "Off"), "On")
        stopWithoutDescent()
    }
}
