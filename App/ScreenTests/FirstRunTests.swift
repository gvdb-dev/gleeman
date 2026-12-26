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
        button("Got it").tap()
        button("Pause").tap()
        leaveThePlayer()
        picture("Library with the sample")
    }
}
