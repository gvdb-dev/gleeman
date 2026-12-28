import XCTest

/// What every screen test shares: opening the app, finding things by the names VoiceOver reads, and keeping pictures.
/// The Walden sample that comes with the app is the book, so nothing is fetched and every run hears the same words.
@MainActor class ScreenTest: XCTestCase {
    let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
    }

    /// Opens the app. `answers` are saved settings for this launch only, such as a tip already seen.
    func launch(_ answers: [String: String] = [:]) {
        app.launchArguments = answers.sorted { $0.key < $1.key }.flatMap { ["-\($0.key)", $0.value] }
        app.launch()
    }

    /// Opens the app with the sample in the library, adding it if this is the first test to need it, and stops it playing.
    func launchWithSample(_ answers: [String: String] = [:]) {
        launch(["firstMarkShown": "YES"].merging(answers) { $1 })
        let offer = app.buttons["Try the sample"]
        if offer.waitForExistence(timeout: 3) {
            offer.tap()
            see(app.buttons["Pause"].firstMatch, "the sample plays")
            button("Pause").tap()
            see(app.buttons["Play"], "the sample stops")
            leaveThePlayer()
        }
        see(app.staticTexts["All books"], "the library")
    }

    func openThePlayer() {
        // The book under Continue, which says how much is left. VoiceOver reads its lines as one button.
        front(NSPredicate(format: "label BEGINSWITH 'Walden' AND label CONTAINS ' left'")).tap()
        see(place, "the player")
        if app.buttons["Back to the cover"].exists { button("Back to the cover").tap() }
        see(app.buttons["Chapters"], "the cover")
    }

    func leaveThePlayer() {
        if app.buttons["Back to the cover"].exists { button("Back to the cover").tap() }
        see(app.buttons["Back to the library"], "the way back")
        button("Back to the library").tap()
        see(app.staticTexts["All books"], "the library")
    }

    var place: XCUIElement { app.descendants(matching: .any)["Place in chapter"].firstMatch }

    /// The place in the chapter, in seconds, from what VoiceOver reads.
    var seconds: Int {
        let clock = place.value as? String ?? ""
        return clock.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
    }

    /// The button with this name on the screen in front. The library stays in place beneath the player, with buttons of its own.
    func button(_ name: String) -> XCUIElement { front(NSPredicate(format: "label == %@", name)) }
    func button(startingWith words: String) -> XCUIElement { front(NSPredicate(format: "label BEGINSWITH %@", words)) }

    private func front(_ name: NSPredicate) -> XCUIElement {
        let all = app.buttons.matching(name)
        return all.allElementsBoundByIndex.last { $0.isHittable } ?? all.firstMatch
    }

    func see(_ element: XCUIElement, _ what: String, within: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: within), "Not seen: \(what)", file: file, line: line)
    }

    /// Waits for something to become true, for what changes without a new element appearing.
    func until(_ what: String, within: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line, _ true: () -> Bool) {
        let end = Date.now.addingTimeInterval(within)
        while !`true`(), Date.now < end { RunLoop.current.run(until: .now.addingTimeInterval(0.2)) }
        XCTAssertTrue(`true`(), "Did not happen: \(what)", file: file, line: line)
    }

    /// Keeps a picture of the screen in the results, whether or not the test passes.
    func picture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
