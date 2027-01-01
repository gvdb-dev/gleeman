import Foundation
import Testing
@testable import GleemanKit

private let shelf = LinkedFolder(name: "Audiobooks", bookmark: Data([1]))

private func linked(_ path: String = "A Book.m4b", keep: Bool? = nil, finished: Bool = false) -> Book {
    var book = Linking.book(for: [FoundFile(path: path, size: 100, modified: nil)], in: shelf, id: UUID())
    book.keep = keep
    book.finished = finished
    return book
}

private func wants(_ book: Book, started: Bool = true, open: Bool = false, keepsStarted: Bool = true, freesFinished: Bool = true) -> Bool {
    Keeping.wants(book, started: started, open: open, keepsStarted: keepsStarted, freesFinished: freesFinished)
}

struct KeepingTests {
    @Test func anAddedBookIsAlwaysOnThePhone() {
        #expect(wants(sampleBook(), started: false, keepsStarted: false))
    }

    @Test func aLinkedBookNotStartedIsNotKept() {
        #expect(!wants(linked(), started: false))
    }

    @Test func aStartedLinkedBookIsKept() {
        #expect(wants(linked()))
    }

    @Test func aFinishedOneIsFreed() {
        #expect(!wants(linked(finished: true)))
    }

    @Test func aFinishedOneStaysWhenFreeingIsSwitchedOff() {
        #expect(wants(linked(finished: true), freesFinished: false))
    }

    @Test func aStartedOneIsNotKeptWhenKeepingIsSwitchedOff() {
        #expect(!wants(linked(), keepsStarted: false))
    }

    @Test func theOpenBookAlwaysHasItsCopy() {
        #expect(wants(linked(keep: false, finished: true), open: true, keepsStarted: false))
    }

    @Test func aBookTheListenerKeepsStaysWhenFinishedOrNotStarted() {
        #expect(wants(linked(keep: true, finished: true)))
        #expect(wants(linked(keep: true), started: false, keepsStarted: false))
    }

    @Test func aBookTheListenerFreedIsNotKeptAgainByItself() {
        #expect(!wants(linked(keep: false)))
    }
}

struct LinkingTests {
    @Test func aPlaceholderGivesTheRealName() {
        #expect(Linking.realName(".A Book.m4b.icloud") == "A Book.m4b")
        #expect(Linking.realName("A Book.m4b") == "A Book.m4b")
        #expect(Linking.realName(".hidden") == ".hidden")
    }

    @Test func onlyAudiobookFilesAreBooks() {
        #expect(Linking.isBook("A Book.M4B") && Linking.isBook("a.mp3") && Linking.isBook("a.m4a"))
        #expect(!Linking.isBook("cover.jpg") && !Linking.isBook(".DS_Store") && !Linking.isBook("notes.txt") && !Linking.isBook("._A Book.m4b"))
    }

    @Test func aLinkedBookStartsWithItsFileNameAndNoLength() {
        let id = UUID(), book = Linking.book(for: [FoundFile(path: "Dumas/The Count.m4b", size: 100, modified: nil)], in: shelf, id: id)
        #expect(book.id == id && book.title == "The Count" && book.author == "")
        #expect(book.chapters == [Chapter(title: "The Count", start: 0)])
        #expect(book.files == [BookFile(name: "The Count.m4b", duration: 0, fingerprint: "link:Audiobooks/Dumas/The Count.m4b", path: "Dumas/The Count.m4b")])
        #expect(book.link == BookLink(folder: shelf.id, path: "Dumas/The Count.m4b"))
        #expect(book.isWaiting && !book.hasCover && book.keep == nil)
    }

    @Test func aBookAddedAsAFileIsNotWaiting() {
        #expect(!sampleBook().isWaiting && sampleBook().link == nil)
    }

    @Test func newFilesAreThoseNoBookOfThisFolderHas() {
        let other = LinkedFolder(name: "Other", bookmark: Data())
        var elsewhere = linked("B.m4b")
        elsewhere.link?.folder = other.id
        let found = [FoundFile(path: "A Book.m4b", size: 1, modified: nil), FoundFile(path: "B.m4b", size: 1, modified: nil)]
        #expect(Linking.new(found, in: shelf, books: [linked("A Book.m4b"), elsewhere, sampleBook()], hidden: []).map(\.path) == ["B.m4b"])
    }

    @Test func aChangedFileIsSeenByItsSizeOrDate() {
        let then = Date(timeIntervalSince1970: 1000)
        var book = linked()
        #expect(!Linking.changed(book, found: [FoundFile(path: "A Book.m4b", size: 999, modified: .now)]), "never copied, so nothing to refresh")
        book.link?.size = 100
        book.link?.modified = then
        #expect(!Linking.changed(book, found: [FoundFile(path: "A Book.m4b", size: 100, modified: then)]))
        #expect(Linking.changed(book, found: [FoundFile(path: "A Book.m4b", size: 101, modified: then)]))
        #expect(Linking.changed(book, found: [FoundFile(path: "A Book.m4b", size: 100, modified: then.addingTimeInterval(60))]))
        #expect(!Linking.changed(book, found: [FoundFile(path: "A Book.m4b", size: 100, modified: then.addingTimeInterval(-60))]), "an older date is not a newer file")
        #expect(!Linking.changed(book, found: [FoundFile(path: "A Book.m4b", size: 100, modified: then.addingTimeInterval(0.4))]), "dates can be rounded")
    }
}

