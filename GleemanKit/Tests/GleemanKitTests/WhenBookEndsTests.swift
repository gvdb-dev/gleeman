import Foundation
import Testing
@testable import GleemanKit

private func book(_ title: String, _ series: String? = nil, _ number: Double? = nil, finished: Bool = false) -> Book {
    Book(title: title, author: "A", narrator: "", series: series, seriesNumber: number, files: [], chapters: [Chapter(title: title, start: 0)],
         hasCover: false, lastPlayed: nil, finished: finished)
}

@Suite struct WhenBookEndsTests {
    private let one = book("Zero", "Moors", 1), two = book("Alpha", "Moors", 2), other = book("First", "Tides", 1), later = book("Second", "Tides", 2)
    private let early = book("Dawn", "Birds", 1), early2 = book("Dusk", "Birds", 2), alone = book("Mill"), alone2 = book("Abbey")
    private var all: [Book] { [alone, later, two, early2, one, alone2, other, early] }

    private func run(_ choice: WhenBookEnds, from start: Book, in books: [Book], leaving: Set<UUID> = []) -> [String] {
        var books = books, now = start, heard: [String] = []
        while heard.count < 50 {
            if let i = books.firstIndex(where: { $0.id == now.id }) { books[i].finished = true }
            guard let next = nextToPlay(after: now, in: books, choice, leaving: leaving) else { break }
            heard.append(next.title)
            now = next
        }
        return heard
    }

    @Test func stopIsStop() { #expect(run(.stop, from: one, in: all) == []) }

    @Test func theSeriesEndsWithItsLastBook() {
        #expect(run(.series, from: one, in: all) == ["Alpha"])
        #expect(run(.series, from: alone, in: all) == [])
    }

    /// The series in order, the next series by name, the books on their own by title, then round to what came before.
    @Test func everythingGoesSeriesAfterSeriesAndComesRound() {
        #expect(run(.everything, from: one, in: all) == ["Alpha", "First", "Second", "Abbey", "Mill", "Dawn", "Dusk"])
    }

    @Test func finishedBooksArePassedOver() {
        var books = all
        for i in books.indices where ["First", "Abbey", "Dawn"].contains(books[i].title) { books[i].finished = true }
        #expect(run(.everything, from: one, in: books) == ["Alpha", "Second", "Mill", "Dusk"])
    }

    /// The library can be a moment behind: the book that just ended never follows itself.
    @Test func theBookThatEndedIsNeverNext() {
        #expect(nextToPlay(after: alone, in: [alone], .everything, leaving: []) == nil)
    }

    @Test func whatCannotBePlayedAndTheSampleArePassedOver() {
        var sample = book("Walden"); sample.sample = true
        #expect(run(.everything, from: one, in: all + [sample], leaving: [two.id]) == ["First", "Second", "Abbey", "Mill", "Dawn", "Dusk"])
        #expect(run(.series, from: one, in: all, leaving: [two.id]) == [])
    }

    @Test func aBookNoLongerInTheLibraryLeadsNowhere() {
        #expect(nextToPlay(after: book("Gone"), in: all, .everything, leaving: []) == nil)
    }

    @Test func theChoiceIsStopUntilOneIsMade() {
        #expect(WhenBookEnds(saved: nil) == .stop)
        #expect(WhenBookEnds(saved: "nonsense") == .stop)
        #expect(WhenBookEnds(saved: "everything") == .everything)
    }
}

@Suite struct CountToNextTests {
    @Test func nothingIsTakenWhenNothingIsCounted() {
        var count = CountToNext()
        #expect(count.pressed(.play) == .pass)
        #expect(count.pressed(.toggle) == .pass)
        #expect(count.stay() == false)
    }

    @Test func playStartsItNow() {
        var count = CountToNext()
        count.begin()
        #expect(count.pressed(.play) == .start)
        #expect(count.phase == .opening)
    }

    /// The one button on wired headphones, and any pause, stop the count. The next press goes on.
    @Test func thePressAfterStayingGoesOn() {
        var count = CountToNext()
        count.begin()
        #expect(count.pressed(.toggle) == .stay)
        #expect(count.phase == .stayed)
        #expect(count.pressed(.toggle) == .start)
        count.begin()
        #expect(count.stay() == true)
        #expect(count.stay() == false)
        #expect(count.pressed(.play) == .start)
    }

    @Test func runningOutStartsItOnlyWhileCounting() {
        var count = CountToNext()
        count.begin()
        #expect(count.ranOut() == true)
        #expect(count.ranOut() == false)
        count.begin()
        _ = count.stay()
        #expect(count.ranOut() == false)
    }

    /// The next book may still be on its way here when the count is over. It can be stopped until it plays.
    @Test func theOneOnItsWayCanBeStopped() {
        var count = CountToNext()
        count.begin()
        _ = count.ranOut()
        #expect(count.phase == .opening)
        #expect(count.pressed(.play) == .wait)
        #expect(count.phase == .opening)
        #expect(count.stay() == true)
        #expect(count.phase == .stayed)
        #expect(count.pressed(.play) == .start)
        #expect(count.pressed(.toggle) == .stay)
        #expect(count.phase == .stayed)
    }

    /// One that did not come is still offered: Play tries it again, and does not start the finished book from its beginning.
    @Test func oneThatDidNotComeIsStillOffered() {
        var count = CountToNext()
        count.begin()
        _ = count.ranOut()
        count.offer()
        #expect(count.pressed(.play) == .start)
    }

    @Test func anotherBookEndsIt() {
        var count = CountToNext()
        count.begin()
        count.forget()
        #expect(count.pressed(.play) == .pass)
    }
}
