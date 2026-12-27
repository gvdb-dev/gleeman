import Foundation
import Testing
@testable import GleemanKit

private func part(_ name: String, album: String? = nil, track: Int? = nil) -> Part { Part(name: name, album: album, track: track) }
private func names(_ groups: [[Part]]) -> [[String]] { groups.map { $0.map(\.name) } }

struct GroupingTests {
    @Test func filesWhoseTagsNameTheSameBookAreOneBookInTrackOrder() {
        let groups = Parts.groups([part("b.mp3", album: "The Odyssey", track: 2), part("a.mp3", album: "The Odyssey", track: 10), part("c.mp3", album: "The Odyssey", track: 1)])
        #expect(names(groups) == [["c.mp3", "b.mp3", "a.mp3"]])
    }

    @Test func wholeBooksWithTheirOwnTagsStaySeparate() {
        let groups = Parts.groups([part("Holmes 1.m4b", album: "A Study in Scarlet"), part("Holmes 2.m4b", album: "The Sign of the Four")])
        #expect(names(groups) == [["Holmes 1.m4b"], ["Holmes 2.m4b"]])
    }

    @Test func untaggedFilesWithTheSameNameApartFromANumberAreOneBookInNumberOrder() {
        let groups = Parts.groups([part("Odyssey 10.mp3"), part("Odyssey 2.mp3"), part("Odyssey 1.mp3"), part("Walden.m4b")])
        #expect(names(groups) == [["Odyssey 1.mp3", "Odyssey 2.mp3", "Odyssey 10.mp3"], ["Walden.m4b"]])
    }

    @Test func untaggedFilesThatAllStartWithANumberAreOneBook() {
        let groups = Parts.groups([part("02 - The Assembly.mp3"), part("01 - Telemachus.mp3"), part("10 - Circe.mp3")])
        #expect(names(groups) == [["01 - Telemachus.mp3", "02 - The Assembly.mp3", "10 - Circe.mp3"]])
    }

    @Test func wholeBookFilesThatHappenToStartWithANumberStaySeparate() {
        let groups = Parts.groups([part("1984.m4b"), part("2001 A Space Odyssey.m4b")])
        #expect(names(groups) == [["1984.m4b"], ["2001 A Space Odyssey.m4b"]])
    }

    @Test func filesWithNothingInCommonStaySeparate() {
        #expect(names(Parts.groups([part("Walden.mp3"), part("Emma.mp3")])) == [["Emma.mp3"], ["Walden.mp3"]])
    }

    @Test func oneFileIsOneBook() {
        #expect(names(Parts.groups([part("01 - Only.mp3")])) == [["01 - Only.mp3"]])
    }

    @Test func tracksThatRepeatFallBackToTheNames() {
        let groups = Parts.groups([part("Part 2.mp3", album: "Emma", track: 1), part("Part 1.mp3", album: "Emma", track: 1)])
        #expect(names(groups) == [["Part 1.mp3", "Part 2.mp3"]])
    }
}

struct PartNamesTests {
    @Test func aChapterIsNamedFromTheFileWithoutItsNumber() {
        #expect(Parts.chapterTitle(fileName: "09 - The Cyclops.mp3", title: nil, album: nil, number: 9) == "The Cyclops")
        #expect(Parts.chapterTitle(fileName: "09_The Cyclops.mp3", title: nil, album: nil, number: 9) == "The Cyclops")
        #expect(Parts.chapterTitle(fileName: "9. The Cyclops.mp3", title: nil, album: nil, number: 9) == "The Cyclops")
    }

    @Test func theFilesOwnTitleWinsUnlessItIsOnlyTheBooksName() {
        #expect(Parts.chapterTitle(fileName: "09.mp3", title: "The Cyclops", album: "The Odyssey", number: 9) == "The Cyclops")
        #expect(Parts.chapterTitle(fileName: "09 - Cave.mp3", title: "The Odyssey", album: "The Odyssey", number: 9) == "Cave")
    }

    @Test func aFileWithOnlyANumberIsChapterN() {
        #expect(Parts.chapterTitle(fileName: "09.mp3", title: nil, album: nil, number: 9) == "Chapter 9")
        #expect(Parts.chapterTitle(fileName: "Odyssey 09.mp3", title: nil, album: nil, number: 9) == "Odyssey 09")
    }

    @Test func aBookWithNoTagsIsNamedAfterItsFolderOrWhatItsFilesShare() {
        #expect(Parts.title(names: ["01 - A.mp3", "02 - B.mp3"], directory: "The Odyssey") == "The Odyssey")
        #expect(Parts.title(names: ["Odyssey 01.mp3", "Odyssey 02.mp3"], directory: nil) == "Odyssey")
        #expect(Parts.title(names: ["01 - A.mp3", "02 - B.mp3"], directory: nil) == "01 - A")
        #expect(Parts.title(names: ["01 - A.mp3", "02 - B.mp3"], directory: "Documents") == "01 - A", "a folder that holds everything names nothing")
        #expect(Parts.title(names: ["Odyssey 01.mp3", "Odyssey 02.mp3"], directory: "Downloads") == "Odyssey")
    }
}

