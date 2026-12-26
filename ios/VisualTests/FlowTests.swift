import XCTest

/// Taps through the real app in the simulator. The review screens use made-up runs that exist only in debug builds,
/// the recording is fed with a calculated run, because the simulator has no motion sensor. No test proves anything about snow.
final class FlowTests: AppTestCase {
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

    /// Mode and mute are still set after a restart, and both show their state. Whether Track is silent cannot be heard here.
    @MainActor func testModeAndMuteSurviveARestart() throws {
        launch()
        try chooseMode("No audio.")
        try switchCoach("Mute coach")
        app.terminate()

        launch()
        try tab("Ski").tap()
        see(modePill, "mode")
        XCTAssertTrue(modePill.label.hasPrefix("Track"), modePill.label)
        modePill.tap()
        let track = button("No audio.")
        see(track, "mode Track")
        XCTAssertTrue(track.isSelected, "Track is not selected")
        XCTAssertFalse(button("Also get tips on").isSelected)
        track.tap()
        XCTAssertTrue(track.waitForNonExistence(timeout: 30))
        try switchCoach("Unmute coach")       // it is offered only while the coach is muted

        // as the other tests expect it
        try chooseMode("Also get tips on")
        XCTAssertTrue(modePill.label.hasPrefix("Learn"), modePill.label)
        app.buttons["Settings"].tap()
        see(app.buttons["Mute coach"], "coach with sound")
    }

