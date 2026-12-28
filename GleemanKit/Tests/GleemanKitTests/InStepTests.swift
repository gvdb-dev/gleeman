import Foundation
import Testing
@testable import GleemanKit

private func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + seconds) }

@Suite struct ConnectingTests {
    @Test func aBareNameGetsHttpAndTheUsualPort() {
        #expect(Connecting.address("macbook.local", port: 8765)?.absoluteString == "http://macbook.local:8765")
        #expect(Connecting.address(" 100.64.0.7 ", port: 8765)?.absoluteString == "http://100.64.0.7:8765")
    }
    @Test func aPortOrSchemeTheListenerTypedIsKept() {
        #expect(Connecting.address("macbook.local:9000", port: 8765)?.absoluteString == "http://macbook.local:9000")
        #expect(Connecting.address("https://books.example.org/abs/", port: 8765)?.absoluteString == "https://books.example.org/abs")
    }
    @Test func nonsenseIsNoAddress() {
        #expect(Connecting.address("", port: 8765) == nil)
        // A password typed into the address is neither kept nor shown.
        #expect(Connecting.address("http://sam:made-up@books.example.org/abs", port: 8765)?.absoluteString == "http://books.example.org/abs")
        #expect(!Step.trouble(mac: false, problem: .refused, at: URL(string: "http://sam:made-up@books.example.org")).contains("made-up"))
        let old = Connection(kind: .audiobookshelf, name: "Books", addresses: [URL(string: "http://sam:made-up@books.example.org")!, URL(string: "http://books.example.org")!], user: "sam")
        #expect(old.plain.addresses.map(\.absoluteString) == ["http://books.example.org"])
        #expect(Connecting.address("not an address", port: 8765) == nil)
        #expect(Connecting.address("ftp://x", port: 8765) == nil)
    }
    @Test func theCodeVoxCarrelShowsIsRead() throws {
        let link = "voxcarrel://connect?name=MacBook%20Pro&address=http%3A%2F%2F192.168.1.20%3A8765&address=http%3A%2F%2F100.64.0.7%3A8765&device=Guy%27s%20iPhone&token=k7mq-x2pd-9fhw"
        let invitation = try #require(Connecting.invitation(link))
        #expect(invitation.name == "MacBook Pro")
        #expect(invitation.addresses.map(\.absoluteString) == ["http://192.168.1.20:8765", "http://100.64.0.7:8765"])
        #expect(invitation.device == "Guy's iPhone")
        #expect(invitation.token == "k7mq-x2pd-9fhw")
    }
    @Test func anotherCodeIsNotAnInvitation() {
        #expect(Connecting.invitation("https://example.org/?token=x") == nil)
        #expect(Connecting.invitation("voxcarrel://connect?name=Mac") == nil)
        #expect(Connecting.invitation("voxcarrel://book/12") == nil)
    }
}