struct PartChaptersTests {
    @Test func eachFileIsAChapterAtItsPlaceInTheBook() {
        let chapters = Parts.chapters([("One", 100, []), ("Two", 50, []), ("Three", 25, [])])
        #expect(chapters == [Chapter(title: "One", start: 0), Chapter(title: "Two", start: 100), Chapter(title: "Three", start: 150)])
    }

    @Test func aFileWithChaptersInsideKeepsThem() {
        let chapters = Parts.chapters([("One", 100, []), ("Two", 50, [RawChapter(title: "A", start: 0), RawChapter(title: nil, start: 20)])])
        #expect(chapters == [Chapter(title: "One", start: 0), Chapter(title: "A", start: 100), Chapter(title: "Chapter 2", start: 120)])
    }

    @Test func aPlaceInTheBookIsAPlaceInOneFile() {
        var book = sampleBook()
        book.files = [BookFile(name: "a", duration: 100, fingerprint: "a"), BookFile(name: "b", duration: 50, fingerprint: "b"), BookFile(name: "c", duration: 25, fingerprint: "c")]
        #expect(book.locate(0).file == 0 && book.locate(99.5).seconds == 99.5)
        #expect(book.locate(100).file == 1 && book.locate(100).seconds == 0)
        #expect(book.locate(160).file == 2 && book.locate(160).seconds == 10)
        #expect(book.locate(999).file == 2 && book.locate(999).seconds == 25)
        #expect(book.offset(ofFile: 2) == 150)
    }
}

struct JoiningTests {
    private func single(_ name: String, title: String = "The Odyssey", seconds: Double = 100, chapters: [Chapter]? = nil) -> Book {
        Book(title: title, author: "Homer", narrator: "", files: [BookFile(name: name, duration: seconds, fingerprint: name)],
             chapters: chapters ?? [Chapter(title: title, start: 0)], hasCover: false)
    }

    @Test func aFileOfAnotherBookIsNotOffered() {
        let dune = single("Chapter 1.mp3", title: "Dune")
        let all = [dune, single("Chapter 2.mp3", title: "Emma"), single("Extras.mp3", title: "Emma")]
        #expect(Parts.mates(of: dune, in: all).isEmpty)
        #expect(Parts.mates(of: all[1], in: all).map(\.id) == [all[2].id])
    }

    @Test func aChapterOfAnotherBookWithTheSameTitleTakesNoPartAway() {
        let dune = (1...3).map { single("Dune \($0).mp3", title: "Chapter \($0)") }
        let all = dune + [single("Emma b.mp3", title: "Chapter 2")]
        #expect(Parts.mates(of: dune[0], in: all).map(\.id) == [dune[1].id, dune[2].id])
    }

    @Test func booksThatShareATitleOrANumberedNameGoTogether() {
        let a = single("x1.mp3"), b = single("y.mp3"), c = single("z.mp3", title: "Emma"), d = single("Emma 1.mp3", title: "Emma 1"), e = single("Emma 2.mp3", title: "Emma 2")
        var joined = single("p.mp3")
        joined.files.append(BookFile(name: "q.mp3", duration: 1, fingerprint: "q"))
        let all = [a, b, c, d, e, joined]
        #expect(Parts.mates(of: a, in: all).map(\.id) == [b.id])
        #expect(Parts.mates(of: d, in: all).map(\.id) == [e.id])
        #expect(Parts.mates(of: c, in: all).isEmpty)
        #expect(Parts.mates(of: joined, in: all).isEmpty)
    }

    @Test func linkedBooksOnlyGoWithOthersInTheSameFolderOfTheSameLinkedFolder() {
        let shelf = LinkedFolder(name: "Audiobooks", bookmark: Data())
        func linked(_ path: String) -> Book { Linking.book(for: [FoundFile(path: path, size: 1, modified: nil)], in: shelf, id: UUID()) }
        let a = linked("Odyssey/Odyssey 1.mp3"), b = linked("Odyssey/Odyssey 2.mp3"), c = linked("Other/Odyssey 3.mp3"), own = single("Odyssey 4.mp3", title: "Odyssey 4")
        #expect(Parts.mates(of: a, in: [a, b, c, own]).map(\.id) == [b.id])
    }