struct LinkedLibraryTests {
    @Test func aLibraryFileFromBeforeLinkedFoldersStillReads() async throws {
        let folder = try emptyFolder()
        try Data(#"{"books":[],"removed":{}}"#.utf8).write(to: folder.appending(path: "library.json"))
        let library = try Library(folder: folder)
        #expect(await library.folders().isEmpty)
    }

    @Test func aLinkedFolderIsRemembered() async throws {
        let folder = try emptyFolder()
        try await Library(folder: folder).link(shelf)
        let again = try Library(folder: folder)
        #expect(await again.folders() == [shelf])
    }

    @Test func unlinkingAFolderRemovesItsBooksOnlyAndTheyKeepTheirIDs() async throws {
        let library = try Library(folder: try emptyFolder()), book = linked(), own = sampleBook()
        try await library.link(shelf)
        try await library.add(book)
        try await library.add(own)
        try await library.unlink(shelf.id)
        #expect(await library.folders().isEmpty)
        #expect(await library.books() == [own])
        #expect(await library.id(forFingerprint: book.files[0].fingerprint) == book.id)
    }

    @Test func aRemovedLinkedBookIsNotListedAgainUntilItsFolderIsLinkedAgain() async throws {
        let library = try Library(folder: try emptyFolder()), book = linked(), found = [FoundFile(path: "A Book.m4b", size: 1, modified: nil)]
        try await library.link(shelf)
        try await library.add(book)
        try await library.remove(book.id)
        #expect(Linking.new(found, in: shelf, books: await library.books(), hidden: await library.hidden()).isEmpty)
        try await library.unlink(shelf.id)
        try await library.link(LinkedFolder(name: "Audiobooks", bookmark: Data()))
        #expect(await library.hidden().isEmpty)
        #expect(await library.id(forFingerprint: book.files[0].fingerprint) == book.id)
    }

    @Test func removingABookAddedAsAFileHidesNothing() async throws {
        let library = try Library(folder: try emptyFolder()), own = sampleBook()
        try await library.add(own)
        try await library.remove(own.id)
        #expect(await library.hidden().isEmpty)
    }

    @Test func freeingACopyKeepsTheCoverAndTheBook() async throws {
        let library = try Library(folder: try emptyFolder())
        var book = linked()
        book.files[0].duration = 60
        let home = library.folder(for: book.id)
        try await library.add(book)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data("audio".utf8).write(to: home.appending(path: "A Book.m4b"))
        try Data("cover".utf8).write(to: home.appending(path: "cover.jpg"))
        #expect(library.hasAudio(book))
        library.free(book)
        #expect(!library.hasAudio(book))
        #expect(FileManager.default.fileExists(atPath: home.appending(path: "cover.jpg").path))
        #expect(await library.book(book.id) == book)
    }
}

struct FetchedBookTests {
    private func fetched(_ found: Found) async throws -> (Library, Book, Result<Book, Error>) {
        let library = try Library(folder: try emptyFolder()), book = linked(), home = library.folder(for: book.id)
        try await library.add(book)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data("audio".utf8).write(to: home.appending(path: "A Book.m4b"))
        let importer = Importer(library: library, reader: FakeReader(found: found))
        do { return (library, book, .success(try await importer.fill(book.id, size: 5, modified: Date(timeIntervalSince1970: 9)))) } catch { return (library, book, .failure(error)) }
    }

    @Test func pausesFoundInAnEarlierFileAreNotUsedForTheNewOne() async throws {
        let library = try Library(folder: try emptyFolder()), book = linked(), home = library.folder(for: book.id)
        try await library.add(book)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data("audio".utf8).write(to: home.appending(path: "A Book.m4b"))
        try PauseCuts(files: book.files, cuts: [100...104]).write(home)
        #expect(PauseCuts.read(home, files: book.files) != nil)
        let filled = try await Importer(library: library, reader: FakeReader(found: Found(title: "Walden", duration: 600))).fill(book.id, size: 6, modified: Date(timeIntervalSince1970: 9))
        #expect(PauseCuts.read(home, files: filled.files) == nil)
    }

    @Test func pausesAreKeptWhenTheSameFileIsFetchedAgain() async throws {
        let library = try Library(folder: try emptyFolder()), book = linked(), home = library.folder(for: book.id), day = Date(timeIntervalSince1970: 9)
        try await library.add(book)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data("audio".utf8).write(to: home.appending(path: "A Book.m4b"))
        let importer = Importer(library: library, reader: FakeReader(found: Found(title: "Walden", duration: 600)))
        let first = try await importer.fill(book.id, size: 5, modified: day)
        try PauseCuts(files: first.files, cuts: [100...104]).write(home)
        #expect(PauseCuts.read(home, files: try await importer.fill(book.id, size: 5, modified: day).files) != nil)
        #expect(PauseCuts.read(home, files: try await importer.fill(book.id, size: 6, modified: day).files) == nil)
    }

