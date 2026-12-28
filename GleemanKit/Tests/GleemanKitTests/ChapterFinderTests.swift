import Foundation
import Testing
@testable import GleemanKit

/// The chapters of books that were in the library before all of them could be read.
@Suite struct ChapterFinderTests {
    private let root: URL, library: Library
    private let asked = Asked()
    private let names = ["Opening", "One", "Two", "Three"]

    private actor Asked {
        var urls: [URL] = []
        func note(_ url: URL) { urls.append(url) }
        func clear() { urls = [] }
    }

    init() throws {
        root = try emptyFolder()
        library = try Library(folder: root)
    }

    private func finder(_ library: Library? = nil) -> ChapterFinder {
        ChapterFinder(library: library ?? self.library) { [asked] url in
            await asked.note(url)
            return try await AVBookReader().chapters(of: url)
        }
    }

    /// A book as an earlier Gleeman left it: one chapter for each file. Files are eight seconds long.
    private func old(_ title: String, files: Int = 1, chapters: [Chapter]? = nil, _ change: (inout Book) -> Void = { _ in }) async throws -> Book {
        var book = Book(title: title, author: "", narrator: "", files: (1...files).map { BookFile(name: "0\($0).mp3", duration: 8, fingerprint: "\(title) \($0)") },
                        chapters: chapters ?? (0..<files).map { Chapter(title: files == 1 ? title : "Part \($0 + 1)", start: Double($0) * 8) }, hasCover: false)
        change(&book)
        try await library.add(book)
        return book
    }

    private func give(_ book: Book, _ names: [String], file: Int = 0) throws { try makeChapteredMP3(names, in: library.folder(for: book.id), name: book.files[file].name) }

    @Test func aBookThatIsHereGetsItsChaptersOnce() async throws {
        let emma = try await old("Emma") { ($0.speed, $0.series, $0.lastPlayed) = (1.5, "Austen", .now) }, walden = try await old("Walden")
        try give(emma, names)
        try makeMP3(["TALB": "Walden"], in: library.folder(for: walden.id))
        #expect(await finder().run() == [emma.id])
        var expected = emma
        expected.chapters = names.enumerated().map { Chapter(title: $1, start: Double($0) * 2) }
        #expect(await library.book(emma.id) == expected, "nothing else of it changes")
        #expect(await library.book(walden.id) == walden)
        #expect(await asked.urls.count == 2)

        await asked.clear()
        #expect(await finder(try Library(folder: root)).run().isEmpty)
        #expect(await asked.urls.isEmpty, "not even after the app is opened again")
    }

    @Test func onlyTheFilesThatMissTheirsAreRead() async throws {
        let book = try await old("Emma", files: 3, chapters: [Chapter(title: "1a", start: 0), Chapter(title: "1b", start: 4), Chapter(title: "Part 2", start: 8), Chapter(title: "Part 3", start: 16)])
        for file in 0..<2 { try give(book, ["\(file)x", "\(file)y"], file: file) }
        try makeMP3([:], in: library.folder(for: book.id), name: "03.mp3")
        #expect(await finder().run() == [book.id])
        #expect(await library.book(book.id)?.chapters == [Chapter(title: "1a", start: 0), Chapter(title: "1b", start: 4), Chapter(title: "1x", start: 8), Chapter(title: "1y", start: 10), Chapter(title: "Part 3", start: 16)])
        #expect(await asked.urls.map(\.lastPathComponent) == ["02.mp3", "03.mp3"])
    }

    /// One whose files are only in a folder, a cloud or on a server is left alone, also when only some of them are here.
    @Test func aBookThatIsAwayIsNotFetched() async throws {
        let book = try await old("Emma", files: 2) { $0.link = BookLink(folder: UUID(), path: "Emma/01.mp3") }
        #expect(await finder().run().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: library.folder(for: book.id).path))
        try give(book, names)
        #expect(await finder().run().isEmpty)
        #expect(await asked.urls.isEmpty)
        try give(book, names, file: 1)
        #expect(await finder().run() == [book.id])
        #expect(await library.book(book.id)?.chapters.count == 8)
    }

    @Test func theSampleKeepsItsOne() async throws {
        let book = try await old("Walden") { $0.sample = true }
        try give(book, names)
        #expect(await finder().run().isEmpty)
        #expect(await library.book(book.id)?.chapters.count == 1)
    }

    @Test func aFileThatCouldNotBeReadIsAskedAgainLater() async throws {
        let book = try await old("Emma")
        try give(book, names)
        #expect(await ChapterFinder(library: library) { _ in throw CocoaError(.fileReadUnknown) }.run().isEmpty)
        #expect(await finder().run() == [book.id])
    }

    /// The open book is the player's own copy, so it is not changed under it.
    @Test func aBusyBookWaits() async throws {
        let book = try await old("Emma")
        try give(book, names)
        #expect(await finder().run { $0.contains(book.id) ? [book.id] : [] }.isEmpty)
        #expect(await library.book(book.id)?.chapters.count == 1)
        #expect(await finder().run() == [book.id])
    }

    /// A book about to be opened is done first, on its own.
    @Test func oneBookAtOnce() async throws {
        let book = try await old("Emma")
        try give(book, names)
        #expect(await finder().fill(book).chapters.count == 4)
        await asked.clear()
        let saves = await library.saves
        #expect(await finder().fill(book).chapters.count == 4, "also when the copy given is an old one")
        #expect(await asked.urls.isEmpty)
        #expect(await library.saves == saves)
    }

