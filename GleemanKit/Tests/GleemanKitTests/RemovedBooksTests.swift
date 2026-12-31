import Foundation
import Testing
@testable import GleemanKit

/// What is kept of a book that is removed, and how it joins up again. Made-up names only.
struct RemovedBooksTests {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    func book(_ name: String = "a", id: UUID = UUID()) -> Book {
        var b = Book(id: id, title: "Tide Tables", author: "R. Moor", narrator: "", files: [BookFile(name: "\(name).m4b", duration: 4000, fingerprint: name)],
                     chapters: [Chapter(title: "Chapter 1", start: 0), Chapter(title: "Chapter 2", start: 2000)], hasCover: true)
        b.speed = 1.5
        return b
    }
    func person() -> Person { Person(id: 1, name: "Anna", spellings: ["Anna": 2], mentions: [5, 900], narrator: false, narrated: [], mentionSpellings: ["Anna", "Anna"]) }

    /// A book on the phone, heard to 2,500 s.
    func add(_ library: Library, _ book: Book, kind: CastShown = .on) async throws {
        try await library.add(book)
        let folder = library.folder(for: book.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for f in book.files { try Data("audio".utf8).write(to: folder.appending(path: f.name)) }
        try Data("cover".utf8).write(to: folder.appending(path: "cover.jpg"))
        var l = Listened(); l.firstOpen(at: 0); l.add(from: 0, to: 2500)
        try l.write(to: folder.appending(path: Listened.fileName))
        try HeardWords(words: [TimedWord(text: "Anna", start: 5, end: 6)], done: [0]).write(to: folder.appending(path: HeardWords.fileName))
        try Story(people: [person()], scenes: [], links: [], kind: kind, madeFrom: 1, music: false).write(to: folder.appending(path: Story.fileName))
        try await PlaceStore(folder: root).save(Place(seconds: 2500), for: book.id)
    }

    @Test func aRemovedBookIsKeptAndComesBack() async throws {
        let library = try Library(folder: root), book = book(), folder = library.folder(for: book.id)
        try await add(library, book)
        _ = try await MarkStore(folder: root).press(book: book.id, place: 100, at: .now)
        var e = CastEdits(); e.setNote("Kind", for: person())
        try e.write(to: library.map(for: book.id))
        let before = (Listened.read(folder.appending(path: Listened.fileName)), HeardWords.read(folder.appending(path: HeardWords.fileName)), Story.read(folder.appending(path: Story.fileName)))
        let seen = [CastEntry(person: person(), count: 1, first: 5, last: 5, often: [], passages: [], spellings: [])]
        _ = await MapPlaces().opened(with: seen, now: .now.addingTimeInterval(-86400), folder: folder)
        try await library.remove(book.id)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        let gone = try #require(await library.removedBooks().first)
        #expect(gone.words() == "Book map \u{00B7} 1 mark \u{00B7} up to Chapter 2" && gone.book.title == "Tide Tables")

        // Its map opens without the audio.
        let home = library.home(for: book.id)
        let words = HeardWords.recent(home.appending(path: HeardWords.fileName))?.words
        #expect(words?.count == 1)
        #expect(MapDoor(gone.book, in: library).story(listened: try #require(before.0), place: 2500, words: words)?.people.map(\.name) == ["Anna"])

        // The same file again, as the importer adds it.
        let id = await library.id(forFingerprint: "a")
        #expect(id == book.id)
        var fresh = self.book(id: id); fresh.speed = nil
        try await library.add(fresh)
        #expect(await library.removedBooks().isEmpty)
        #expect(await library.book(id)?.speed == 1.5)
        #expect(Listened.read(folder.appending(path: Listened.fileName)) == before.0)
        #expect(HeardWords.read(folder.appending(path: HeardWords.fileName)) == before.1)
        #expect(Story.read(folder.appending(path: Story.fileName)) == before.2)
        #expect(CastEdits.read(library.map(for: id)).notes == ["Anna": "Kind"])
        #expect(library.home(for: id) == folder)
        // Who is new on its map is still counted from when it was last open.
        #expect(await MapPlaces().opened(with: seen, folder: folder)?.known == ["Anna"])
    }

    @Test func aBookWithNothingKeptLeavesNothing() async throws {
        let library = try Library(folder: root), book = book()
        try await add(library, book, kind: .off)
        try await library.remove(book.id)
        #expect(await library.removedBooks().isEmpty)
    }

    @Test func marksAloneAreEnough() async throws {
        let library = try Library(folder: root), book = book()
        try await add(library, book, kind: .off)
        _ = try await MarkStore(folder: root).press(book: book.id, place: 100, at: .now)
        try await library.remove(book.id)
        #expect(await library.removedBooks().first?.words() == "1 mark \u{00B7} up to Chapter 2")
    }

    @Test func theSampleIsNotKept() async throws {
        let library = try Library(folder: root)
        var book = book(); book.sample = true
        try await add(library, book)
        try await library.remove(book.id)
        #expect(await library.removedBooks().isEmpty)
    }

    @Test func aFoldersBooksAreKeptWhenItIsUnlinked() async throws {
        let library = try Library(folder: root), folder = LinkedFolder(name: "Books", bookmark: Data())
        try await library.link(folder)
        var book = book("link:Books/a")
        book.link = BookLink(folder: folder.id, path: "a")
        book.files[0].name = "a.m4b"
        try await add(library, book)
        try await library.unlink(folder.id)
        #expect(await library.removedBooks().map(\.id) == [book.id])
        // Linked again it is only listed, with no file read yet: what was known of it comes back.
        var listed = Linking.book(for: [FoundFile(path: "a", size: 9, modified: nil)], in: folder, id: book.id)
        listed.files[0].fingerprint = "link:Books/a"
        try await library.add(listed)
        let back = try #require(await library.book(book.id))
        #expect(back.title == "Tide Tables" && back.chapters.count == 2 && back.duration == 4000 && back.link?.folder == folder.id)
    }

    @Test func otherFilesUnderTheSameBookTakeNothing() async throws {
        let library = try Library(folder: root)
        var two = book()
        two.files.append(BookFile(name: "b.m4b", duration: 100, fingerprint: "b"))
        try await add(library, two)
        try await library.remove(two.id)
        try await library.add(book(id: two.id))
        #expect(Listened.read(library.folder(for: two.id).appending(path: Listened.fileName)) == nil)
        // It is in the library, so it is not listed as removed.
        #expect(await library.removedBooks().isEmpty)
    }

    @Test func joiningAndSplittingKeepNoRemovedBook() async throws {
        let library = try Library(folder: root), a = book("a"), b = book("b")
        try await add(library, a); try await add(library, b)
        try await library.replace([a.id, b.id], with: [Joining.join([a, b], id: a.id)])
        #expect(await library.removedBooks().isEmpty)
    }

    @Test func forgottenItIsGoneForGood() async throws {
        let library = try Library(folder: root), book = book(), marks = MarkStore(folder: root)
        try await add(library, book)
        _ = try await marks.press(book: book.id, place: 100, at: .now)
        try await PlayLogStore(folder: root).save(PlayLog(), for: book.id)
        try await library.remove(book.id)
        try await library.forget(book.id)
        try await marks.forget(book.id)
        #expect(await library.removedBooks().isEmpty)
        let left = FileManager.default.enumerator(atPath: root.path)?.allObjects.compactMap { $0 as? String }.filter { $0.contains(book.id.uuidString) }
        #expect(left == [])
        #expect(await library.id(forFingerprint: "a") != book.id)
    }

    @Test func withItsLastMarkBinnedItIsStillThereToForget() async throws {
        let library = try Library(folder: root), book = book(), marks = MarkStore(folder: root)
        try await add(library, book, kind: .off)
        let mark = try await marks.press(book: book.id, place: 100, at: .now).mark
        try await library.remove(book.id)
        try await marks.bin(mark.id, in: book.id, at: .now)
        #expect(await library.removedBooks().map(\.marks) == [0])
        // A map begun since is its map.
        var e = CastEdits(); e.keepIdea("Loss", at: 100); try e.write(to: library.map(for: book.id))
        #expect(await library.removedBooks().first?.hasMap == true)
    }

    @Test func aBookInTheLibraryIsNeverForgotten() async throws {
        let library = try Library(folder: root), book = book()
        try await add(library, book)
        try await library.forget(book.id)
        #expect(await PlaceStore(folder: root).place(for: book.id).seconds == 2500)
    }

    @Test func finishedSaysWhen() throws {
        var book = book()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_797_700_000)
        book.setFinished(true, at: Date(timeIntervalSince1970: 1_793_600_000))
        var gone = RemovedBook(book: book, removed: now, place: 4000, hasMap: true)
        gone.marks = 14
        #expect(gone.words(now: now, calendar: calendar, locale: Locale(identifier: "en_GB")) == "Book map \u{00B7} 14 marks \u{00B7} finished 2 Nov")
    }