    @Test func aFetchedBookTakesItsDetailsFromTheFile() async throws {
        let found = Found(title: "Walden", author: "Thoreau", narrator: "A Reader", chapters: [RawChapter(title: "One", start: 0), RawChapter(title: "Two", start: 300)], duration: 600, cover: Data("jpg".utf8))
        let (library, before, result) = try await fetched(found)
        let book = try result.get()
        #expect(book.id == before.id && book.title == "Walden" && book.author == "Thoreau" && book.narrator == "A Reader")
        #expect(book.duration == 600 && book.chapters.count == 2 && book.hasCover && !book.isWaiting)
        #expect(book.files[0].fingerprint == before.files[0].fingerprint && book.added == before.added)
        #expect(book.link == BookLink(folder: shelf.id, path: "A Book.m4b", size: 5, modified: Date(timeIntervalSince1970: 9)))
        #expect(await library.book(book.id) == book)
        #expect(FileManager.default.fileExists(atPath: library.folder(for: book.id).appending(path: "cover.jpg").path))
    }

    @Test func aFileWithNoTitleKeepsItsFileName() async throws {
        let (_, _, result) = try await fetched(Found(duration: 600))
        #expect(try result.get().title == "A Book")
    }

    @Test func aProtectedFileIsRefusedAndItsCopyFreed() async throws {
        let (library, book, result) = try await fetched(Found(duration: 600, isProtected: true))
        #expect(throws: ImportError.protected) { try result.get() }
        #expect(!library.hasAudio(book))
        #expect(await library.book(book.id)?.isWaiting == true)
    }

    @Test func aFileThatIsNotAudioIsRefused() async throws {
        let (library, book, result) = try await fetched(Found(duration: 0))
        #expect(throws: ImportError.notAudio) { try result.get() }
        #expect(!library.hasAudio(book))
    }
}

/// Listing a folder and asking for many books at once, at the size of a large library.
struct ListingTests {
    private let library: Library
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    init() throws { library = try Library(folder: root) }

    /// The library's file is written whole each time, so not once for each book.
    @Test func aFolderOfFiveThousandBooksTakesOneSave() async throws {
        try await library.link(shelf)
        let found = (0..<5_000).map { FoundFile(path: $0 < 2_500 ? "Author \($0)/Book.m4b" : "Emma \(String(repeating: "x", count: $0 % 50)) by \($0).m4b", size: 1, modified: nil) }
        let groups = Linking.groups(found), before = await library.saves, clock = ContinuousClock.now
        #expect(try await library.list(groups, in: shelf) == groups.count)
        #expect(await library.saves == before + 1)
        #expect(try await library.list(groups, in: shelf) == 0, "listed again, there is nothing new")
        #expect(await library.saves == before + 1)
        let ids = await library.books().map(\.id)
        #expect(Set(ids).count == groups.count)
        try await library.update(ids) { $0.keep = true }
        #expect(await library.saves == before + 2)
        #expect(await library.books().allSatisfy { $0.keep == true })
        #expect(ContinuousClock.now - clock < .seconds(20))
    }

    /// Two files that were one removed book come back as two books, not as one that takes the other's place.
    @Test func partsOfARemovedBookAreNotGivenOneIdentity() async throws {
        try await library.link(shelf)
        let one = [FoundFile(path: "A 1.mp3", size: 1, modified: nil), FoundFile(path: "A 2.mp3", size: 1, modified: nil)]
        _ = try await library.list([one], in: shelf)
        try await library.unlink(shelf.id)
        let again = LinkedFolder(name: "Audiobooks", bookmark: Data([2]))
        try await library.link(again)
        #expect(try await library.list(one.map { [$0] }, in: again) == 2)
        #expect(await Set(library.books().map(\.id)).count == 2)
    }

    /// "Stop linking" pressed while the folder was still being looked through: its books came back, with nowhere to be fetched from.
    @Test func aFolderNoLongerLinkedListsNothing() async throws {
        try await library.link(shelf)
        try await library.unlink(shelf.id)
        await #expect(throws: CancellationError.self) { try await library.list([[FoundFile(path: "A.m4b", size: 1, modified: nil)]], in: shelf) }
        #expect(await library.books().isEmpty)
    }

    @Test func aFolderFoundAnewKeepsItsBooks() async throws {
        try await library.link(shelf)
        _ = try await library.list([[FoundFile(path: "A.m4b", size: 1, modified: nil)]], in: shelf)
        try await library.renew(shelf.id, bookmark: Data([9]))
        #expect(await library.folders().map(\.bookmark) == [Data([9])])
        #expect(await library.books().count == 1)
    }
}
