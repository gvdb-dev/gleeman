import XCTest

/// Named to come after FirstRunTests, which needs an app without a book.
/// The words over the cover, the timeline of the whole book, the sleep timer at night and shorter pauses.
@MainActor final class NightAndCoverTests: ScreenTest {
    private func words(_ start: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch }

    func testCaptionsAreTurnedOnAndRemembered() {
        launchWithSample()
        openThePlayer()
        XCTAssertNotEqual(button("Captions").value as? String, "On")
        button("Captions").tap()
        until("they are on") { button("Captions").value as? String == "On" }
        button(startingWith: "Forward ").tap()
        RunLoop.current.run(until: .now.addingTimeInterval(2))
        picture("Captions")
        launchWithSample()
        openThePlayer()
        until("they are still on") { button("Captions").value as? String == "On" }
        button("Captions").tap()
        until("they are off") { button("Captions").value as? String != "On" }
    }

    func testTheReadAlongButtonCanBeHidden() {
        launchWithSample(["readAlongButton": "NO", "captionsOn": "YES"])
        openThePlayer()
        XCTAssertFalse(app.buttons["Read along"].exists)
        XCTAssertFalse(app.buttons["Captions"].exists)
        picture("Without Read along")
    }

    func testTheTimelineShowsTheWholeBook() {
        launchWithSample(["wholeBookLine": "YES"])
        see(app.staticTexts["All books"], "the library")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Walden' AND label CONTAINS ' left'")).firstMatch.tap()
        see(app.descendants(matching: .any)["Place in book"].firstMatch, "the whole book's timeline")
        see(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH '% of the book'")).firstMatch, "how far the book is")
        picture("Whole book")
    }

    func testTheTimerStartsAgainAtNightUntilItIsTurnedOff() {
        let hour = Calendar.current.component(.hour, from: .now)
        let night = ["sleepAtNight": "YES", "nightHours": "\(hour)-\((hour + 3) % 24)"]
        launchWithSample(night)
        openThePlayer()
        button("Sleep timer").tap()
        see(app.buttons["15 minutes"], "the sleep choices")
        picture("Sleep timer at night")
        button("15 minutes").tap()
        see(button(startingWith: "Sleep timer, 15"), "the timer is set")
        // Opened again there is no timer, until play is pressed.
        launchWithSample(night)
        openThePlayer()
        see(app.buttons["Sleep timer"], "no timer yet")
        button("Play").tap()
        see(button(startingWith: "Sleep timer, 15"), "the same timer again")
        button(startingWith: "Sleep timer, ").tap()
        button("Turn off").tap()
        button("Pause").tap()
        see(app.buttons["Play"], "it is paused")
        button("Play").tap()
        see(app.buttons["Pause"].firstMatch, "it plays")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sleep timer, '")).firstMatch.exists, "Turned off, it stays off for the night")
        button("Pause").tap()
    }

    func testShorterPausesPlayOnFromTheSamePlace() {
        launchWithSample()
        openThePlayer()
        button("Play").tap()
        see(app.buttons["Pause"].firstMatch, "it plays")
        button(startingWith: "Speed, ").tap()
        let shorter = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Shorten long pauses'")).firstMatch
        see(shorter, "the switch")
        let before = seconds
        shorter.tap()
        until("how much it saves is said", within: 30) { shorter.label.contains("saved in this one") }
        picture("Shorter pauses")
        shorter.tap()
        until("nothing is saved any more") { !shorter.label.contains("saved in this one") }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: 0.4)).tap()
        until("it plays on") { seconds > before + 3 }
        XCTAssertLessThan(seconds, before + 60)
        button("Pause").tap()
    }

    func testTheNewSettings() {
        launchWithSample(["sleepAtNight": "YES"])
        button("Settings").tap()
        see(app.staticTexts["Back and next on headphones"], "the first ones")
        app.textFields["Search settings"].tap()
        app.textFields["Search settings"].typeText("sleep timer")
        see(app.staticTexts["Night is"], "the sleep timer's")
        see(app.staticTexts["Shake for more time"], "the shake")
        picture("Sleep settings")
    }
}