    // MARK: Found in review

    @Test func aSaveThatFailsLosesNothing() async throws {
        let library = try Library(folder: root), book = book(), files = FileManager.default
        try await add(library, book)
        try await library.remove(book.id)
        let maps = root.appending(path: "Maps/\(book.id.uuidString)"), before = try files.contentsOfDirectory(atPath: maps.path).sorted()
        try files.createDirectory(at: library.folder(for: book.id), withIntermediateDirectories: true)
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        await #expect(throws: (any Error).self) { try await library.add(book) }
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        #expect(try files.contentsOfDirectory(atPath: maps.path).sorted() == before)
        #expect(await library.removedBooks().count == 1)
    }

    @Test func readAlongComesBackWithTheWords() async throws {
        let library = try Library(folder: root)
        var book = book()
        book.readsAlong = true
        try await add(library, book)
        try await library.remove(book.id)
        try await library.add(self.book(id: book.id))
        #expect(await library.book(book.id)?.text?.name == HeardWords.fileName)
        #expect(await library.book(book.id)?.readsAlong == true)
    }

    @Test func aServersBookOfManyFilesJoinsUpWhenItIsOnlyListed() async throws {
        let library = try Library(folder: root)
        var book = book("shelf:m/1")
        book.files = [BookFile(name: "1.mp3", duration: 2000, fingerprint: "shelf:m/1"), BookFile(name: "2.mp3", duration: 2000, fingerprint: "shelf:m/1/2")]
        book.link = BookLink(folder: UUID(), path: "1")
        try await add(library, book)
        try await library.remove(book.id)
        var listed = book
        listed.files = [BookFile(name: "", duration: 0, fingerprint: "shelf:m/1")]
        try await library.add(listed)
        #expect(Listened.read(library.folder(for: book.id).appending(path: Listened.fileName)) != nil)
        #expect(await library.book(book.id)?.files.count == 2)
        #expect(await library.book(book.id)?.duration == 4000)
    }