@Suite struct ShelfReadingTests {
    static let list = Data(#"""
    {"results":[
     {"id":"12","updatedAt":1800000000000,"media":{"duration":36000.5,"numTracks":3,"size":412000000,
       "metadata":{"title":"The Odyssey","authorName":"Homer","narratorName":"Ian McKellen","seriesName":"Epic Cycle #2"}}},
     {"id":"li_abc","media":{"duration":0,"numTracks":0,"metadata":{"title":"An ebook only","authorName":""}}},
     {"id":"13","mediaType":"book","media":{"duration":120,"numTracks":1,"metadata":{"title":"Walden","authorName":"Henry David Thoreau","narratorName":"","seriesName":""}}}
    ],"total":3}
    """#.utf8)

    @Test func theListGivesBooksThatHaveAudio() throws {
        let books = try Shelf.books(inList: Self.list)
        #expect(books.map(\.id) == ["12", "13"])
        #expect(books[0].title == "The Odyssey")
        #expect(books[0].author == "Homer")
        #expect(books[0].narrator == "Ian McKellen")
        #expect(books[0].series == "Epic Cycle")
        #expect(books[0].seriesNumber == 2)
        #expect(books[0].duration == 36000.5)
        #expect(books[0].size == 412_000_000)
        #expect(books[1].series == nil)
    }
    @Test func whatIsNotAListThrows() {
        #expect(throws: (any Error).self) { try Shelf.books(inList: Data("<html>".utf8)) }
    }
    @Test func oneBookGivesItsFilesInOrderAndItsChapters() throws {
        let item = Data(#"""
        {"id":"12","media":{"duration":300,"metadata":{"title":"The Odyssey","authors":[{"name":"Homer"},{"name":"Emily Wilson"}],"narrators":["Ian McKellen"],
          "series":[{"name":"Epic Cycle","sequence":"2"}]},
          "tracks":[{"index":2,"duration":200,"contentUrl":"/api/items/12/file/902","metadata":{"filename":"02 Book Two.m4a"}},
                    {"index":1,"duration":100,"contentUrl":"/api/items/12/file/901","metadata":{"filename":"01 Book One.m4a"}}],
          "chapters":[{"id":0,"start":0,"end":100,"title":"Book One"},{"id":1,"start":100,"end":300,"title":"Book Two"}]},
         "userMediaProgress":{"currentTime":150.5,"isFinished":false,"lastUpdate":1800000060000,"voxcarrelSource":"ebook","voxcarrelDevice":"KOReader"}}
        """#.utf8)
        let book = try Shelf.book(inItem: item)
        #expect(book.author == "Homer, Emily Wilson")
        #expect(book.files.map(\.name) == ["01 Book One.m4a", "02 Book Two.m4a"])
        #expect(book.files.map(\.path) == ["/api/items/12/file/901", "/api/items/12/file/902"])
        #expect(book.chapters == [Chapter(title: "Book One", start: 0), Chapter(title: "Book Two", start: 100)])
        #expect(book.seriesNumber == 2)
        #expect(book.place == RemotePlace(seconds: 150.5, at: date(60), finished: false, from: "ebook", device: "KOReader"))
    }
    @Test func twoFilesOfOneNameAreToldApart() throws {
        let item = Data(#"{"id":"1","media":{"metadata":{"title":"T"},"tracks":[{"index":1,"duration":1,"contentUrl":"/a","metadata":{"filename":"x.mp3"}},{"index":2,"duration":1,"contentUrl":"/b","metadata":{"filename":"x.mp3"}}]}}"#.utf8)
        #expect(try Shelf.book(inItem: item).files.map(\.name) == ["x.mp3", "2 x.mp3"])
    }
    @Test func aFileNameCannotClimbOutOfTheBooksFolder() throws {
        let item = Data(#"{"id":"1","media":{"metadata":{"title":"T"},"tracks":[{"index":1,"duration":1,"contentUrl":"/a","metadata":{"filename":"../../evil.mp3"}}]}}"#.utf8)
        #expect(try Shelf.book(inItem: item).files.map(\.name) == ["evil.mp3"])
    }
    @Test func aNewBookFromAServerWaitsToBeFetched() throws {
        let listed = try Shelf.books(inList: Self.list)[0], connection = UUID(), id = UUID()
        let book = Shelf.book(for: listed, connection: connection, id: id)
        #expect(book.id == id)
        #expect(book.title == "The Odyssey")
        #expect(book.author == "Homer")
        #expect(book.link?.folder == connection && book.link?.path == "12" && book.link?.size == 412_000_000)
        #expect(book.isWaiting)
        #expect(book.files.first?.fingerprint == Shelf.fingerprint(connection: connection, item: "12"))
    }
    @Test func onlyBooksNotYetListedAreNew() throws {
        let listed = try Shelf.books(inList: Self.list), connection = UUID()
        let have = Shelf.book(for: listed[0], connection: connection, id: UUID())
        let hidden: Set<String> = [Shelf.fingerprint(connection: connection, item: "13")]
        #expect(Shelf.new(listed, connection: connection, books: [have], hidden: []).map(\.id) == ["13"])
        #expect(Shelf.new(listed, connection: connection, books: [have], hidden: hidden).isEmpty)
    }
    @Test func everyPlaceTheServerKeepsIsRead() throws {
        let me = Data(#"{"user":{"mediaProgress":[{"libraryItemId":"12","currentTime":88,"isFinished":true,"lastUpdate":1800000005000}]}}"#.utf8)
        #expect(try Shelf.places(inSignIn: me) == ["12": RemotePlace(seconds: 88, at: date(5), finished: true)])
        let plain = Data(#"{"mediaProgress":[{"libraryItemId":"12","currentTime":88,"isFinished":false,"lastUpdate":1800000005000}]}"#.utf8)
        #expect(try Shelf.places(inSignIn: plain)["12"]?.finished == false)
    }
}

@Suite struct PlaceInStepTests {
    @Test func furtherOnElsewhereAndLaterIsOffered() {
        let theirs = RemotePlace(seconds: 900, at: date(100), finished: false)
        #expect(Step.offer(mine: 300, saved: date(0), theirs: theirs) == theirs)
    }
    @Test func behindIsIgnored() {
        #expect(Step.offer(mine: 900, saved: date(0), theirs: RemotePlace(seconds: 300, at: date(100), finished: false)) == nil)
    }
    @Test func aFewSecondsOnIsNotWorthAsking() {
        #expect(Step.offer(mine: 300, saved: date(0), theirs: RemotePlace(seconds: 320, at: date(100), finished: false)) == nil)
    }
    @Test func aPlaceOlderThanMineIsIgnored() {
        #expect(Step.offer(mine: 300, saved: date(100), theirs: RemotePlace(seconds: 900, at: date(50), finished: false)) == nil)
    }
    @Test func aBookJustBegunHereIsOfferedTheOlderPlace() {
        // Opening a book saves its place at once, so a book just begun looks newer than any place elsewhere.
        let theirs = RemotePlace(seconds: 900, at: date(50), finished: false)
        #expect(Step.offer(mine: 8, saved: date(100), theirs: theirs) == theirs)
        #expect(Step.offer(mine: 75, saved: date(100), theirs: theirs) == nil)
    }
    @Test func myOwnPlaceComingBackIsIgnored() {
        let theirs = RemotePlace(seconds: 900, at: date(100), finished: false)
        #expect(Step.offer(mine: 300, saved: date(0), theirs: theirs, lastSent: 900) == nil)
    }
    @Test func aPlaceTheListenerTurnedDownIsNotOfferedAgain() {
        let theirs = RemotePlace(seconds: 900, at: date(100), finished: false)
        #expect(Step.offer(mine: 300, saved: date(0), theirs: theirs, declined: date(100)) == nil)
        #expect(Step.offer(mine: 300, saved: date(0), theirs: theirs, declined: date(50)) == theirs)
    }
    @Test func theCardSaysWhereTheOtherPlaceIs() {
        let chapters = [Chapter(title: "Economy", start: 0), Chapter(title: "The Ponds", start: 600)]
        let ebook = RemotePlace(seconds: 960, at: date(0), finished: false, from: "ebook", device: "KOReader")
        #expect(Step.title(ebook) == "You are further on in the ebook")
        #expect(Step.detail(ebook, chapters: chapters, now: date(3700)) == "The Ponds, 6 min in \u{00B7} KOReader, an hour ago")
        let player = RemotePlace(seconds: 30, at: date(0), finished: false, device: "iPad")
        #expect(Step.title(player) == "You are further on elsewhere")
        #expect(Step.detail(player, chapters: chapters, now: date(120)) == "Economy, 30 s in \u{00B7} iPad, 2 min ago")
        #expect(Step.detail(RemotePlace(seconds: 30, at: date(0), finished: false), chapters: chapters, now: date(10)) == "Economy, 30 s in \u{00B7} just now")
    }
    @Test func aPlaceIsSaidTheWayAudiobookshelfTakesIt() throws {
        let body = try #require(try JSONSerialization.jsonObject(with: Step.body(seconds: 150, duration: 300, finished: false, at: date(1))) as? [String: Any])
        #expect(body["currentTime"] as? Double == 150)
        #expect(body["duration"] as? Double == 300)
        #expect(body["progress"] as? Double == 0.5)
        #expect(body["isFinished"] as? Bool == false)
        #expect(body["lastUpdate"] as? Int == 1_800_000_001_000)
    }
}

@Suite struct WaitingTests {
    @Test func onlyTheLatestPlaceOfABookWaits() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), book = UUID()
        let store = WaitingStore(folder: folder)
        try await store.wait(WaitingPlace(book: book, seconds: 10, finished: false, at: date(0)))
        try await store.wait(WaitingPlace(book: book, seconds: 20, finished: false, at: date(5)))
        #expect(await store.places() == [WaitingPlace(book: book, seconds: 20, finished: false, at: date(5))])
        #expect(await WaitingStore(folder: folder).places().count == 1)
        try await store.sent(book, at: date(5))
        #expect(await store.places().isEmpty)
    }
    @Test func aPlaceSaidWhileSendingStillWaits() async throws {
        let store = WaitingStore(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)), book = UUID()
        try await store.wait(WaitingPlace(book: book, seconds: 10, finished: false, at: date(0)))
        try await store.wait(WaitingPlace(book: book, seconds: 20, finished: false, at: date(5)))
        try await store.sent(book, at: date(0))
        #expect(await store.places().map(\.seconds) == [20])
    }
}

@Suite struct SettlingTests {
    @Test func whatIChangedWinsAndIsSent() {
        #expect(Step.settle(base: 1.0, mine: 1.5, theirs: 1.0) == Settled(value: 1.5, send: true))
        #expect(Step.settle(base: 1.0, mine: 1.5, theirs: 2.0) == Settled(value: 1.5, send: true))
    }
    @Test func whatOnlyTheyChangedIsTaken() {
        #expect(Step.settle(base: 1.0, mine: 1.0, theirs: 2.0) == Settled(value: 2.0, send: false))
    }
    @Test func nothingChangedNothingSent() {
        #expect(Step.settle(base: 1.0, mine: 1.0, theirs: 1.0) == Settled(value: 1.0, send: false))
    }
    @Test func theFirstTimeMineIsSentUnlessTheyHaveOneAndIHaveNot() {
        #expect(Step.settle(base: nil, mine: 1.2 as Double?, theirs: nil) == Settled(value: 1.2, send: true))
        #expect(Step.settle(base: nil, mine: nil as Double?, theirs: 2.0) == Settled(value: 2.0, send: false))
        #expect(Step.settle(base: nil as Double?, mine: nil, theirs: nil) == Settled(value: nil, send: false))
    }
}

@Suite struct MarksInStepTests {
    private func mark(_ text: String, note: String = "", from: TextSource = .phone) -> Mark {
        Mark(id: UUID(), book: UUID(), start: 10, end: 40, pressed: 40, text: text, textFrom: from, note: note, made: date(0), changed: date(0), reviewed: true, binned: nil)
    }
    @Test func theBooksOwnWordsReplaceHeardOnes() {
        let mine = mark("the mass of men lead lives of quite desperation")
        let theirs = RemoteMark(id: mine.id, text: "The mass of men lead lives of quiet desperation.", fromBook: true, note: "")
        let merged = Step.merge([mine], with: [theirs], sentNotes: [:], now: date(9))
        #expect(merged.count == 1)
        #expect(merged[0].text == "The mass of men lead lives of quiet desperation.")
        #expect(merged[0].textFrom == .book)
        #expect(merged[0].changed == date(9))
    }
    @Test func wordsTheListenerCorrectedAreKept() {
        let mine = mark("My own correction.", from: .edited)
        let theirs = RemoteMark(id: mine.id, text: "The book's.", fromBook: true, note: "")
        #expect(Step.merge([mine], with: [theirs], sentNotes: [:], now: date(9)).isEmpty)
    }
    @Test func wordsAreNotTakenWhenTheSwitchIsOff() {
        let mine = mark("heard")
        let theirs = RemoteMark(id: mine.id, text: "Book.", fromBook: true, note: "")
        #expect(Step.merge([mine], with: [theirs], sentNotes: [:], words: false, now: date(9)).isEmpty)
    }
    @Test func aNoteChangedOnTheMacComesBack() {
        let mine = mark("words", note: "old")
        let theirs = RemoteMark(id: mine.id, text: "words", fromBook: false, note: "new")
        let merged = Step.merge([mine], with: [theirs], sentNotes: [mine.id: "old"], now: date(9))
        #expect(merged.first?.note == "new")
        #expect(merged.first?.changed == date(9))
        #expect(merged.first?.textFrom == .phone)
    }
    @Test func aNoteChangedOnThePhoneStaysEvenIfTheMacChangedItToo() {
        let mine = mark("words", note: "mine now")
        let theirs = RemoteMark(id: mine.id, text: "words", fromBook: false, note: "theirs now")
        #expect(Step.merge([mine], with: [theirs], sentNotes: [mine.id: "old"], now: date(9)).isEmpty)
    }
    @Test func aNoteNeverSentIsNotLostToAnEmptyOneOnTheMac() {
        let mine = mark("words", note: "just written")
        let theirs = RemoteMark(id: mine.id, text: "words", fromBook: false, note: "")
        #expect(Step.merge([mine], with: [theirs], sentNotes: [:], now: date(9)).isEmpty)
    }
    @Test func aMarkTheMacDoesNotKnowIsLeftAlone() {
        #expect(Step.merge([mark("words")], with: [RemoteMark(id: UUID(), text: "x", fromBook: true, note: "y")], sentNotes: [:], now: date(9)).isEmpty)
    }
    @Test func whatTheMacAnswersIsRead() throws {
        let id = UUID()
        let data = Data(#"{"marks":[{"id":"\#(id.uuidString)","text":"T","fromBook":true,"note":"N"},{"id":"not-an-id","text":"x","fromBook":false,"note":""}]}"#.utf8)
        #expect(try Step.marks(inAnswer: data) == [RemoteMark(id: id, text: "T", fromBook: true, note: "N")])
    }
    @Test func marksAreSentInTheShapeOfTheFile() throws {
        let one = mark("Simplify, simplify.", note: "For the talk.")
        let said = try #require(try JSONSerialization.jsonObject(with: Step.body(marks: [one])) as? [String: Any])
        let first = try #require((said["marks"] as? [[String: Any]])?.first)
        #expect(first["id"] as? String == one.id.uuidString)
        #expect(first["start"] as? Double == 10)
        #expect(first["end"] as? Double == 40)
        #expect(first["text"] as? String == "Simplify, simplify.")
        #expect(first["note"] as? String == "For the talk.")
        #expect(first["made"] as? String == "2027-01-15T08:00:00Z")
    }
    @Test func marksGoToAudiobookshelfAsBookmarks() {
        #expect(Step.bookmarkTitle(mark("Simplify, simplify.", note: "For the talk.")) == "For the talk.")
        #expect(Step.bookmarkTitle(mark("Simplify, simplify.")) == "Simplify, simplify.")
        #expect(Step.bookmarkTitle(mark(String(repeating: "word ", count: 80))).count <= 200)
        #expect(Step.bookmarkTitle(mark("")) == "Mark")
    }
}

@Suite struct TwinTests {
    private func book(_ title: String, _ author: String, _ duration: Double) -> Book {
        Book(title: title, author: author, narrator: "", files: [BookFile(name: "a.m4b", duration: duration, fingerprint: UUID().uuidString)], chapters: [Chapter(title: title, start: 0)], hasCover: false)
    }
    private func listed(_ id: String, _ title: String, _ author: String, _ duration: Double) -> ShelfBook {
        ShelfBook(id: id, title: title, author: author, narrator: "", series: nil, seriesNumber: nil, duration: duration, size: nil)
    }
    @Test func theSameRecordingOnTheServerIsFound() {
        let all = [listed("1", "Middlemarch", "George Eliot", 100_000), listed("2", "Walden", "Henry David Thoreau", 36_050)]
        #expect(Shelf.twin(of: book("walden ", "Thoreau, Henry David", 36_000), in: all)?.id == "2")
        #expect(Shelf.twin(of: book("Walden", "Henry David Thoreau", 36_000), in: all)?.id == "2")
    }
    @Test func anotherRecordingOfTheSameBookIsNotATwin() {
        #expect(Shelf.twin(of: book("Walden", "Henry David Thoreau", 30_000), in: [listed("2", "Walden", "Henry David Thoreau", 36_000)]) == nil)
    }
    @Test func anotherAuthorOrTitleIsNotATwin() {
        #expect(Shelf.twin(of: book("Walden", "Someone Else", 36_000), in: [listed("2", "Walden", "Henry David Thoreau", 36_000)]) == nil)
        #expect(Shelf.twin(of: book("Walden Two", "Henry David Thoreau", 36_000), in: [listed("2", "Walden", "Henry David Thoreau", 36_000)]) == nil)
    }
    @Test func aBookNotYetFetchedHasNoTwin() {
        #expect(Shelf.twin(of: book("Walden", "Henry David Thoreau", 0), in: [listed("2", "Walden", "Henry David Thoreau", 36_000)]) == nil)
    }
    @Test func twoOnTheServerThatBothFitAreLeftAlone() {
        let all = [listed("1", "Walden", "Henry David Thoreau", 36_000), listed("2", "Walden", "Henry David Thoreau", 36_010)]
        #expect(Shelf.twin(of: book("Walden", "Henry David Thoreau", 36_000), in: all) == nil)
    }
}

@Suite struct InStepFixTests {
    @Test func aCatalogueAddressIsTakenAsTheMacsAddress() {
        #expect(Connecting.address("http://macbook.local:8085/opds", port: 8085)?.absoluteString == "http://macbook.local:8085")
        #expect(Connecting.address("192.168.1.20:8085/opds/", port: 8085)?.absoluteString == "http://192.168.1.20:8085")
        #expect(Connecting.address("http://macbook.local:8085/opds2", port: 8085)?.absoluteString == "http://macbook.local:8085")
        #expect(Connecting.address("https://books.example.org/abs/opds", port: 8085)?.absoluteString == "https://books.example.org/abs")
        #expect(Connecting.address("https://books.example.org/myopds", port: 8085)?.absoluteString == "https://books.example.org/myopds")
    }

    @Test func finishingHereIsSaidOnce() {
        #expect(Step.finished(mine: true, base: nil, theirs: false, heard: nil) == Finishing(take: false, send: true))
        #expect(Step.finished(mine: true, base: false, theirs: false, heard: false) == Finishing(take: false, send: true))
        // Said already: the server still says no (it goes by the place), and it is not said again.
        #expect(Step.finished(mine: true, base: true, theirs: false, heard: false) == Finishing(take: false, send: false))
        #expect(Step.finished(mine: true, base: true, theirs: nil, heard: nil) == Finishing(take: false, send: false))
    }

    @Test func finishingElsewhereIsTakenWhenItIsNews() {
        #expect(Step.finished(mine: false, base: false, theirs: true, heard: false) == Finishing(take: true, send: false))
        #expect(Step.finished(mine: false, base: nil, theirs: true, heard: nil) == Finishing(take: true, send: false))
        #expect(Step.finished(mine: false, base: false, theirs: false, heard: false) == Finishing(take: false, send: false))
        #expect(Step.finished(mine: false, base: nil, theirs: nil, heard: nil) == Finishing(take: false, send: false))
    }

    @Test func aBookUnfinishedHereStaysUnfinished() {
        // Just unmarked here, the server still saying finished.
        #expect(Step.finished(mine: false, base: true, theirs: true, heard: true) == Finishing(take: false, send: false))
        #expect(Step.finished(mine: false, base: true, theirs: true, heard: nil) == Finishing(take: false, send: false))
        // The round after: still not taken back, the server's "finished" is old news.
        #expect(Step.finished(mine: false, base: false, theirs: true, heard: true) == Finishing(take: false, send: false))
    }
}