    /// The symbol in the button may add its own name after the mode.
    @MainActor private var modePill: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label MATCHES '(Track|Learn|Train|Active Coach|Monitor)(, .*)?'")).firstMatch
    }

    /// Chooses the mode with this text on its card.
    @MainActor private func chooseMode(_ text: String) throws {
        if !app.buttons["Back to Home"].exists { try tab("Ski").tap() }
        see(modePill, "mode")
        modePill.tap()
        let card = button(text)
        see(card, "card of the mode")
        card.tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 30), "the choice stays open")
    }

    @MainActor private func switchCoach(_ title: String) throws {
        app.buttons["Settings"].tap()
        let item = app.buttons[title]
        see(item, title)
        item.tap()
        XCTAssertTrue(item.waitForNonExistence(timeout: 30))
    }

    /// Day, run and segment, and each way back leads to the same day with the same runs.
    @MainActor func testBackLeadsToTheSameDayAndRun() {
        launch("-review", "9")
        let cards = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'RUN '"))
        // the day opens on its summary, the run cards are on the second page
        see(app.buttons["Runs"], "page of the runs", timeout: 120)
        app.buttons["Runs"].tap()
        see(cards.firstMatch, "runs of the day", timeout: 120)
        let day = app.staticTexts.matching(NSPredicate(format: "label MATCHES '[A-Z][a-z]+day,? [0-9]+ [A-Z][a-z]+'")).firstMatch
        see(day, "day")
        let date = day.label, runs = cards.allElementsBoundByIndex.map(\.label)
        let first = runs[0], number = first.split(separator: " ")[1]

        scrollTo(cards.firstMatch, "first run")
        cards.firstMatch.tap()
        see(app.navigationBars["Run \(number)"], "run \(number)")
        XCTAssertTrue(app.staticTexts[date].exists, "the run is from another day")
        app.navigationBars.buttons.matching(NSPredicate(format: "label CONTAINS 'Back'")).firstMatch.tap()
        see(cards.firstMatch, "runs of the day after the run")
        XCTAssertEqual(cards.allElementsBoundByIndex.map(\.label), runs)
        XCTAssertTrue(app.staticTexts[date].exists, "another day")

        // the first tap shows a segment on the map, the second one opens it
        let rows = app.buttons.matching(NSPredicate(format: "label MATCHES 'Segment [0-9]+, .+'"))
        XCTAssertGreaterThan(rows.count, 1, "no second segment")
        let row = rows.element(boundBy: 1), score = row.label
        scrollTo(row, "second segment")
        row.tap()
        let open = app.buttons["Open segment"]
        see(open, "way into the segment")
        open.tap()
        see(app.staticTexts["Run \(number)"], "segment of run \(number)")
        see(button(score), "segment with the same score")
        app.buttons["Back"].tap()
        see(open, "the segment is still the chosen one")
        XCTAssertEqual(cards.allElementsBoundByIndex.map(\.label), runs)
        XCTAssertTrue(app.staticTexts[date].exists, "another day")
    }

    // MARK: controls

    @MainActor func testTouchTargetsAndTheirStates() throws { try checkControlsOfARecording() }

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

    /// A finger that starts on a chart and moves up scrolls the page and chooses nothing.
    @MainActor func testScrollingStartsOnAChart() {
        launch("-review", "17")
        let bars = element("label MATCHES '.+ for [0-9]+ turns'")
        see(bars, "bars of the turns", timeout: 120)
        scrollTo(bars, "bars of the turns")
        let top = bars.frame.minY, value = bars.value as? String
        bars.swipeUp(velocity: .slow)
        XCTAssertLessThan(bars.frame.minY, top - 20, "the page does not scroll")
        XCTAssertEqual(bars.value as? String, value)
    }

    /// The film shows no skiing, its values come from a made-up run.
    @MainActor func testVideoCoachFollowsTheFinger() throws {
        launch("-review", "64")
        let turn = element("label == 'Turns in the video'"), line = element("label ENDSWITH ' along the video'")
        see(turn, "video with values", timeout: 180)
        see(line, "line of the scores")
        see(app.buttons["Play"], "end of the film")       // it plays once by itself, 8 s
        var turns = [turn.value as? String ?? ""], scores = [line.value as? String ?? ""]
        // Backwards, about one turn each. How far the end of the film lies behind the last turn is not known here.
        for _ in 0..<20 where Set(turns.filter { $0.hasPrefix("Turn ") }).count < 2 || !scores.contains(where: { Int($0) != nil }) {
            let from = line.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 30, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.2)
            turns.append(turn.value as? String ?? "")
            scores.append(line.value as? String ?? "")
        }
        XCTAssertGreaterThan(Set(turns.filter { $0.hasPrefix("Turn ") }).count, 1, "turns: \(turns)")
        XCTAssertGreaterThan(Set(scores).count, 1, "scores: \(scores)")
        XCTAssertTrue(scores.contains { Int($0) != nil }, "scores: \(scores)")
        XCTAssertTrue(app.buttons["Play"].exists, "the film plays by itself after it was moved")
        // the page under the video has a "Close" of its own
        let close = app.buttons.matching(NSPredicate(format: "label == 'Close'")).allElementsBoundByIndex.first { $0.isHittable }
        check(try XCTUnwrap(close, "Close cannot be reached"), "Close")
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

    /// No is no: the recording goes on, and its time too. Without the calculated run, because that one ends by itself after 50 s.
    @MainActor func testCancelKeepsRecording() throws {
        launch()
        try tab("Ski").tap()
        see(button("START"), "START")
        button("START").tap()
        see(app.staticTexts["Recording"], "recording")
        button("STOP").tap()
        cancelStop()
        see(app.staticTexts["Recording"], "recording after Cancel")
        let time = element("label BEGINSWITH 'TIME, '")
        see(time, "time of the recording")
        waitForLabel(of: time, toDifferFrom: time.label)
        stopWithoutDescent()
    }

    /// START, a calculated run, STOP, report, day, and the run is still there after a restart.
    @MainActor func testRecordingReachesReportAndSurvivesRestart() throws {
        launch("-review", "52")      // takes the made-up runs away
        see(app.staticTexts["No runs yet. Open Ski and press START."], "empty history", timeout: 120)
        app.terminate()

        launch("-skiDemo", "YES", "-skiDemoSeconds", "900")      // it must not end by itself before STOP is tapped
        try tab("Ski").tap()
        see(button("START"), "START")
        button("START").tap()
        let started = Date()
        see(app.staticTexts["Recording"], "recording")
        Thread.sleep(until: started.addingTimeInterval(30))
        button("STOP").tap()
        see(app.buttons["Stop"], "question before the end", timeout: 180)
        app.buttons["Stop"].tap()
        see(app.staticTexts["Saved"], "report")
        let day = button("Open the day")
        see(day, "saved run in the report")
        XCTAssertFalse(day.label.contains("--"), "report without values: \(day.label)")
        day.tap()
        see(app.buttons["Runs"], "page of the runs")
        app.buttons["Runs"].tap()
        see(app.buttons["Open run"], "run on its day")
        XCTAssertTrue(app.staticTexts["1 run"].exists, "not exactly one run")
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
