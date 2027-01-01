import Foundation
import Testing
@testable import GleemanKit

struct LibraryShelfTests {
    private actor Heard { var all: [LibraryShelf.Came] = [], open: UUID?; func add(_ one: LibraryShelf.Came) { all.append(one) }; func opens(_ id: UUID?) { open = id } }

    private func make() async throws -> (shelf: LibraryShelf, library: Library, places: PlaceStore, marks: MarkStore, heard: Heard, book: Book) {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), heard = Heard()
        let library = try Library(folder: folder), places = PlaceStore(folder: folder), marks = MarkStore(folder: folder)
        let book = Book(title: "Emma", author: "Jane Austen", narrator: "", files: [BookFile(name: "a.m4b", duration: 3_000, fingerprint: "one")], chapters: [Chapter(title: "One", start: 0)], hasCover: false)
        try await library.add(book)
        return (LibraryShelf(library: library, places: places, marks: marks, isOpen: { await heard.open == $0 }, came: { await heard.add($0) }), library, places, marks, heard, book)
    }

    @Test func aBookNeverBegunStartsWhereTheOtherWas() async throws {
        let t = try await make(), at = Date(timeIntervalSince1970: 1_000)
        await t.shelf.begin(t.book.id, at: RemotePlace(seconds: 900, at: at, finished: false, device: "Mac"))
        let place = await t.places.place(for: t.book.id)
        #expect(place.seconds == 900 && place.saved == at)
        #expect(await t.heard.all == [.place(t.book.id)])
    }

    @Test func aPlaceHereIsNeverWrittenOver() async throws {
        let t = try await make(), there = RemotePlace(seconds: 900, at: .now, finished: false, device: "Mac")
        try await t.places.save(Place(seconds: 5), for: t.book.id)
        await t.shelf.begin(t.book.id, at: there)
        #expect(await t.places.place(for: t.book.id).seconds == 5)
        #expect(await t.heard.all.isEmpty)
    }

    @Test func aBookInThePlayerIsLeftToIt() async throws {
        let t = try await make()
        await t.heard.opens(t.book.id)
        await t.shelf.begin(t.book.id, at: RemotePlace(seconds: 900, at: .now, finished: false, device: "Mac"))
        #expect(await t.places.known(for: t.book.id)?.saved == .distantPast)
    }

    @Test func finishedElsewhereCountsOnTheDayItWasSaid() async throws {
        let t = try await make(), at = Date(timeIntervalSince1970: 1_000)
        await t.shelf.finish(t.book.id, true, at: at)
        let book = await t.library.book(t.book.id)
        #expect(book?.finished == true && book?.finishedAt == at && book?.finishes == nil && book?.isFinishedHere == false)
        await t.shelf.finish(t.book.id, false, at: at + 10)
        #expect(await t.library.book(t.book.id)?.finished == false)
        #expect(await t.heard.all == [.finished(t.book.id), .finished(t.book.id)])
    }

    @Test func marksThatCameAreTold() async throws {
        let t = try await make(), mark = Mark(id: UUID(), book: t.book.id, start: 1, end: 2, pressed: 2, text: "", textFrom: .none, note: "", made: .now, changed: .now, reviewed: false)
        #expect(try await t.shelf.receive([MarkNews(id: mark.id, was: nil, now: mark, at: .now)], in: t.book.id) == [mark.id])
        #expect(try await t.shelf.receive([MarkNews(id: mark.id, was: nil, now: mark, at: .now)], in: t.book.id).isEmpty)
        #expect(await t.heard.all == [.marks(t.book.id)])
    }
}

struct CloudPaceTests {
    let one = UUID(), two = UUID(), start = Date(timeIntervalSince1970: 1_000_000)
    private func look(_ book: UUID, _ place: Double, _ playing: Bool) -> CloudPace.Look { .init(book: book, place: place, isPlaying: playing, saved: start - 7_200) }

    @Test func playAfterARestSaysHowLong() {
        var pace = CloudPace()
        #expect(pace.look(look(one, 100, false), isShown: true, at: start) == [.read])
        #expect(pace.look(look(one, 100, true), isShown: true, at: start + 5) == [.played(one, after: 7_205), .read])
        #expect(pace.look(look(one, 105, true), isShown: true, at: start + 10) == [])
        #expect(pace.look(look(one, 107, false), isShown: true, at: start + 12) == [.say(one)])
        #expect(pace.look(look(one, 107, true), isShown: true, at: start + 42) == [.played(one, after: 30), .read])
    }

