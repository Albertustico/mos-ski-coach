import XCTest

/// The same controls on the smallest iPhone, and with the keyboard open. The workflow runs them on the small simulator.
final class SmallPhoneTests: AppTestCase {
    @MainActor func testTouchTargetsAndTheirStates() throws { try checkControlsOfARecording() }

    /// The button that confirms stays above the keyboard, and so does the field.
    @MainActor func testKeyboardHidesNoConfirmation() throws {
        launch("-review", "69")
        let skis = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Skis'")).firstMatch
        see(skis, "note of the day", timeout: 120)
        try type(" A", into: skis)
        let save = app.buttons["Save"]
        checkAboveKeyboard(save, "Save")
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 30), "the note stays open")
    }

    /// Here the button stands at the lower edge, where the keyboard comes.
    @MainActor func testKeyboardLiftsTheQuestion() throws {
        launch()
        try tab("More").tap()
        let chat = button("Ask the coach")
        see(chat, "coach under More")
        scrollTo(chat, "coach under More")
        chat.tap()
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Your question'")).firstMatch
        see(field, "field for a question")
        try type("Hello", into: field)
        let send = app.buttons["Send"]
        checkAboveKeyboard(send, "Send")
        send.tap()
        see(app.staticTexts["Hello"], "own question")
    }

    @MainActor private func type(_ text: String, into field: XCUIElement) throws {
        scrollTo(field, "text field")
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 30), "no keyboard on the screen")
        field.typeText(text)
        checkAboveKeyboard(field, "text field")
    }

    @MainActor private func checkAboveKeyboard(_ control: XCUIElement, _ what: String) {
        see(control, what)
        XCTAssertTrue(control.isHittable, "not reachable: \(what)")
        XCTAssertLessThanOrEqual(control.frame.maxY, app.keyboards.firstMatch.frame.minY + 0.5, "under the keyboard: \(what)")
    }
}
