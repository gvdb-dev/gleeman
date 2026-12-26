import XCTest

/// The way in, on a phone that has never had Gleeman. run.sh removes the app first, and runs these before the others.
@MainActor final class FirstRunTests: ScreenTest {
    func testANewListenerCanAddBooksOrTryTheSample() throws {
        launch()
        guard app.staticTexts["Your books will be here."].waitForExistence(timeout: 10) else {
            throw XCTSkip("This phone already has books. run.sh starts from an empty one.")
        }
        picture("First run")

        button("Add books").tap()
        see(app.staticTexts["Any computer, over Wi-Fi"], "the ways to add books")
        picture("Add books")
        button("Close").tap()

        see(app.buttons["Try the sample"], "the sample's offer")
        button("Try the sample").tap()
        see(app.buttons["Pause"], "the sample plays at once")
        until("the place moves") { seconds >= 2 }
        picture("Read along")

        // The first mark explains itself, once.
        button("Mark").tap()
        see(app.staticTexts["Your first mark"], "the first mark's sheet", within: 20)
        picture("First mark")
        // Too long for one line on any iPhone: a line's height means its end was cut off.
        XCTAssertGreaterThan(app.staticTexts["Gleeman kept the last half minute. Playing carries on."].frame.height, 30, "All of what was kept is said")
        button("Got it").tap()
        button("Pause").tap()
        leaveThePlayer()
        picture("Library with the sample")
    }
}
