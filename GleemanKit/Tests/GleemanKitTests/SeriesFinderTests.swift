import Foundation
import Testing
@testable import GleemanKit

/// The series of books that were in the library before their tags could be read.
@Suite struct SeriesFinderTests {
    private let root: URL, library: Library
    private let asked = Asked()

    /// The files that were read.
    private actor Asked {
        var urls: [URL] = []
        func note(_ url: URL) { urls.append(url) }
        func clear() { urls = [] }
    }

    init() throws {
        root = try emptyFolder()
        library = try Library(folder: root)
    }

    private static let slough = ["TXXX SERIES": "Slough House", "TXXX SERIES-PART": "2"]

    /// A book as an earlier Gleeman left it: its files are here, and its series was not read.
    private func old(_ title: String, _ tags: [String: String]?, files: Int = 1, series: String? = nil, linked: Bool = false) async throws -> UUID {
        var book = Book(title: title, author: "", narrator: "", series: series, files: (1...files).map { BookFile(name: "0\($0).mp3", duration: 1, fingerprint: "\(title) \($0)") },
                        chapters: [Chapter(title: title, start: 0)], hasCover: false)
        if linked { book.link = BookLink(folder: UUID(), path: "\(title)/01.mp3") }
        try await library.add(book)
        if let tags { for file in book.files { try makeMP3(tags, in: library.folder(for: book.id), name: file.name) } }
        return book.id
    }

    private func find(in library: Library? = nil) async -> Int {
        await SeriesFinder(library: library ?? self.library) { [asked] url in
            await asked.note(url)
            return try await AVBookReader().series(of: url)
        }.run()
    }

    @Test func aBookThatIsHereGetsItsSeriesAndIsReadOnce() async throws {
        let id = try await old("Dead Lions", Self.slough), none = try await old("Emma", ["TALB": "Emma"])
        #expect(await find() == 1)
        #expect(await library.book(id)?.series == "Slough House")
        #expect(await library.book(id)?.seriesNumber == 2)
        #expect(await library.book(none)?.series == nil)
        #expect(await asked.urls.count == 2)

        await asked.clear()
        #expect(await find(in: try Library(folder: root)) == 0)
        #expect(await asked.urls.isEmpty, "not even after the app is opened again")
    }

    @Test func aSeriesThatIsThereStaysAndIsNotAskedFor() async throws {
        let id = try await old("Dead Lions", Self.slough, series: "Jackson Lamb")
        #expect(await find() == 0)
        #expect(await library.book(id)?.series == "Jackson Lamb")
        #expect(await asked.urls.isEmpty)
    }

    @Test func aSeriesThatCameWhileTheFileWasReadStays() async throws {
        let id = try await old("Dead Lions", Self.slough)
        let found = await SeriesFinder(library: library) { [library] _ in
            try await library.update(id) { $0.series = "Jackson Lamb"; $0.seriesNumber = 7 }
            return ("Slough House", 2)
        }.run()
        #expect(found == 0)
        #expect(await library.book(id)?.series == "Jackson Lamb")
        #expect(await library.book(id)?.seriesNumber == 7)
    }

    @Test func onlyTheFirstOfManyFilesIsRead() async throws {
        let id = try await old("Dead Lions", Self.slough, files: 5)
        #expect(await find() == 1)
        #expect(await asked.urls == [library.folder(for: id).appending(path: "01.mp3")])
    }

    /// One whose file is only in its folder, a cloud or a server is left alone, and read once it is here.
    @Test func aBookThatIsAwayIsNotFetched() async throws {
        let id = try await old("Dead Lions", nil, linked: true)
        #expect(await find() == 0)
        #expect(await asked.urls.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: library.folder(for: id).path))

        try makeMP3(Self.slough, in: library.folder(for: id))
        #expect(await find() == 1)
        #expect(await library.book(id)?.series == "Slough House")
    }

    @Test func aBookListedByAServerHasNoFileToRead() async throws {
        var book = Book(title: "Emma", author: "", narrator: "", files: [BookFile(name: "", duration: 0, fingerprint: "emma")], chapters: [Chapter(title: "Emma", start: 0)], hasCover: false)
        book.link = BookLink(folder: UUID(), path: "12")
        try await library.add(book)
        // Its folder can be there already, with only its cover.
        try FileManager.default.createDirectory(at: library.folder(for: book.id), withIntermediateDirectories: true)
        #expect(await find() == 0)
        #expect(await asked.urls.isEmpty)
    }

    @Test func aFileThatCouldNotBeReadIsAskedAgainLater() async throws {
        let id = try await old("Dead Lions", Self.slough)
        let failed = await SeriesFinder(library: library) { _ in throw CocoaError(.fileReadUnknown) }.run()
        #expect(failed == 0)
        #expect(await find() == 1)
        #expect(await library.book(id)?.series == "Slough House")
    }

    /// The library's file is written whole each time, so not once for each book.
    @Test func fiveThousandBooksTakeFewSaves() async throws {
        let books = (0..<5_000).map { n in
            Book(title: "Book \(n)", author: "Author", narrator: "", files: (0..<10).map { BookFile(name: "\($0).mp3", duration: 1, fingerprint: "\(n) \($0)") }, chapters: [Chapter(title: "One", start: 0)], hasCover: false)
        }
        try await library.replace([], with: books)
        for book in books {
            try FileManager.default.createDirectory(at: library.folder(for: book.id), withIntermediateDirectories: true)
            try Data().write(to: library.folder(for: book.id).appending(path: "0.mp3"))
        }
        let before = await library.saves, clock = ContinuousClock.now
        let finder = SeriesFinder(library: library) { [asked] url in
            await asked.note(url)
            return ("A Series", 1)
        }
        #expect(await finder.run() == 5_000)
        #expect(await library.saves - before <= 11)
        #expect(ContinuousClock.now - clock < .seconds(30))
        #expect(await asked.urls.count == 5_000)
        #expect(await finder.run() == 0)
        #expect(await library.saves - before <= 11, "and none when nothing is left to ask")
    }
}
