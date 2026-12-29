import XCTest

/// What people open Gleeman to do: listen, mark a line, and find their place again.
@MainActor final class ListeningTests: ScreenTest {
    func testPlayMovesThePlaceAndPauseHoldsIt() {
        launchWithSample()
        openThePlayer()
        goToTheStart()
        let start = seconds
        button("Play").tap()
        until("the place moves") { seconds >= start + 2 }
        button("Pause").tap()
        see(app.buttons["Play"], "it is paused")
        let held = seconds
        RunLoop.current.run(until: .now.addingTimeInterval(2))
        XCTAssertEqual(seconds, held, "A paused book stays where it is")
    }

    func testSkipsGoForwardAndBack() {
        launchWithSample()
        openThePlayer()
        goToTheStart()
        let start = seconds
        button(startingWith: "Forward ").tap()
        until("forward moves on") { seconds >= start + 10 }
        let ahead = seconds
        app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Back [0-9]+ seconds")).firstMatch.tap()
        until("back moves back") { seconds < ahead }
    }

    func testSpeedAndSleepTimer() {
        launchWithSample()
        openThePlayer()
        button(startingWith: "Speed, ").tap()
        button("1.5").tap()
        until("the speed is 1.5") { button(startingWith: "Speed, 1.5").exists }
        picture("Speed")
        button("1.0").tap()
        until("the speed is 1 again") { button(startingWith: "Speed, 1").exists && !button(startingWith: "Speed, 1.5").exists }
        closeTheMenu()

        button("Sleep timer").tap()
        see(app.buttons["15 minutes"], "the sleep choices")
        picture("Sleep timer")
        button("15 minutes").tap()
        see(button(startingWith: "Sleep timer, "), "the timer is set")
        button(startingWith: "Sleep timer, ").tap()
        button("Turn off").tap()
        see(app.buttons["Sleep timer"], "the timer is off")
    }

    /// Stop, until the listener chooses, and the choice outlives the app.
    func testWhatHappensWhenABookEndsIsChosen() {
        launchWithSample()
        button("Settings").tap()
        let row = app.buttons["When a book ends"].firstMatch
        see(row, "the row")
        if row.value as? String != "Stop" {
            row.tap()
            button("Stop").tap()
        }
        until("it stops") { row.value as? String == "Stop" }
        row.tap()
        see(app.buttons["Play the rest of the series"], "the choices")
        picture("When a book ends")
        button("Play everything").tap()
        until("it plays everything") { row.value as? String == "Play everything" }
        launchWithSample()
        button("Settings").tap()
        see(row, "the row again")
        XCTAssertEqual(row.value as? String, "Play everything")
        row.tap()
        button("Stop").tap()
        until("it stops again") { row.value as? String == "Stop" }
    }

    func testAMarkIsKeptWithItsWordsAndOutlivesTheApp() {
        launchWithSample()
        openThePlayer()
        goToTheStart()
        button(startingWith: "Forward ").tap()
        let before = marks
        button("Play").tap()
        RunLoop.current.run(until: .now.addingTimeInterval(4))
        button("Mark").tap()
        until("the count goes up by one") { marks == before + 1 }
        button("Pause").tap()
        button(startingWith: "Marks, ").tap()
        see(app.staticTexts["Marks"], "the marks")
        picture("Marks")
        let names = app.staticTexts.matching(identifier: "Walden").allElementsBoundByIndex.filter { $0.isHittable }
        XCTAssertFalse(names.isEmpty, "The book is named")
        for name in names { XCTAssertGreaterThan(name.frame.width, 30, "The book's name is not cut to dots") }
        button("Close").tap()

        app.terminate()
        launchWithSample()
        openThePlayer()
        until("the mark is still there") { marks == before + 1 }
    }

    func testThePlaceIsKeptWhenTheAppIsClosed() {
        launchWithSample()
        openThePlayer()
        goToTheStart()
        button(startingWith: "Forward ").tap()
        button(startingWith: "Forward ").tap()
        until("the place is well in") { seconds >= 20 }
        let left = seconds
        app.terminate()
        launchWithSample()
        openThePlayer()
        XCTAssertEqual(Double(seconds), Double(left), accuracy: 3, "Opens where it was left")
    }