    @Test func joiningPutsTheFilesEndToEndWithAChapterEach() {
        let a = single("01 - Telemachus.mp3"), b = single("02 - The Assembly.mp3", seconds: 50, chapters: [Chapter(title: "In", start: 0), Chapter(title: "Out", start: 30)])
        let book = Joining.join([a, b], id: a.id)
        #expect(book.id == a.id && book.title == "The Odyssey" && book.author == "Homer" && book.duration == 150)
        #expect(book.files.map(\.name) == ["01 - Telemachus.mp3", "02 - The Assembly.mp3"])
        #expect(book.chapters == [Chapter(title: "Telemachus", start: 0), Chapter(title: "In", start: 100), Chapter(title: "Out", start: 130)])
        #expect(Joining.offsets([a, b]) == [a.id: 0, b.id: 100])
    }

    @Test func aJoinedBookIsFinishedOnlyIfEveryPartWas() {
        var a = single("1.mp3"), b = single("2.mp3")
        a.finished = true
        #expect(!Joining.join([a, b], id: a.id).finished)
        b.finished = true
        #expect(Joining.join([a, b], id: a.id).finished)
    }

    @Test func splittingGivesEachFileItsOwnBookWithItsChapters() {
        let a = single("01 - Telemachus.mp3"), b = single("02 - The Assembly.mp3", seconds: 50, chapters: [Chapter(title: "In", start: 0), Chapter(title: "Out", start: 30)])
        let joined = Joining.join([a, b], id: a.id), ids = [a.id, UUID()]
        let parts = Joining.split(joined, ids: ids)
        #expect(parts.map(\.id) == ids && parts.map(\.title) == ["Telemachus", "The Assembly"] && parts.map(\.duration) == [100, 50])
        #expect(parts[0].chapters == [Chapter(title: "Telemachus", start: 0)])
        #expect(parts[1].chapters == [Chapter(title: "In", start: 0), Chapter(title: "Out", start: 30)])
        #expect(parts.allSatisfy { $0.author == "Homer" && $0.files.count == 1 })
    }

    @Test func aMarkGoesToTheFileItWasPressedInAndBack() {
        let a = single("1.mp3"), b = single("2.mp3", seconds: 50), joined = Joining.join([a, b], id: a.id)
        let mark = Mark(id: UUID(), book: joined.id, start: 95, end: 120, pressed: 120, text: "", textFrom: .none, note: "", made: .now, changed: .now, reviewed: false, binned: nil)
        let moved = Joining.moved(mark, outOf: joined, to: [a.id, b.id])
        #expect(moved.book == b.id && moved.start == 0 && moved.end == 20 && moved.pressed == 20)
        let back = Joining.moved(moved, into: joined.id, by: 100)
        #expect(back.book == joined.id && back.start == 100 && back.end == 120 && back.pressed == 120)
    }
}

struct LinkedPartsTests {
    private let shelf = LinkedFolder(name: "Audiobooks", bookmark: Data())

    @Test func numberedFilesInOneFolderOfALinkedFolderAreOneBook() {
        let files = [FoundFile(path: "The Odyssey/02 - B.mp3", size: 20, modified: nil), FoundFile(path: "The Odyssey/01 - A.mp3", size: 10, modified: nil),
                     FoundFile(path: "Walden.m4b", size: 5, modified: nil), FoundFile(path: "Emma/Emma.m4b", size: 5, modified: nil)]
        let groups = Linking.groups(files)
        #expect(groups.map { $0.map(\.path) } == [["Emma/Emma.m4b"], ["The Odyssey/01 - A.mp3", "The Odyssey/02 - B.mp3"], ["Walden.m4b"]])
        let book = Linking.book(for: groups[1], in: shelf, id: UUID())
        #expect(book.title == "The Odyssey" && book.files.map(\.path) == ["The Odyssey/01 - A.mp3", "The Odyssey/02 - B.mp3"] && book.isWaiting)
        #expect(book.files.map(\.fingerprint) == ["link:Audiobooks/The Odyssey/01 - A.mp3", "link:Audiobooks/The Odyssey/02 - B.mp3"])
        #expect(Linking.new(files, in: shelf, books: [book], hidden: []).map(\.path) == ["Walden.m4b", "Emma/Emma.m4b"])
    }

    @Test func aChangeInAnyFileOfAKeptBookIsSeen() {
        var book = Linking.book(for: [FoundFile(path: "a 1.mp3", size: 10, modified: nil), FoundFile(path: "a 2.mp3", size: 20, modified: nil)], in: shelf, id: UUID())
        book.link?.size = 30
        #expect(!Linking.changed(book, found: [FoundFile(path: "a 1.mp3", size: 10, modified: nil), FoundFile(path: "a 2.mp3", size: 20, modified: nil)]))
        #expect(Linking.changed(book, found: [FoundFile(path: "a 1.mp3", size: 10, modified: nil), FoundFile(path: "a 2.mp3", size: 21, modified: nil)]))
        #expect(!Linking.changed(book, found: [FoundFile(path: "a 1.mp3", size: 10, modified: nil)]), "a file that was not listed is not a change")
    }