    @Test func whilePlayingItIsSaidEveryTwoMinutesAndNotReadInTheBackground() {
        var pace = CloudPace(), said = 0, read = 0
        for tick in 0...120 {
            let acts = pace.look(look(one, 100 + Double(tick) * 5, true), isShown: false, at: start + Double(tick) * 5)
            said += acts.count { $0 == .say(one) }
            read += acts.count { $0 == .read }
        }
        #expect(said == 5 && read == 1)
    }

    @Test func inFrontItIsReadOnceAMinute() {
        var pace = CloudPace(), read = 0
        for tick in 0..<60 { read += pace.look(nil, isShown: true, at: start + Double(tick) * 5).count { $0 == .read } }
        #expect(read == 5)
    }

    @Test(arguments: [-40.0, 60, 4_000]) func aJumpIsSaid(_ by: Double) {
        var pace = CloudPace()
        _ = pace.look(look(one, 1_000, true), isShown: false, at: start)
        #expect(pace.look(look(one, 1_000 + by, true), isShown: false, at: start + 5) == [.say(one)])
    }

    @Test func fastPlayingIsNoJump() {
        var pace = CloudPace()
        _ = pace.look(look(one, 1_000, true), isShown: false, at: start)
        #expect(pace.look(look(one, 1_017.5, true), isShown: false, at: start + 5) == [])
    }

    @Test func movedWhilePausedIsSaid() {
        var pace = CloudPace()
        _ = pace.look(look(one, 1_000, false), isShown: false, at: start)
        #expect(pace.look(look(one, 1_030, false), isShown: false, at: start + 5) == [.say(one)])
    }

    @Test func anotherBookSaysTheOneBefore() {
        var pace = CloudPace()
        _ = pace.look(look(one, 1_000, true), isShown: false, at: start)
        #expect(pace.look(look(two, 5, false), isShown: false, at: start + 5) == [.say(one), .read])
        #expect(pace.look(nil, isShown: false, at: start + 10) == [.say(two)])
    }
}

struct CloudWordsTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    @Test func eachStateSaysSomething() {
        let troubles: [CloudTrouble] = [.signedOut, .full, .away, .removed, .reset, .oldToken, .wait(9), .newer, .otherAccount, .other(4)]
        let states: [CloudRound.State] = [.off, .waiting, .inStep(now, books: 1, doubtful: []), .removed, .otherAccount, .damaged] + troubles.map { .trouble($0, last: now - 3_600) }
        for state in states { #expect(!CloudWords.line(state, here: "Gleeman", there: "AudioBar", now: now).isEmpty) }
        #expect(CloudWords.line(.waiting, here: "Gleeman", there: "AudioBar", now: now).hasPrefix("Waiting for AudioBar."))
        #expect(CloudWords.line(.trouble(.newer, last: nil), here: "Gleeman", there: "AudioBar", now: now).contains("Update Gleeman"))
    }
    @Test func doubtfulBooksAreNamed() {
        #expect(CloudWords.doubts(.inStep(now, books: 3, doubtful: ["Emma"])) == "Two books fit \u{201C}Emma\u{201D}, so it is left alone.")
        #expect(CloudWords.doubts(.inStep(now, books: 3, doubtful: ["A", "B", "C", "D", "E"]))?.contains("and 2 more") == true)
        #expect(CloudWords.doubts(.inStep(now, books: 3, doubtful: [])) == nil)
    }
    @Test func theLaterPlaceIsAsked() {
        let old = RemotePlace(seconds: 1, at: now - 5, finished: false, device: "Mac"), new = RemotePlace(seconds: 2, at: now, finished: false, device: "iPad")
        #expect(OnePlace.later(old, new) == new && OnePlace.later(new, nil) == new && OnePlace.later(nil, nil) == nil)
    }
}

struct MergeChangedTests {
    @Test func theBooksOwnWordsAreNobodysChange() {
        let made = Date(timeIntervalSince1970: 1_000), mark = Mark(id: UUID(), book: UUID(), start: 1, end: 2, pressed: 2, text: "herd", textFrom: .phone, note: "", made: made, changed: made, reviewed: false)
        let words = Step.merge([mark], with: [RemoteMark(id: mark.id, text: "heard", fromBook: true, note: "")], sentNotes: [mark.id: ""], now: .now)
        #expect(words.first?.text == "heard" && words.first?.changed == made)
        let note = Step.merge([mark], with: [RemoteMark(id: mark.id, text: "herd", fromBook: false, note: "Mine")], sentNotes: [mark.id: ""], now: .now)
        #expect(note.first?.note == "Mine" && note.first?.changed != made)
    }
}