    func testTheWaysAround() {
        launchWithSample()
        openThePlayer()
        button("Chapters").tap()
        see(app.staticTexts["Chapters"], "the chapters")
        picture("Chapters")
        button(startingWith: "Economy, ").tap()
        see(app.buttons["Chapters"], "back on the cover")
        button(startingWith: "Sound, ").tap()
        see(app.staticTexts["Clearer voice"], "the sounds")
        picture("Sound")
        closeTheMenu()
        until("the sounds close") { !app.staticTexts["Clearer voice"].exists }
        see(app.buttons["Sound, As recorded"], "that closing it changes nothing")

        // The book's page, from the player.
        button(startingWith: "Walden, ").tap()
        see(app.buttons["More"], "the book's page")
        picture("Book page")
    }

    /// The way out of a menu for someone who cannot see that a touch beside it closes it.
    func testAMenuHasAClose() {
        launchWithSample()
        openThePlayer()
        button(startingWith: "Speed, ").tap()
        see(app.buttons["Slower"], "the speed menu")
        XCTAssertTrue(app.buttons["Faster"].exists, "Plus says what it does")
        XCTAssertTrue(app.buttons["Close"].exists, "The menu can be closed by name")
        closeTheMenu()
        until("the menu closes") { !app.buttons["Slower"].exists }
        XCTAssertFalse(app.buttons["Close"].exists, "Close goes with the menu")
    }

    /// What someone who cannot see the bars is told: each day by its name and time, and each goal as one thing with a value.
    func testTheBarsAndGoalsAreSaid() {
        launchWithSample()
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Listening this week'")).firstMatch
        for _ in 0..<6 where !card.isHittable { app.swipeUp() }
        card.tap()
        let bars = app.descendants(matching: .any)
        see(bars.matching(NSPredicate(format: "label BEGINSWITH 'Today, ' AND label ENDSWITH ' so far'")).firstMatch, "today's bar")
        app.buttons["Month"].firstMatch.tap()
        see(bars.matching(NSPredicate(format: "label BEGINSWITH 'Today, ' AND label ENDSWITH ' so far'")).firstMatch, "today's bar in the month")
        picture("Listening, month")
        app.buttons["Year"].firstMatch.tap()
        see(bars.matching(NSPredicate(format: "label ENDSWITH ' so far'")).firstMatch, "this month's bar")
        app.buttons["Goals"].firstMatch.tap()
        let goal = bars["Listening time each week"].firstMatch
        see(goal, "the week's goal")
        XCTAssertEqual(goal.value as? String, "7 hours")
        picture("Goals")
    }

    func testSettingsAreFoundByWhatIsSaidUnderThem() {
        launchWithSample()
        button("Settings").tap()
        let field = app.textFields["Search settings"]
        see(field, "the settings")
        field.tap()
        field.typeText("few seconds earlier")
        until("the others go") { !app.staticTexts["Skip back"].exists }
        see(app.staticTexts["Smart rewind"], "the one that says it")
        picture("Settings found")
    }

    func testSearchFindsABookAndSaysWhenThereIsNone() {
        launchWithSample()
        let field = app.textFields.firstMatch
        let none = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'No book matches'")).firstMatch
        field.tap()
        field.typeText("thoreau")
        // The book's name is also on the bar beneath, so what is looked for is that nothing says it was not found.
        until("the results take the library's place") { !app.staticTexts["All books"].exists }
        XCTAssertFalse(none.exists, "The book is found by its author")
        button("Clear").tap()
        field.typeText("zzzz")
        see(none, "that there is no such book")
        picture("Nothing found")
    }

    // MARK: Steps

    private var marks: Int {
        Int(button(startingWith: "Marks, ").label.split(separator: " ").last ?? "") ?? -1
    }

    /// Other tests leave the sample part way; each one here begins at the beginning.
    private func goToTheStart() {
        button("Chapters").tap()
        see(button(startingWith: "Economy, "), "the chapter")
        button(startingWith: "Economy, ").tap()
        until("the start of the book") { seconds <= 1 }
    }

    /// Any touch outside a menu closes it. At the edge, since the Sound panel fills nearly all of a small iPhone.
    private func closeTheMenu() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: 0.4)).tap()
    }
}
