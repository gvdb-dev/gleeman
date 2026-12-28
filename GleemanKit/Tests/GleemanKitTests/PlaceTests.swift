import Foundation
import Testing
@testable import GleemanKit

struct PlaceTests {
    @Test func aPlaceSavedIsThereInANewStore() async throws {
        let folder = try emptyFolder(), book = UUID()
        let place = Place(seconds: 123.5, heard: [0...123.5], saved: Date(timeIntervalSince1970: 1000))
        try await PlaceStore(folder: folder).save(place, for: book)
        #expect(await PlaceStore(folder: folder).place(for: book) == place)
    }

    @Test func aBookNeverPlayedIsAtZero() async throws {
        let place = await PlaceStore(folder: try emptyFolder()).place(for: UUID())
        #expect(place.seconds == 0 && place.heard.isEmpty)
    }

    @Test func playingOnGrowsOneStretch() {
        var heard: [ClosedRange<Double>] = []
        for second in stride(from: 10.0, through: 20, by: 1) { hear(second, in: &heard) }
        #expect(heard == [10...20])
    }

    @Test func aJumpStartsASecond() {
        var heard: [ClosedRange<Double>] = []
        hear(10, in: &heard); hear(11, in: &heard); hear(500, in: &heard); hear(501, in: &heard)
        #expect(heard == [10...11, 500...501])
    }

    @Test func aJumpBackStartsASecondToo() {
        var heard: [ClosedRange<Double>] = []
        hear(100, in: &heard); hear(101, in: &heard); hear(40, in: &heard)
        #expect(heard == [100...101, 40...40])
    }
}

struct RulesTests {
    let chapters = [Chapter(title: "One", start: 0), Chapter(title: "Two", start: 100), Chapter(title: "Three", start: 250)]

    @Test func theChapterIsTheLastOneStarted() {
        #expect(chapterIndex(at: 0, in: chapters) == 0)
        #expect(chapterIndex(at: 99.9, in: chapters) == 0)
        #expect(chapterIndex(at: 100, in: chapters) == 1)
        #expect(chapterIndex(at: 9999, in: chapters) == 2)
        #expect(chapterIndex(at: -5, in: chapters) == 0)
    }

    @Test func aLongerPauseGoesFurtherBack() {
        #expect([59, 60, 3599, 3600, 86399, 86400].map { restartBack(pausedFor: $0) } == [0, 3, 3, 10, 10, 30])
    }

    @Test func restartNeverLeavesTheChapter() {
        #expect(restartPlace(from: 101, pausedFor: 86400, chapters: chapters) == 100)
        #expect(restartPlace(from: 200, pausedFor: 86400, chapters: chapters) == 170)
        #expect(restartPlace(from: 5, pausedFor: 3600, chapters: chapters) == 0)
        #expect(restartPlace(from: 200, pausedFor: 10, chapters: chapters) == 200)
    }

    /// Stepping back a little first once took a finished book off its end: it played its last seconds again and stopped.
    @Test func aBookHeardToItsEndStartsOver() {
        let book = Book(title: "Walden", author: "Thoreau", narrator: "", files: [BookFile(name: "a.m4b", duration: 300, fingerprint: "a")],
                        chapters: [Chapter(title: "One", start: 0)], hasCover: false)
        #expect(book.playPlace(from: 299.5, pausedFor: 3600) == 0)
        #expect(book.playPlace(from: 299.5, pausedFor: 1) == 0)
        #expect(book.playPlace(from: 299.5, pausedFor: nil) == 0)
        // Anywhere else it steps back as before, or not at all when it is not asked to.
        #expect(book.playPlace(from: 290, pausedFor: 86400) == 260)
        #expect(book.playPlace(from: 290, pausedFor: nil) == 290)
    }

    /// The player and the screens ask for the chapter at a place, and one that was not there stopped the app.
    @Test func aBookWithNoChaptersIsOneChapterWithItsTitle() {
        var book = Book(title: "Walden", author: "Thoreau", narrator: "", files: [], chapters: [], hasCover: false)
        #expect(book.chapter(at: 0) == Chapter(title: "Walden", start: 0))
        #expect(book.chapter(at: 500) == Chapter(title: "Walden", start: 0))
        book.chapters = chapters
        #expect(book.chapter(at: 150) == chapters[1])
    }

    @Test func theLibraryNeverHoldsABookWithNoChapters() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = BookFile(name: "a.m4b", duration: 300, fingerprint: "a"), broken = BookFile(name: "b.m4b", duration: -5, fingerprint: "b")
        let none = Book(title: "None", author: "", narrator: "", files: [file], chapters: [], hasCover: false)
        // A length and a place no file has: both are taken out as the library is opened, which left nothing.
        let odd = Book(title: "Odd", author: "", narrator: "", files: [broken], chapters: [Chapter(title: "One", start: -5)], hasCover: false)
        let books = try JSONSerialization.jsonObject(with: JSONEncoder().encode([none, odd]))
        try JSONSerialization.data(withJSONObject: ["books": books, "removed": [String: String]()]).write(to: folder.appending(path: "library.json"))
        let opened = await (try Library(folder: folder)).books()
        #expect(opened.map(\.chapters) == [[Chapter(title: "None", start: 0)], [Chapter(title: "Odd", start: 0)]])
    }

    @Test func theSoundFadesOverTheLastTwentySeconds() {
        #expect([30, 20, 10, 0, -1].map { sleepVolume(secondsLeft: $0) } == [1, 1, 0.5, 0, 0])
    }

    @Test func speedsRunFromHalfToThreeAndAHalf() {
        #expect(speeds.count == 61)
        #expect(speeds.first == 0.5 && speeds.last == 3.5)
        #expect(speeds.contains(1.25) && speeds.contains(1.2))
    }

    @Test func thePlacesOfManyBooksAreReadTogether() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), store = PlaceStore(folder: folder), one = UUID(), two = UUID()
        try await store.save(Place(seconds: 10), for: one)
        #expect(await store.seconds(for: [one, two]) == [one: 10, two: 0])
        try await store.save(Place(seconds: 20), for: one)
        #expect(await store.seconds(for: [one]) == [one: 20], "a changed one is read again")
        try FileManager.default.removeItem(at: folder.appending(path: "Places/\(one.uuidString).json"))
        #expect(await store.seconds(for: [one]) == [one: 0], "one deleted for good is at the start")
    }
}
