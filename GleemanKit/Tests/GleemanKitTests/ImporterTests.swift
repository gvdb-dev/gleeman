import Foundation
import Testing
@testable import GleemanKit

struct FakeReader: BookReader {
    var found = Found(duration: 600)
    var fails = false
    func read(_ url: URL) async throws -> Found {
        if fails { throw CocoaError(.fileReadCorruptFile) }
        return found
    }
}

private func file(_ text: String = "audio", named name: String = "A Book.m4b") throws -> URL {
    let url = try emptyFolder().appending(path: name)
    try Data(text.utf8).write(to: url)
    return url
}

private func folders(in library: Library) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: library.root.appending(path: "Books").path)
}

struct ImporterTests {
    @Test func theSameBytesHaveTheSameFingerprint() throws {
        #expect(try fingerprint(of: file("same")) == fingerprint(of: file("same", named: "other.m4b")))
    }

    @Test func oneChangedByteChangesIt() throws {
        #expect(try fingerprint(of: file("same")) != fingerprint(of: file("sane")))
    }

    @Test func aChangeInTheMiddleOfALargeFileIsNotSeenButItsSizeIs() throws {
        let folder = try emptyFolder(), a = folder.appending(path: "a"), b = folder.appending(path: "b")
        try Data(count: 3 << 20).write(to: a)
        try Data(count: (3 << 20) + 1).write(to: b)
        #expect(try fingerprint(of: a) != fingerprint(of: b))
    }

    @Test func chaptersAreSortedAndTheFirstStartsAtZero() {
        let chapters = tidy([RawChapter(title: nil, start: 50), RawChapter(title: "Two", start: 10)], duration: 100, bookTitle: "Book")
        #expect(chapters == [Chapter(title: "Two", start: 0), Chapter(title: "Chapter 2", start: 50)])
    }

    @Test func aChapterPastTheEndIsDropped() {
        let chapters = tidy([RawChapter(title: "One", start: 0), RawChapter(title: "Late", start: 100)], duration: 100, bookTitle: "Book")
        #expect(chapters == [Chapter(title: "One", start: 0)])
    }

    @Test func noChaptersGivesOneWithTheBooksTitle() {
        #expect(tidy([], duration: 100, bookTitle: "Book") == [Chapter(title: "Book", start: 0)])
    }

    @Test func aBlankChapterTitleGetsANumber() {
        #expect(tidy([RawChapter(title: "  ", start: 0)], duration: 100, bookTitle: "Book") == [Chapter(title: "Chapter 1", start: 0)])
    }

    @Test func anAddedBookIsCopiedIntoItsFolder() async throws {
        let library = try Library(folder: try emptyFolder()), source = try file()
        let book = try await Importer(library: library, reader: FakeReader()).add(source, move: false)
        #expect(FileManager.default.fileExists(atPath: library.folder(for: book.id).appending(path: "A Book.m4b").path))
        #expect(FileManager.default.fileExists(atPath: source.path))
        #expect(await library.books() == [book])
        #expect(book.duration == 600)
    }

    @Test func aMovedFileIsGoneFromWhereItWas() async throws {
        let library = try Library(folder: try emptyFolder()), source = try file()
        _ = try await Importer(library: library, reader: FakeReader()).add(source, move: true)
        #expect(!FileManager.default.fileExists(atPath: source.path))
    }

    @Test func theSameFileTwiceIsRefused() async throws {
        let library = try Library(folder: try emptyFolder()), importer = Importer(library: library, reader: FakeReader())
        let first = try await importer.add(try file(), move: false)
        await #expect(throws: ImportError.alreadyHere(first.id)) { try await importer.add(try file(named: "copy.m4b"), move: false) }
        #expect(try folders(in: library).count == 1)
    }

    @Test func aProtectedFileIsRefused() async throws {
        let library = try Library(folder: try emptyFolder())
        let importer = Importer(library: library, reader: FakeReader(found: Found(duration: 600, isProtected: true)))
        await #expect(throws: ImportError.protected) { try await importer.add(try file(), move: false) }
        #expect(try folders(in: library).isEmpty)
    }

    @Test func aFileWithNoLengthIsRefused() async throws {
        let library = try Library(folder: try emptyFolder())
        await #expect(throws: ImportError.notAudio) { try await Importer(library: library, reader: FakeReader(found: Found(duration: 0))).add(try file(), move: false) }
    }

