import Foundation
import Testing
@testable import GleemanKit

private func book(_ title: String, series: String? = nil, number: Double? = nil, linked: UUID? = UUID(), finished: Bool = false, keep: Bool? = nil) -> Book {
    var book = Book(title: title, author: "Homer", narrator: "", series: series, seriesNumber: number,
                    files: [BookFile(name: "a.m4b", duration: 100, fingerprint: title)], chapters: [Chapter(title: title, start: 0)], hasCover: false, finished: finished)
    if let linked { book.link = BookLink(folder: linked, path: title) }
    book.keep = keep
    return book
}

@Suite struct FetchingTests {
    @Test func whereABookIsIsSaidWithItsSize() {
        #expect(Fetching.whereabouts(place: "On your Mac", size: 402_000_000) == "On your Mac · 402 MB")
        #expect(Fetching.whereabouts(place: "On your Mac", size: nil) == "On your Mac")
        #expect(Fetching.whereabouts(place: "In Audiobooks", size: 1_100_000_000) == "In Audiobooks · 1.1 GB")
    }

    @Test func aBookBeingFetchedSaysHowFar() {
        #expect(Fetching.progress(fraction: 0.4, size: 412_000_000) == "Fetching · 40% of 412 MB")
        #expect(Fetching.progress(fraction: nil, size: 412_000_000) == "Fetching · 412 MB")
        #expect(Fetching.progress(fraction: nil, size: nil) == "Fetching")
        #expect(Fetching.waiting(size: 388_000_000) == "Waiting · 388 MB")
    }

    @Test func theLineAtTheTopCountsAndSaysWhatIsLeft() {
        let line = Fetching.line(total: 2, done: 0, bytesLeft: 635_000_000, held: nil, from: "On your Mac")
        #expect(line.title == "Fetching 2 books from your Mac" && line.detail == "1 of 2 · 635 MB to go")
        #expect(Fetching.line(total: 2, done: 1, bytesLeft: nil, held: nil, from: "In Audiobooks").title == "Fetching 2 books from Audiobooks")
        #expect(Fetching.line(total: 1, done: 0, bytesLeft: nil, held: nil) == Fetching.Line(title: "Fetching 1 book", detail: "1 of 1"))
        #expect(Fetching.line(total: 3, done: 1, bytesLeft: 10_000_000, held: "Waiting for your Mac") == Fetching.Line(title: "2 books to fetch", detail: "Waiting for your Mac"))
    }

    @Test func twoBooksAreFetchedAtATimeInTheOrderAsked() {
        let a = UUID(), b = UUID(), c = UUID()
        #expect(Fetching.next(queue: [a, b, c], running: []) == [a, b])
        #expect(Fetching.next(queue: [b, c], running: [a]) == [b])
        #expect(Fetching.next(queue: [c], running: [a, b]).isEmpty)
    }

    @Test func thereMustBeRoomWithSomeToSpare() {
        #expect(Fetching.hasRoom(needed: 1_000_000_000, free: 2_000_000_000))
        #expect(!Fetching.hasRoom(needed: 1_900_000_000, free: 2_000_000_000), "half a gigabyte is left free")
        #expect(Fetching.hasRoom(needed: 0, free: 100))
    }
}

@Suite struct KeepAheadTests {
    @Test func booksIStartFetchesNothingAhead() {
        let mac = UUID(), books = [book("Iliad", linked: mac), book("Odyssey", linked: mac)]
        #expect(Keeping.ahead(.started, from: mac, books: books, started: [books[0].id]).isEmpty)
    }

    @Test func theNextInASeriesIsFetchedAhead() {
        let mac = UUID()
        let one = book("Iliad", series: "Epic Cycle", number: 1, linked: mac), two = book("Odyssey", series: "Epic Cycle", number: 2, linked: mac)
        let three = book("Aeneid", series: "Epic Cycle", number: 3, linked: mac), alone = book("Walden", linked: mac)
        let books = [one, two, three, alone]
        #expect(Keeping.ahead(.next, from: mac, books: books, started: [one.id]) == [two.id])
        #expect(Keeping.ahead(.next, from: mac, books: books, started: []).isEmpty, "nothing started, nothing ahead")
        #expect(Keeping.ahead(.next, from: mac, books: books, started: [alone.id]).isEmpty)
    }

