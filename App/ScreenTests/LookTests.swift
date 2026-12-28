import XCTest

/// Every main screen in light and dark: a picture of each, and Apple's own accessibility check of what is on it.
@MainActor final class LookTests: ScreenTest {
    func testEveryMainScreenInLight() throws { try tour("light") }
    func testEveryMainScreenInDark() throws { try tour("dark") }

    private func tour(_ appearance: String) throws {
        continueAfterFailure = true
        launchWithSample(["appearance": appearance])
        try check("Library, \(appearance)")

        button("Settings").tap()
        see(app.buttons["Done"], "the settings")
        try check("Settings, \(appearance)")
        button("Done").tap()

        button("Add books").tap()
        see(app.staticTexts["Any computer, over Wi-Fi"], "the ways to add books")
        try check("Add books, \(appearance)")
        button("Close").tap()

        openThePlayer()
        try check("Player, \(appearance)")
        button("Chapters").tap()
        see(app.staticTexts["Chapters"], "the chapters")
        try check("Chapters, \(appearance)")
        button(startingWith: "Economy, ").tap()
        button(startingWith: "Walden, ").tap()
        see(app.buttons["More"], "the book's page")
        try check("Book page, \(appearance)")
    }

    private func check(_ screen: String) throws {
        // Sheets slide in; a check made half way finds faults that are only movement.
        RunLoop.current.run(until: .now.addingTimeInterval(1))
        picture(screen)
        var found: [String] = []
        try app.performAccessibilityAudit { issue in
            found.append("\(issue.compactDescription) | \(issue.element?.label.prefix(60) ?? "no element")")
            return true
        }
        let list = XCTAttachment(string: found.sorted().joined(separator: "\n"))
        list.name = "Audit, \(screen)"
        list.lifetime = .keepAlways
        add(list)
        for line in Set(found).sorted() { print("AUDIT | \(screen) | \(line)") }
    }
}