    @Test func aFailedImportLeavesNothingBehind() async throws {
        let library = try Library(folder: try emptyFolder()), source = try file()
        await #expect(throws: (any Error).self) { try await Importer(library: library, reader: FakeReader(fails: true)).add(source, move: true) }
        #expect(await library.books().isEmpty)
        #expect(try folders(in: library).isEmpty)
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    @Test func aMissingTitleBecomesTheFileName() async throws {
        let library = try Library(folder: try emptyFolder())
        let book = try await Importer(library: library, reader: FakeReader()).add(try file(), move: false)
        #expect(book.title == "A Book")
        #expect(book.author == "")
        #expect(book.chapters == [Chapter(title: "A Book", start: 0)])
    }

    @Test func whatTheFileSaysIsKept() async throws {
        let library = try Library(folder: try emptyFolder())
        let found = Found(title: "Walden", author: "Thoreau", narrator: "A Reader", chapters: [RawChapter(title: "Economy", start: 0)], duration: 600, cover: Data("jpeg".utf8))
        let book = try await Importer(library: library, reader: FakeReader(found: found)).add(try file(), move: false)
        #expect(book.title == "Walden" && book.author == "Thoreau" && book.narrator == "A Reader")
        #expect(book.hasCover)
        #expect(try Data(contentsOf: library.folder(for: book.id).appending(path: "cover.jpg")) == Data("jpeg".utf8))
    }

    @Test func aSoundSuggestedInTheFileIsKeptAndNotChosen() async throws {
        let library = try Library(folder: try emptyFolder())
        var found = Found(title: "Walden", duration: 600)
        found.sound = Sound(.lessBoom)
        let book = try await Importer(library: library, reader: FakeReader(found: found)).add(try file(), move: false)
        #expect(book.suggested == Sound(.lessBoom) && book.sound == nil)
        #expect(await library.book(book.id)?.suggested == Sound(.lessBoom))
    }

    @Test func aBookAddedAgainAfterRemovalKeepsItsID() async throws {
        let library = try Library(folder: try emptyFolder()), importer = Importer(library: library, reader: FakeReader())
        let first = try await importer.add(try file(), move: false)
        try await library.remove(first.id)
        #expect(try await importer.add(try file(), move: false).id == first.id)
    }

    @Test func aToneIsReadAsThreeSeconds() async throws {
        let found = try await AVBookReader().read(try makeTone(seconds: 3, in: try emptyFolder()))
        #expect(abs(found.duration - 3) < 0.1)
        #expect(!found.isProtected)
    }

    @Test func aFileThatIsNotAudioIsRefusedByTheReader() async throws {
        await #expect(throws: ImportError.notAudio) { try await AVBookReader().read(try file("not audio", named: "notes.m4b")) }
    }
}

/// Reads a real book when GLEEMAN_SAMPLE names one. Prints counts only, never the book's words.
struct RealBookTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GLEEMAN_SAMPLE"] != nil)) func aRealBookIsRead() async throws {
        let url = URL(fileURLWithPath: ProcessInfo.processInfo.environment["GLEEMAN_SAMPLE"]!)
        let found = try await AVBookReader().read(url)
        let chapters = tidy(found.chapters, duration: found.duration, bookTitle: found.title ?? "")
        print("sample: hours \(String(format: "%.1f", found.duration / 3600)), chapters \(chapters.count), title \(found.title != nil), author \(found.author != nil), narrator \(found.narrator != nil), cover bytes \(found.cover?.count ?? 0), protected \(found.isProtected), series \(found.series ?? "none") number \(found.seriesNumber.map(numberWords) ?? "none")")
        #expect(found.duration > 60)
        #expect(chapters.first?.start == 0)
    }
}

struct SlowReader: BookReader {
    func read(_ url: URL) async throws -> Found {
        try await Task.sleep(for: .milliseconds(50))
        return Found(duration: 600)
    }
}

struct TwoAtOnceTests {
    @Test func theSameFileAddedTwiceAtOnceIsOneBook() async throws {
        let library = try Library(folder: try emptyFolder()), importer = Importer(library: library, reader: SlowReader())
        let folder = try emptyFolder(), first = folder.appending(path: "a.m4b"), second = folder.appending(path: "b.m4b")
        try Data("audio".utf8).write(to: first)
        try Data("audio".utf8).write(to: second)
        async let one = try? importer.add(first, move: false)
        async let two = try? importer.add(second, move: false)
        let added = await [one, two].compactMap { $0 }
        #expect(added.count == 1)
        #expect(await library.books().count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: library.root.appending(path: "Books").path).count == 1)
    }
}
