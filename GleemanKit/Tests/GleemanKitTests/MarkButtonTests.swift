import Foundation
import Testing
@testable import GleemanKit

struct MarkButtonTests {
    private var book: Book { Book(title: "Walden", author: "Henry David Thoreau", narrator: "", files: [], chapters: [Chapter(title: "Walden", start: 0)], hasCover: false) }

    @Test func aBookWithNoChoiceOfItsOwnTakesTheOneForNewBooks() {
        #expect(book.markButton(app: .large) == .large)
        #expect(book.markButton(app: .hidden) == .hidden)
    }

    @Test func aBooksOwnChoiceWinsOverTheOneForNewBooks() {
        var novel = book
        novel.markButton = .small
        #expect(novel.markButton(app: .large) == .small)
        novel.markButton = .large
        #expect(novel.markButton(app: .hidden) == .large)
    }

    @Test func theSavedSettingIsLargeUnlessItNamesAnotherSize() {
        #expect(MarkButton(saved: nil) == .large)
        #expect(MarkButton(saved: "nonsense") == .large)
        #expect(MarkButton(saved: "small") == .small)
        #expect(MarkButton(saved: "hidden") == .hidden)
    }

    @Test func onlyAHiddenButtonLeavesTheSmallBar() {
        #expect(MarkButton.large.showsOnSmallBar)
        #expect(MarkButton.small.showsOnSmallBar)
        #expect(!MarkButton.hidden.showsOnSmallBar)
    }

    @Test func theSizesAreNamedAsDrawn() {
        #expect(MarkButton.allCases.map(\.name) == ["Large", "Small", "Hidden"])
    }

    @Test func aBookSavedBeforeTheChoiceExistedStillOpensAndTheChoiceIsKept() throws {
        var novel = book
        var saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(novel)) as! [String: Any]
        saved["markButton"] = nil
        let old = try JSONDecoder().decode(Book.self, from: JSONSerialization.data(withJSONObject: saved))
        #expect(old.markButton == nil)
        novel.markButton = .hidden
        #expect(try JSONDecoder().decode(Book.self, from: JSONEncoder().encode(novel)).markButton == .hidden)
    }
}
