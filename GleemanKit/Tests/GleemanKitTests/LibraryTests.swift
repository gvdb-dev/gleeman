import Foundation
import Testing
@testable import GleemanKit

func sampleBook(_ title: String = "A Book", fingerprint: String = UUID().uuidString, added: Date = .now, id: UUID = UUID()) -> Book {
    Book(id: id, title: title, author: "An Author", narrator: "", files: [BookFile(name: "book.m4b", duration: 600, fingerprint: fingerprint)],
         chapters: [Chapter(title: title, start: 0)], hasCover: false, added: added)
}

struct LibraryTests {
    @Test func aBookAddedIsThereInANewLibrary() async throws {
        let folder = try emptyFolder(), book = sampleBook()
        try await Library(folder: folder).add(book)
        let again = try Library(folder: folder)
        #expect(await again.books() == [book])
    }

    @Test func aBooksLengthIsItsFilesAddedUp() {
        var book = sampleBook()
        book.files.append(BookFile(name: "two.m4b", duration: 150, fingerprint: "x"))
        #expect(book.duration == 750)
    }

    @Test func latestIsTheOneLastPlayed() async throws {
        let library = try Library(folder: try emptyFolder())
        let older = sampleBook("Older", added: .now.addingTimeInterval(-1000)), newer = sampleBook("Newer")
        try await library.add(older)
        try await library.add(newer)
        #expect(await library.latest()?.id == newer.id)
        try await library.update(older.id) { $0.lastPlayed = .now }
        #expect(await library.latest()?.id == older.id)
    }

    @Test func latestIsNilWithNoBooks() async throws {
        let library = try Library(folder: try emptyFolder())
        #expect(await library.latest() == nil)
    }

    @Test func removingDeletesTheAudioFolder() async throws {
        let library = try Library(folder: try emptyFolder()), book = sampleBook()
        try await library.add(book)
        let folder = library.folder(for: book.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("audio".utf8).write(to: folder.appending(path: "book.m4b"))
        try await library.remove(book.id)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(await library.books().isEmpty)
    }

    @Test func aBookAddedAgainGetsItsOldID() async throws {
        let folder = try emptyFolder(), book = sampleBook(fingerprint: "same")
        let library = try Library(folder: folder)
        try await library.add(book)
        try await library.remove(book.id)
        let again = try Library(folder: folder)
        #expect(await again.id(forFingerprint: "same") == book.id)
        #expect(await library.id(forFingerprint: "another") != book.id)
    }

    @Test func aBrokenLibraryFileIsNotOverwritten() throws {
        let folder = try emptyFolder(), file = folder.appending(path: "library.json")
        try Data("{".utf8).write(to: file)
        #expect(throws: LibraryError.unreadable) { try Library(folder: folder) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "{")
    }

    @Test func updatingABookThatIsNotThereChangesNothing() async throws {
        let library = try Library(folder: try emptyFolder())
        try await library.update(UUID()) { $0.finished = true }
        #expect(await library.books().isEmpty)
    }
}