    @Test func chaptersThatChangedWhileTheFileWasReadStay() async throws {
        let book = try await old("Emma")
        try give(book, names)
        let changed = await ChapterFinder(library: library) { [library] (url: URL) in
            try await library.update(book.id) { $0.chapters = [Chapter(title: "Mine", start: 0), Chapter(title: "Too", start: 3)] }
            return try await AVBookReader().chapters(of: url)
        }.run()
        #expect(changed.isEmpty)
        #expect(await library.book(book.id)?.chapters.map(\.title) == ["Mine", "Too"])
    }

    /// Books joined by the listener are asked again: one part may have been asked, and the others not.
    @Test func aJoinedBookIsAskedAgain() async throws {
        let one = try await old("One"), two = try await old("Two")
        try makeMP3([:], in: library.folder(for: one.id))
        _ = await finder().fill(one)
        var joined = one
        joined.files = [one.files[0], BookFile(name: "02.mp3", duration: 8, fingerprint: "Two 1")]
        joined.chapters = [Chapter(title: "One", start: 0), Chapter(title: "Two", start: 8)]
        try await library.replace([one.id, two.id], with: [joined])
        try give(joined, names, file: 1)
        #expect(await finder().run() == [one.id])
        #expect(await library.book(one.id)?.chapters.map(\.start) == [0, 8, 10, 12, 14])
    }

    // MARK: - What is kept by the number of a chapter

    private let words = (0..<16).map { TimedWord(text: "w\($0)", start: Double($0), end: Double($0) + 0.5) }

    /// The words made are not made again, and none is said to be made that is not.
    @Test func theWordsMadeStayMade() async throws {
        let book = try await old("Emma", files: 2)
        for file in 0..<2 { try give(book, names, file: file) }
        let url = library.folder(for: book.id).appending(path: HeardWords.fileName)
        var heard = HeardWords(words: words.filter { $0.start >= 8 }, done: [1])
        (heard.asked, heard.from) = (true, "Mac")
        try heard.write(to: url)
        _ = await finder().run()
        let now = try #require(await library.book(book.id)), kept = try #require(HeardWords.read(url))
        #expect(kept.done == [4, 5, 6, 7])
        #expect(kept.made(chapters: now.chapters, duration: now.duration) == [8...16])
        #expect(kept.words == heard.words && kept.asked == true && kept.from == "Mac")
    }

    @Test func theChaptersLinedUpStayLinedUp() async throws {
        let book = try await old("Emma", files: 2), library = library
        for file in 0..<2 { try give(book, names, file: file) }
        let store = ReadAlongStore { library.folder(for: $0) }
        let map = TextMap(exact: words.filter { $0.start >= 8 })
        try await store.keep(map, chapter: 1, of: book.id)
        _ = await finder().run()
        await store.reread(book.id)
        #expect(await store.chaptersDone(book.id) == [4, 5, 6, 7])
        #expect(await store.map(book.id) == map)
    }

    /// A linked book whose audio was let go of, and is fetched again.
    @Test func fetchedAgainItsWordsStayMade() async throws {
        let book = try await old("Emma") { $0.link = BookLink(folder: UUID(), path: "Emma/01.mp3") }
        try give(book, names)
        let url = library.folder(for: book.id).appending(path: HeardWords.fileName)
        try HeardWords(words: words.filter { $0.start < 8 }, done: [0]).write(to: url)
        let filled = try await Importer(library: library, reader: AVBookReader()).fill(book.id, size: 1, modified: nil)
        #expect(filled.chapters.count == 4)
        #expect(HeardWords.read(url)?.done == [0, 1, 2, 3])
    }

    /// A book taken away before its chapters could be read, and added again.
    @Test func addedAgainItsWordsStayMade() async throws {
        let file = try makeChapteredMP3(names, in: emptyFolder()), importer = Importer(library: library, reader: AVBookReader())
        let book = try await importer.add(file, move: false)
        try await library.update(book.id) { $0.chapters = [Chapter(title: "Emma", start: 0)] }
        try HeardWords(words: words.filter { $0.start < 8 }, done: [0]).write(to: library.folder(for: book.id).appending(path: HeardWords.fileName))
        _ = try await MarkStore(folder: root).press(book: book.id, place: 5, at: .now)
        try await library.remove(book.id)
        let again = try await importer.add(file, move: false)
        #expect(again.id == book.id)
        #expect(await library.book(book.id)?.chapters.count == 4)
        #expect(HeardWords.read(library.folder(for: book.id).appending(path: HeardWords.fileName))?.done == [0, 1, 2, 3])
    }

    /// The library's file is written whole each time, so not once for each book.
    @Test func fiveThousandBooksTakeFewSaves() async throws {
        let books = (0..<5_000).map { n in
            Book(title: "Book \(n)", author: "Author", narrator: "", files: (0..<10).map { BookFile(name: "\($0).mp3", duration: 8, fingerprint: "\(n) \($0)") },
                 chapters: (0..<10).map { Chapter(title: "Part \($0)", start: Double($0) * 8) }, hasCover: false)
        }
        try await library.replace([], with: books)
        for book in books.prefix(2_000) {
            try FileManager.default.createDirectory(at: library.folder(for: book.id), withIntermediateDirectories: true)
            for file in book.files { try Data().write(to: library.folder(for: book.id).appending(path: file.name)) }
        }
        let before = await library.saves, clock = ContinuousClock.now
        let finder = ChapterFinder(library: library) { _ in [RawChapter(title: "a", start: 0), RawChapter(title: "b", start: 4)] }
        #expect(await finder.run().count == 2_000)
        #expect(await library.saves - before <= 5)
        #expect(await finder.run().isEmpty)
        #expect(await library.saves - before <= 5, "and none when nothing is left to ask")
        #expect(ContinuousClock.now - clock < .seconds(30))
        #expect(await library.books().count { $0.chapters.count == 20 } == 2_000)
    }
}