    @Test func theNextOneIsStillWantedWhenTheFirstIsFinished() {
        let mac = UUID()
        let one = book("Iliad", series: "Epic Cycle", number: 1, linked: mac, finished: true), two = book("Odyssey", series: "Epic Cycle", number: 2, linked: mac)
        #expect(Keeping.ahead(.next, from: mac, books: [one, two], started: [one.id]) == [two.id])
    }

    @Test func everyBookLeavesOutFinishedOnesAndOtherPlaces() {
        let mac = UUID()
        let done = book("Iliad", linked: mac, finished: true), here = book("Odyssey", linked: mac), elsewhere = book("Walden", linked: UUID()), own = book("Emma", linked: nil)
        let unwanted = book("Aeneid", linked: mac, keep: false)
        #expect(Keeping.ahead(.every, from: mac, books: [done, here, elsewhere, own, unwanted], started: []) == [here.id], "a book the listener unticked is left alone")
    }

    @Test func aBookFetchedAheadIsNotFreedAgain() {
        let ahead = book("Odyssey")
        #expect(!Keeping.wants(ahead, started: false, open: false, keepsStarted: true, freesFinished: true))
        #expect(Keeping.wants(ahead, started: false, open: false, keepsStarted: true, freesFinished: true, ahead: true))
        #expect(!Keeping.wants(book("Iliad", keep: false), started: false, open: false, keepsStarted: true, freesFinished: true, ahead: true), "the listener's own no still wins")
    }

    @Test func theWholeSeriesOfABook() {
        let mac = UUID()
        let one = book("Iliad", series: "Epic Cycle", number: 1, linked: mac), two = book("Odyssey", series: "Epic Cycle", number: 2, linked: mac), alone = book("Walden", linked: mac)
        #expect(Keeping.series(of: one, in: [one, two, alone]).map(\.id) == [one.id, two.id])
        #expect(Keeping.series(of: alone, in: [one, two, alone]).isEmpty, "a book in no series has none to keep")
    }

    @Test func aConnectionRemembersWhatToKeep() throws {
        var mac = Connection(kind: .voxcarrel, name: "Mac", addresses: [], user: "")
        #expect(mac.keeping == .started && mac.onlyOnWiFi)
        mac.keep = .every
        mac.wifiOnly = false
        let kept = try JSONDecoder().decode(Connection.self, from: JSONEncoder().encode(mac))
        #expect(kept.keeping == .every && !kept.onlyOnWiFi)
        // One saved before there was a choice.
        let old = try JSONDecoder().decode(Connection.self, from: Data(#"{"id":"46D5B102-265A-47D5-B1D6-9FA054917E37","kind":"voxcarrel","name":"Mac","addresses":[],"user":"","books":true,"place":true,"marks":true,"words":true,"details":true}"#.utf8))
        #expect(old.keeping == .started && old.onlyOnWiFi)
    }

    @Test func aListedBookKnowsItsSize() {
        let listed = ShelfBook(id: "12", title: "The Odyssey", author: "Homer", narrator: "", series: nil, seriesNumber: nil, duration: 300, size: 402_000_000)
        #expect(Shelf.book(for: listed, connection: UUID(), id: UUID()).link?.size == 402_000_000)
    }
}

@Suite struct SeriesRowTests {
    @Test func darkMeansUnderWayAndNextIsSaidInWords() {
        // The next book, not started: the word, and a plain button.
        #expect(SeriesRow.marks(next: true, begun: false, finished: false) == SeriesRow.Marks(dark: false, next: true))
        // A book under way: a dark button. It needs no word, its bar says it.
        #expect(SeriesRow.marks(next: true, begun: true, finished: false) == SeriesRow.Marks(dark: true, next: false))
        #expect(SeriesRow.marks(next: false, begun: true, finished: false) == SeriesRow.Marks(dark: true, next: false), "a second book under way is dark too")
        #expect(SeriesRow.marks(next: false, begun: false, finished: false) == SeriesRow.Marks(dark: false, next: false))
        #expect(SeriesRow.marks(next: true, begun: true, finished: true) == SeriesRow.Marks(dark: false, next: false))
    }
}

@Test func booksAlreadyFetchedAreNotStillToFetchWhenTheRestAreHeld() {
    #expect(Fetching.line(total: 3, done: 1, bytesLeft: nil, held: "Waiting for your Mac", from: "On your Mac").title == "2 books from your Mac to fetch")
    #expect(Fetching.line(total: 2, done: 1, bytesLeft: nil, held: "Waiting for your Mac").title == "1 book to fetch")
}