    @Test func wordsOfOtherFilesNeverComeBack() async throws {
        let library = try Library(folder: root)
        var two = book()
        two.files = [BookFile(name: "b.m4b", duration: 4000, fingerprint: "b"), BookFile(name: "a.m4b", duration: 4000, fingerprint: "a")]
        try await add(library, two)
        _ = try await MarkStore(folder: root).press(book: two.id, place: 100, at: .now)
        try await library.remove(two.id)
        let one = book(id: two.id)
        for _ in 0..<2 { try await library.add(one); try await library.remove(one.id) }
        try await library.add(one)
        #expect(HeardWords.read(library.folder(for: one.id).appending(path: HeardWords.fileName)) == nil)
    }

    // MARK: Its own page

    @Test func itsPageSaysWhenAndWhatForgettingTakes() {
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let en = Locale(identifier: "en_AU")
        func day(_ m: Int, _ d: Int, _ y: Int = 2026) -> Date { utc.date(from: DateComponents(year: y, month: m, day: d, hour: 9))! }
        var b = book()
        func when(_ place: Double = 2500, removed: Date = day(12, 4)) -> String {
            RemovedBook(book: b, removed: removed, place: place, hasMap: true).when(now: day(12, 20), calendar: utc, locale: en)
        }
        #expect(when() == "Up to Chapter 2 \u{00B7} removed 4 Dec")
        #expect(when(0) == "Removed 4 Dec")
        b.finished = true
        #expect(when() == "Finished \u{00B7} removed 4 Dec")
        b.finishedAt = day(11, 2)
        #expect(when() == "Finished 2 Nov \u{00B7} removed 4 Dec")
        #expect(when(removed: day(12, 4, 2025)).hasSuffix("removed 4 Dec 2025"))

        func lost(_ map: Bool, _ marks: Int, _ notes: Bool) -> String {
            var r = RemovedBook(book: b, removed: day(12, 4), place: 1, hasMap: map); r.marks = marks
            return r.lost(notes: notes)
        }
        #expect(lost(true, 14, true) == "Its book map, your notes, 14 marks, your place and its listening log are deleted from this iPhone. This cannot be undone.")
        #expect(lost(false, 1, false) == "1 mark, your place and its listening log are deleted from this iPhone. This cannot be undone.")
        var kept = RemovedBook(book: b, removed: day(12, 4), place: 1, hasMap: false); kept.marks = 2
        #expect(kept.lost(notes: false, inCloud: 2) == "2 marks, your place and its listening log are deleted from this iPhone. This cannot be undone. Marks already in iCloud stay there, and come back if you add the book again.")
        #expect(!kept.lost(notes: false, inCloud: 0).contains("iCloud"))
        #expect(lost(true, 0, false) == "Its book map, your place and its listening log are deleted from this iPhone. This cannot be undone.")
    }

    @Test func forgettingTakesAMapSomeoneSentToo() async throws {
        let library = try Library(folder: root), book = book()
        try await add(library, book)
        let sent = library.map(for: book.id).deletingLastPathComponent().appending(path: MapDoor.sentName)
        try FileManager.default.createDirectory(at: sent.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: sent)
        try await library.remove(book.id)
        try await library.forget(book.id)
        #expect(!FileManager.default.fileExists(atPath: sent.path))
        #expect(await library.removedBooks().isEmpty)
    }
}
