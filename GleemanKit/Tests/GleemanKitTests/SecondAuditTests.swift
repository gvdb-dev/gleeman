import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import GleemanKit

/// What the second check of 1.2 found, each as it should be.
@Suite struct SecondAuditTests {
    private func shelfBook(_ id: String, _ title: String = "Emma") -> ShelfBook { ShelfBook(id: id, title: title, author: "", narrator: "", duration: title == "Emma" ? 600 : 600 + Double(title.utf8.reduce(0) { $0 + Int($1) }) * 10) }
    private func write(_ text: String, _ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    // MARK: - A map someone sent

    private func crowd(_ people: Int, links: Int, pairsOfScenes: Int = 1) throws -> MapDoor {
        let things = (0..<people).map { #"{"kind":"person","names":[{"name":"P\#($0)","type":"name","from":10,"said":[10,110]}]}"# }.joined(separator: ",")
        let ties = (0..<links).map { #"{"a":"P\#($0 % people)","b":"P\#(($0 * 7 + 1) % people)","word":"friend of","from":10}"# }.joined(separator: ",")
        let scenes = (0..<pairsOfScenes).map { _ in #"{"from":0,"to":100},{"from":101,"to":200}"# }.joined(separator: ",")
        return try MapDoorTests().door(#"{"format":"book-map","version":1,"book":{"seconds":36000,"files":[{"fingerprint":"one"}]},"made":{"things":[\#(things)],"links":[\#(ties)],"scenes":[\#(scenes)]}}"#)
    }

    /// The whole way the book's page goes, not only the story.
    @Test func aCrowdStaysSmallOnTheMap() throws {
        let base = MapDoorTests(), door = try crowd(800, links: 0, pairsOfScenes: 20)
        let story = try #require(door.story(listened: base.heard(36_000), place: 36_000, words: nil))
        let all = bookMap(story, listened: base.heard(36_000), place: 36_000, edits: CastEdits(), words: nil)
        #expect(all.count == 800)
        #expect(all.reduce(0) { $0 + $1.linked.count } <= Story.mostPairs * 2)
        #expect(all.reduce(0) { $0 + $1.linked.count } <= Story.mostLinked * Story.mostLinked, "all of them are in the same two scenes")
    }

    @Test func manyLinksOfTheListenersStayQuick() throws {
        let base = MapDoorTests(), door = try crowd(400, links: 400)
        let story = try #require(door.story(listened: base.heard(36_000), place: 36_000, words: nil))
        let links = (0..<4_000).map { n in
            let pair = ["P\(n % 400)", "P\((n * 13 + 1 + n / 400) % 400)"].sorted()
            return #"{"id":"link:\#(pair[0])|\#(pair[1])","what":"link","at":1,"value":{"a":"\#(pair[0])","b":"\#(pair[1])","word":"w\#(n)"}}"#
        }
        var edits = CastEdits()
        edits.lay(try JSONDecoder().decode([JSONValue].self, from: Data("[\(links.joined(separator: ","))]".utf8)))
        #expect(edits.ties.count > 1_000)
        let clock = ContinuousClock.now
        let all = castEntries(story, listened: base.heard(36_000), place: 36_000, edits: edits, words: nil, passages: false)
        #expect(ContinuousClock.now - clock < .seconds(10))
        #expect(all.reduce(0) { $0 + $1.linked.count { $0.theirs } } > 1_000, "and they are still there, from both sides")
    }

    /// Their ideas go the same way: each is near everyone who is named around it.
    @Test func manyIdeasInACrowdStayQuick() throws {
        let base = MapDoorTests(), door = try crowd(600, links: 0), ids = (0..<400).map { _ in UUID().uuidString }
        let story = try #require(door.story(listened: base.heard(36_000), place: 36_000, words: nil))
        let ideas = ids.enumerated().flatMap { n, id in [#"{"id":"idea:\#(id)","what":"idea","at":1,"value":{"name":"I\#(n)"}}"#, #"{"id":"moment:\#(id):20.00","what":"moment","at":20,"value":{"idea":"\#(id)","at":20}}"#] }
        let links = (0..<2_000).map { n in
            let pair = ["idea:" + ids[n % 400], "P\(n * 7 % 600)"].sorted()
            return #"{"id":"link:\#(pair[0])|\#(pair[1])","what":"link","at":1,"value":{"a":"\#(pair[0])","b":"\#(pair[1])","word":"w"}}"#
        }
        var edits = CastEdits()
        edits.lay(try JSONDecoder().decode([JSONValue].self, from: Data("[\((ideas + links).joined(separator: ","))]".utf8)))
        #expect(edits.ideas.count == 400 && edits.ties.count > 1_000)
        let clock = ContinuousClock.now
        let all = bookMap(story, listened: base.heard(36_000), place: 36_000, edits: edits, words: nil)
        #expect(ContinuousClock.now - clock < .seconds(10))
        #expect(all.count == 1_000)
        #expect(all.reduce(0) { $0 + $1.linked.count } <= Story.mostPairs * 2 + Story.mostLinked * Story.mostLinked + edits.ties.count * 2)
        #expect(all.reduce(0) { $0 + $1.linked.count { $0.label == "w" } } >= edits.ties.count * 2 - 10, "what was said of them is all there")
    }

    // MARK: - An audio file's own claims

    @Test func anAbsurdLengthIsNoLength() {
        #expect(AVBookReader.length(9.2e18) == 0 && AVBookReader.length(2e9) == 0 && AVBookReader.length(.infinity) == 0 && AVBookReader.length(-5) == 0)
        #expect(AVBookReader.length(147_600.5) == 147_600.5)
    }

    @Test func piecesEndWhereverTheChapterDoes() {
        #expect(ReadAlongOrder.pieces(of: 0...2e9).count <= 200_000)
        #expect(ReadAlongOrder.pieces(of: 0...700) == [0...300, 300...600, 600...700])
        let far = 9.2e18
        #expect(ReadAlongOrder.pieces(of: far...(far + 10_000)).count <= 200_000)
    }

    /// One taken in by a Gleeman that asked no questions.
    @Test func aLengthKeptBeforeIsLookedAtAgain() async throws {
        let folder = try emptyFolder(), id = UUID()
        do {
            let library = try Library(folder: folder)
            try await library.add(Book(id: id, title: "a", author: "", narrator: "", files: [BookFile(name: "a.m4a", duration: 9.2e18, fingerprint: "a")],
                                       chapters: [Chapter(title: "a", start: 0), Chapter(title: "b", start: 9e18)], hasCover: false))
        }
        let library = try Library(folder: folder), book = try #require(await library.book(id))
        #expect(book.duration == 0 && book.chapters.map(\.start) == [0])
        #expect(try await library.remove(id), "and it can be taken out")
    }

    // MARK: - Covers

    private func picture(_ side: Int) throws -> URL {
        let url = try emptyFolder().appending(path: "cover.jpg")
        let context = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        let to = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(to, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(to))
        return url
    }

    @Test func anEnormousCoverIsNotDrawn() throws {
        #expect(CoverPicture.read(try picture(12_000)) == nil)
        let large = try #require(CoverPicture.read(try picture(3_000)))
        #expect(large.width == CoverPicture.side && large.height == CoverPicture.side)
        #expect(CoverPicture.read(try picture(640))?.width == 640, "a small one is not made larger")
        #expect(CoverPicture.read(try emptyFolder().appending(path: "none.jpg")) == nil)
    }

    // MARK: - Books of a server

    private let connection = UUID()
    private func item(_ files: String) throws -> ShelfBook { try Shelf.book(inItem: Data(#"{"id":"7","media":{"metadata":{"title":"x"},"tracks":[\#(files)]}}"#.utf8)) }

    /// Only an audio file is named by the server, and never like anything of Gleeman's own.
    @Test func aServerNamesOnlyAudio() throws {
        let odd = ["/", "listened.json", "heard.json", "cover.jpg", ".mp3", "..", "a/", String(repeating: "x", count: 400) + ".mp3", "text.epub"]
        for name in odd {
            let named = try #require(try item(#"{"contentUrl":"/f","duration":1,"metadata":{"filename":"\#(name)"}}"#).files.first).name
            #expect(named == "1.m4a", "\(name.prefix(20))")
        }
        for name in ["01 One.mp3", "Emma.M4B", "a.flac"] { #expect(try item(#"{"contentUrl":"/f","metadata":{"filename":"\#(name)"}}"#).files.first?.name == name) }
        let twice = try item(["a.mp3", "3 a.mp3", "a.mp3"].map { #"{"contentUrl":"/f","metadata":{"filename":"\#($0)"}}"# }.joined(separator: ",")).files.map(\.name)
        #expect(Set(twice).count == 3, "\(twice)")
    }

    /// Fetched again, as on a new phone: the app may be ended before the files are read.
    @Test func aBookFetchedAgainKeepsItsLength() async throws {
        let theirs = [ShelfFile(name: "1.mp3", path: "/1", duration: 0), ShelfFile(name: "2.mp3", path: "/2", duration: 0)]
        let known = [BookFile(name: "1.mp3", duration: 100, fingerprint: "x"), BookFile(name: "2.mp3", duration: 50, fingerprint: "y")]
        #expect(Shelf.files(theirs, connection: connection, item: "7", known: known).map(\.duration) == [100, 50])
        let first = Shelf.fingerprint(connection: connection, item: "7")
        #expect(Shelf.files(theirs, connection: connection, item: "7", known: []).map(\.fingerprint) == [first, first + "/2"])
        // Other files than before: nothing is known of them, so nothing is claimed.
        #expect(Shelf.files(theirs, connection: connection, item: "7", known: [known[0]]).map(\.duration) == [0, 0])
        #expect(Shelf.files(theirs, connection: connection, item: "7", known: known.reversed()).map(\.duration) == [0, 0])
    }

    @Test func aBookWhoseFilesWereNotReadYetIsNotHere() async throws {
        let library = try Library(folder: try emptyFolder())
        var book = Shelf.book(for: shelfBook("7"), connection: connection, id: UUID())
        book.files = [BookFile(name: "1.mp3", duration: 0, fingerprint: "shelf:a/7")]
        try await library.add(book)
        try write("audio", library.folder(for: book.id).appending(path: "1.mp3"))
        #expect(!library.hasAudio(book))
        book.files[0].duration = 600
        #expect(library.hasAudio(book))
    }

    @Test func aBookOfNoLengthKeepsItsPlaceAndIsNeverOver() {
        var book = Book(title: "a", author: "", narrator: "", files: [BookFile(name: "a", duration: 0, fingerprint: "a")], chapters: [], hasCover: false)
        #expect(book.opening(at: 72_000) == 72_000 && !book.isOver(at: 0.5) && !book.isOver(at: 72_000))
        book.files[0].duration = 100
        #expect(book.opening(at: 100) == 99 && book.opening(at: 5) == 5 && book.isOver(at: 99.5) && !book.isOver(at: 99))
    }

    // MARK: - Disconnecting and connecting

    @Test func disconnectingWhileBooksAreListedLeavesNone() async throws {
        let library = try Library(folder: try emptyFolder()), connection = connection
        let here = Shelf.book(for: shelfBook("here"), connection: connection, id: UUID())
        try await library.add(here)
        try await library.update(here.id) { $0.files = [BookFile(name: "1.mp3", duration: 600, fingerprint: "shelf:h")]; $0.keep = true }
        try write("audio", library.folder(for: here.id).appending(path: "1.mp3"))
        let other = Shelf.book(for: shelfBook("1"), connection: UUID(), id: UUID())
        try await library.add(other)
        let listing = Task { for n in 0..<300 { _ = try? await library.add(Shelf.book(for: shelfBook("\(n)"), connection: connection, id: UUID())) } }
        while await library.books().count < 100 { await Task.yield() }
        try await library.disconnect(connection)
        await listing.value
        let left = await library.books()
        #expect(Set(left.map(\.id)) == [here.id, other.id], "\(left.count)")
        #expect(left.first { $0.id == here.id }.map { $0.link == nil && $0.keep == nil } == true)
    }

    /// On a full phone nothing is let go of by half.
    @Test func disconnectingThatCannotBeSavedChangesNothing() async throws {
        let root = try emptyFolder(), library = try Library(folder: root), book = Shelf.book(for: shelfBook("1"), connection: connection, id: UUID())
        try await library.add(book)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        await #expect(throws: (any Error).self) { try await library.disconnect(connection) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        #expect(await library.books() == [book])
        try await library.add(Shelf.book(for: shelfBook("2"), connection: connection, id: UUID()))
        #expect(await library.books().count == 2, "still connected, so still listed")
    }

    @Test func aMacIsKnownHoweverItsNameIsWritten() {
        let mac = Connection(kind: .voxcarrel, name: "Mac", addresses: [URL(string: "http://192.168.1.4:8111")!, URL(string: "http://Guys-Mac.local:8111")!], user: "")
        let server = Connection(kind: .audiobookshelf, name: "s", addresses: [URL(string: "http://shelf.local:8111")!], user: "")
        func known(_ said: String...) -> UUID? { Connecting.known(mac: said.map { URL(string: $0)! }, in: [server, mac]) }
        #expect(known("http://192.168.1.77:8111", "http://guys-mac.local:8111") == mac.id)
        #expect(known("https://guys-mac.local:8111/") == mac.id)
        #expect(known("http://guys-mac.local:9000") == nil && known("http://shelf.local:8111") == nil)
    }

    /// Every Mac numbers its books from one, so a number says nothing without the title.
    @Test func aServerIsKnownByItsBooks() {
        func book(_ id: String, _ title: String) -> Book { Shelf.book(for: shelfBook(id, title), connection: connection, id: UUID()) }
        let mine = [book("1", "Emma"), book("2", "Persuasion"), book("3", "Sanditon")]
        #expect(Connecting.isSame([shelfBook("1", "Emma"), shelfBook("2", "Persuasion"), shelfBook("3", "Sanditon"), shelfBook("4", "New")], as: mine))
        #expect(!Connecting.isSame([shelfBook("1", "Emma"), shelfBook("2", "Persuasion"), shelfBook("3", "Dracula")], as: mine), "two alike of three is not enough")
        #expect(!Connecting.isSame([shelfBook("1", "Dracula"), shelfBook("2", "Emma"), shelfBook("3", "Persuasion")], as: mine))
        #expect(!Connecting.isSame([], as: mine) && !Connecting.isSame([shelfBook("1", "Emma")], as: []))
    }

    // MARK: - After a restore

    @Test(arguments: [true, false]) func aBookKeptFromAServerTakesItsFileBack(_ recorded: Bool) async throws {
        let library = try Library(folder: try emptyFolder()), url = try emptyFolder().appending(path: "1.mp3")
        try write("audio", url)
        var book = Book(title: "T", author: "", narrator: "", files: [BookFile(name: "1.mp3", duration: 600, fingerprint: "shelf:a/x")], chapters: [Chapter(title: "T", start: 0)], hasCover: false)
        book.speed = 1.5
        try await library.add(book)
        let home = library.folder(for: book.id).appending(path: "1.mp3")
        try write("audio", home)
        if recorded { MapDoor(book, in: library).know() }
        try FileManager.default.removeItem(at: home)
        let importer = Importer(library: library, reader: FakeReader())
        // Known by what was noted of it, whatever the file is called now. Else by its name and its length.
        let file = recorded ? url.deletingLastPathComponent().appending(path: "other.mp3") : url
        if recorded { try FileManager.default.moveItem(at: url, to: file) }
        let back = await importer.giveBack([file], move: false)
        #expect(back.books == [book] && back.left.isEmpty && library.hasAudio(book))
    }

    @Test func aFileOfAnotherLengthIsNotTakenForTheBooks() async throws {
        let library = try Library(folder: try emptyFolder()), url = try emptyFolder().appending(path: "1.mp3")
        try write("audio", url)
        try await library.add(Book(title: "T", author: "", narrator: "", files: [BookFile(name: "1.mp3", duration: 700, fingerprint: "shelf:a/x")], chapters: [], hasCover: false))
        #expect(await Importer(library: library, reader: FakeReader()).giveBack([url], move: false).left == [url])
    }

    // MARK: - The other place

    /// "Listen again": the listener's own last place is not somewhere else they are.
    @Test func myOwnOldPlaceIsNotOfferedBack() {
        let then = Date(timeIntervalSince1970: 1_000), theirs = RemotePlace(seconds: 30_000, at: then, finished: false)
        #expect(Step.held(theirs, mine: 30_000, saved: then + 5, lastSent: 30_000) == nil, "said by this phone")
        #expect(Step.held(theirs, mine: 40_000, saved: then + 5, lastSent: nil) == nil, "older than where they are now")
        #expect(Step.held(theirs, mine: 0, saved: then + 5, lastSent: nil) == theirs, "a book only just begun here")
        #expect(Step.held(theirs, mine: 40_000, saved: then - 5, lastSent: 20_000) == theirs, "newer")
    }

    // MARK: - Small slips

    @Test func lettingABookGoLeavesAPlayForAnother() {
        let a = UUID(), b = UUID()
        var wish = PlayWish()
        func plays(_ id: UUID) -> Bool { wish.taken(id) }
        wish.ask(b, now: .now)
        wish.letGo(a)
        #expect(plays(b))
        wish.ask(a, now: .now)
        wish.letGo(a)
        #expect(!plays(a))
    }

    @Test func copiesOfSeveralBooksAreAllTakenAway() async throws {
        let library = try Library(folder: try emptyFolder()), from = try emptyFolder(), importer = Importer(library: library, reader: FakeReader())
        var urls: [URL] = [], books: [Book] = []
        for n in 1...4 {
            urls.append(from.appending(path: "0\(n).mp3"))
            try write("audio \(n)", urls[n - 1])
            if n < 4 { books.append(try await importer.add(urls[n - 1], move: false)) }
        }
        try FileManager.default.removeItem(at: library.folder(for: books[2].id))
        await importer.clearCopies(urls)
        #expect(urls.map { FileManager.default.fileExists(atPath: $0.path) } == [false, false, true, true], "not of one whose own is missing, nor a new one")
    }
}