    @Test func aBookIsOnThePhoneOnlyWhenAllItsFilesAre() async throws {
        let library = try Library(folder: try emptyFolder())
        var book = Linking.book(for: [FoundFile(path: "a 1.mp3", size: 10, modified: nil), FoundFile(path: "a 2.mp3", size: 20, modified: nil)], in: shelf, id: UUID())
        for i in book.files.indices { book.files[i].duration = 60 }
        let home = library.folder(for: book.id)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: home.appending(path: "a 1.mp3"))
        #expect(!library.hasAudio(book))
        try Data("x".utf8).write(to: home.appending(path: "a 2.mp3"))
        #expect(library.hasAudio(book))
    }
}

struct TogetherTests {
    private func files(_ names: [String]) throws -> [URL] {
        let folder = try emptyFolder()
        return try names.map { name in
            let url = folder.appending(path: name)
            try Data(name.utf8).write(to: url)
            return url
        }
    }

    @Test func severalFilesAddedTogetherAreOneBook() async throws {
        let library = try Library(folder: try emptyFolder()), urls = try files(["01 - Telemachus.mp3", "02 - The Assembly.mp3"])
        let reader = FakeReader(found: Found(title: "The Odyssey", author: "Homer", duration: 100, cover: Data("jpg".utf8)))
        let book = try await Importer(library: library, reader: reader).add(together: urls, move: false)
        #expect(book.title == "The Odyssey" && book.author == "Homer" && book.duration == 200 && book.hasCover)
        #expect(book.chapters == [Chapter(title: "Telemachus", start: 0), Chapter(title: "The Assembly", start: 100)])
        #expect(library.hasAudio(book) && FileManager.default.fileExists(atPath: library.folder(for: book.id).appending(path: "cover.jpg").path))
        #expect(await library.books() == [book])
    }

    @Test func aBookWithAProtectedFileIsRefusedWhole() async throws {
        let library = try Library(folder: try emptyFolder()), urls = try files(["a 1.mp3", "a 2.mp3"])
        let importer = Importer(library: library, reader: FakeReader(found: Found(duration: 100, isProtected: true)))
        await #expect(throws: ImportError.protected) { try await importer.add(together: urls, move: false) }
        #expect(await library.books().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: library.root.appending(path: "Books").path).isEmpty)
    }

    @Test func filesAlreadyInTheLibraryAreNotAddedAgain() async throws {
        let library = try Library(folder: try emptyFolder()), urls = try files(["a 1.mp3", "a 2.mp3"])
        let importer = Importer(library: library, reader: FakeReader())
        let first = try await importer.add(together: urls, move: false)
        await #expect(throws: ImportError.alreadyHere(first.id)) { try await importer.add(together: urls, move: false) }
    }

    @Test func aFetchedBookOfSeveralFilesGetsAChapterForEach() async throws {
        let shelf = LinkedFolder(name: "Audiobooks", bookmark: Data()), library = try Library(folder: try emptyFolder())
        let book = Linking.book(for: [FoundFile(path: "Odyssey/01 - A.mp3", size: 1, modified: nil), FoundFile(path: "Odyssey/02 - B.mp3", size: 1, modified: nil)], in: shelf, id: UUID())
        try await library.add(book)
        let home = library.folder(for: book.id)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        for file in book.files { try Data("x".utf8).write(to: home.appending(path: file.name)) }
        let filled = try await Importer(library: library, reader: FakeReader(found: Found(title: "The Odyssey", duration: 60))).fill(book.id, size: 2, modified: nil)
        #expect(filled.title == "The Odyssey" && filled.duration == 120 && filled.files.map(\.duration) == [60, 60])
        #expect(filled.chapters == [Chapter(title: "A", start: 0), Chapter(title: "B", start: 60)])
    }
}

struct MovedMarksTests {
    @Test func marksMoveWithTheirBookWhenItIsJoinedOrSplit() async throws {
        let store = MarkStore(folder: try emptyFolder()), a = UUID(), b = UUID()
        let one = try await store.press(book: a, place: 50, at: .now).mark
        let two = try await store.press(book: a, place: 120, at: .now.addingTimeInterval(60)).mark
        let there = try await store.press(book: b, place: 5, at: .now.addingTimeInterval(120)).mark
        try await store.transfer(from: a) { mark in mark.pressed > 100 ? Joining.moved(mark, into: b, by: -100) : mark }
        #expect(try await store.marks(for: a).map(\.id) == [one.id])
        let moved = try await store.marks(for: b)
        #expect(Set(moved.map(\.id)) == [there.id, two.id])
        #expect(moved.first { $0.id == two.id }?.pressed == 20 && moved.allSatisfy { $0.book == b })
    }
}
