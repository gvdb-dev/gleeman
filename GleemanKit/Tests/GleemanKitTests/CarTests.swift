import Foundation
import Testing
@testable import GleemanKit

private let chapters = [Chapter(title: "Economy", start: 0), Chapter(title: "Sounds", start: 600), Chapter(title: "Solitude", start: 1500)]

private func book(_ title: String, played: Double? = nil, finished: Bool = false, chapters: [Chapter] = chapters, author: String = "Henry David Thoreau") -> Book {
    var book = Book(title: title, author: author, narrator: "", files: [BookFile(name: "a.m4a", duration: 2400, fingerprint: title)], chapters: chapters,
                    hasCover: false, added: Date(timeIntervalSinceReferenceDate: 0))
    book.lastPlayed = played.map { Date(timeIntervalSinceReferenceDate: $0) }
    book.finished = finished
    return book
}

@Suite struct CarTests {
    @Test func theSpeedButtonStepsUpThenGoesBackToOne() {
        #expect(nextCarSpeed(after: 1) == 1.2)
        #expect(nextCarSpeed(after: 1.2) == 1.5)
        #expect(nextCarSpeed(after: 1.5) == 2)
        #expect(nextCarSpeed(after: 2) == 1)
    }

    @Test func aSpeedBetweenStepsGoesToTheNextStepUp() {
        #expect(nextCarSpeed(after: 1.25) == 1.5)
        #expect(nextCarSpeed(after: 0.8) == 1)
        #expect(nextCarSpeed(after: 3) == 1)
    }

    @Test func choosingTheOpenBookInTheCarOnlyShowsItAndAnotherBookStarts() {
        let open = UUID(), other = UUID()
        #expect(carStarts(chosen: open, open: open) == false)
        #expect(carStarts(chosen: other, open: open) == true)
        #expect(carStarts(chosen: other, open: nil) == true)
    }

    @Test func theCarListsOnlyBooksThatAreOnTheIPhone() {
        let here = book("Here", played: 10), away = book("Away", played: 20)
        #expect(carBooks([here, away], away: [away.id]).map(\.title) == ["Here"])
        #expect(carBooks([here, away], away: []).map(\.title) == ["Here", "Away"])
    }

    @Test func booksInProgressAreThoseStartedAndNotFinishedMostRecentFirst() {
        let books = [book("A", played: 10), book("B"), book("C", played: 30), book("D", played: 40, finished: true)]
        #expect(inProgress(books).map(\.title) == ["C", "A"])
    }

    @Test func theContinueLineNamesTheChapterAndTheTimeLeftInIt() {
        #expect(continueLine(book("Walden"), place: 1360) == "Sounds · 2 min left in chapter")
    }

    @Test func theLastChapterRunsToTheEndOfTheBook() {
        #expect(continueLine(book("Walden"), place: 1800) == "Solitude · 10 min left in chapter")
        // Time left is the listener's time, at the book's speed, as on the player.
        #expect(continueLine(book("Walden"), place: 1800, speed: 2) == "Solitude · 5 min left in chapter")
    }

    @Test func aBookOfOneChapterSaysTheTimeLeftAlone() {
        #expect(continueLine(book("Walden", chapters: [Chapter(title: "Walden", start: 0)]), place: 600) == "30 min left")
    }

    @Test func aChapterRowHasItsLengthAndItsMarks() {
        let rows = chapterRows(book("Walden"), marksPressedAt: [680, 1499, 1520])
        #expect(rows.map(\.title) == ["Economy", "Sounds", "Solitude"])
        #expect(rows.map(\.length) == [600, 900, 900])
        #expect(rows.map(\.marks) == [0, 2, 1])
        #expect(rows.map(\.start) == [0, 600, 1500])
    }

    @Test func lengthsReadAsMinutesAndHours() {
        #expect(lengthWords(20) == "20 s")
        #expect(lengthWords(40) == "1 min")
        #expect(lengthWords(125) == "2 min")
        #expect(lengthWords(7200) == "2 h")
        #expect(lengthWords(9660) == "2 h 41 min")
    }

    @Test func aLibraryRowForABookNamesItsAuthor() {
        #expect(carLibraryLine(.book(book("Walden"))) == "Henry David Thoreau")
    }

    @Test func aLibraryRowForASeriesCountsItsBooks() {
        let series = Series(name: "Sherlock Holmes", books: [book("A", author: "Arthur Conan Doyle"), book("B", author: "Arthur Conan Doyle")])
        #expect(carLibraryLine(.series(series)) == "2 books · Arthur Conan Doyle")
    }
}
