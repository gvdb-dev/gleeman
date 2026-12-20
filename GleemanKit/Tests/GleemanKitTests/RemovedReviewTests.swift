import Foundation
import Testing
@testable import GleemanKit

/// Found by the review of the audit's fixes, 20 December.
struct RemovedReviewTests {
    let r = RemovedBooksTests(), m = MapDoorTests(), s = SentMapTests()

    // A: a place known from another part
    @Test func listSaysMapForAKnownPlace() async throws {
        for viaLine in [false, true] {
            let lib = try Library(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)), rr = r, book = rr.book()
            try await lib.add(book)
            let folder = lib.folder(for: book.id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var l = Listened(); l.firstOpen(at: 0); l.add(from: 0, to: 2500)
            try l.write(to: folder.appending(path: Listened.fileName))
            let words = [TimedWord(text: "Wharfside", start: 5, end: 6), TimedWord(text: "slept.", start: 6, end: 7)]
            try HeardWords(words: words, done: [0]).write(to: folder.appending(path: HeardWords.fileName))
            try Story(people: [rr.person()], scenes: [], links: [], kind: .off, madeFrom: 1, music: false).write(to: folder.appending(path: Story.fileName))
            try await PlaceStore(folder: lib.root).save(Place(seconds: 2500), for: book.id)
            var e = CastEdits()
            if viaLine { e.lines = [CastLineFix(times: [5], said: ["Anna"], to: "Wharfside")]; e.kinds["Wharfside"] = .place } else { e.known = ["Wharfside"]; e.kinds["Wharfside"] = .place }
            try e.write(to: lib.map(for: book.id))
            try await lib.remove(book.id)
            let gone = try #require(await lib.removedBooks().first)
            let door = MapDoor(gone.book, in: lib), story = try #require(door.story(listened: l, place: 2500, words: words))
            let shown = bookMap(story, listened: l, place: 2500, edits: door.edits(listened: l, place: 2500), words: words, showPeople: false).map(\.person.name)
            #expect(gone.hasMap == !shown.isEmpty, "line \(viaLine): list \(gone.hasMap) '\(gone.words())', page \(shown)")
        }
    }

    // B
    @Test func typedNameGoesWithNotesOnly() throws {
        let d = try m.door()
        var e = CastEdits()
        e.keep("My sister Wilma", at: 900, as: .person)
        e.stamp(s.day(1), at: 1_000)
        let l = m.heard(5_000)
        let st = try #require(d.story(listened: l, place: 5_000, words: nil))
        let w = try #require(bookMap(st, listened: l, place: 5_000, edits: e, words: nil).first { $0.person.name.contains("Wilma") }).person
        e.setNote("Tall", for: w); e.keepIdea("Loss", at: 950)
        e.stamp(s.day(1), at: 1_000)
        let going = try #require(d.going(listened: l, place: 5_000, words: nil, people: true, edits: e, now: s.day(9)))
        let t = String(decoding: try going.data(names: false, notes: true), as: UTF8.self)
        #expect(!t.contains("Wilma"), "\(going.counts.notesWords ?? "") \(t.suffix(700))")
    }

    // C
    @Test func joinedAndTakenApartWhatWasTakenAwayStaysAway() throws {
        let door = try s.receiver(s.sent())
        try s.change(door, at: 21_000) { $0.notes = [:] }
        #expect(door.edits(listened: m.heard(36_000), place: 21_000).notes.isEmpty)
        var own = CastEdits.read(door.map); own.keep("Pier", at: 10, as: .place)
        // As Model.join, then Model.split, do with the first book's file. Its sent map stays where it is.
        let whole = CastEdits.joined([(own, 0), (CastEdits(), 36_000)])
        try whole.part(0..<36_000).write(to: door.map)
        #expect(door.edits(listened: m.heard(36_000), place: 21_000).notes.isEmpty)
    }

    // D
    @Test func wholeRemovedPartAddedAndRemovedWholeAgain() async throws {
        let lib = try Library(folder: r.root), imp = Importer(library: lib, reader: FakeReader())
        let dir = try emptyFolder(), a = dir.appending(path: "Part 1.m4b"), b = dir.appending(path: "Part 2.m4b")
        try Data("one".utf8).write(to: a); try Data("two".utf8).write(to: b)
        let book = try await imp.add(together: [a, b], move: false), folder = lib.folder(for: book.id)
        var l = Listened(); l.firstOpen(at: 0); l.add(from: 0, to: 900)
        try l.write(to: folder.appending(path: Listened.fileName))
        try HeardWords(words: [TimedWord(text: "Anna", start: 5, end: 6)], done: [0]).write(to: folder.appending(path: HeardWords.fileName))
        try Story(people: [Person(id: 1, name: "Anna", spellings: ["Anna": 1], mentions: [5], narrator: false, narrated: [], mentionSpellings: ["Anna"])], scenes: [], links: [], kind: .on, madeFrom: 1, music: false).write(to: folder.appending(path: Story.fileName))
        try await PlaceStore(folder: r.root).save(Place(seconds: 900), for: book.id)
        try await lib.update(book.id) { $0.speed = 1.5 }
        try await lib.remove(book.id)
        #expect(await lib.removedBooks().count == 1)
        let one = try await imp.add(a, move: false)
        #expect(await lib.removedBooks().count == 1, "whole book no longer listed while only part 1 is here")
        try await lib.remove(one.id)
        let back = try await imp.add(together: [a, b], move: false)
        #expect(back.id == book.id)
        #expect(HeardWords.read(lib.folder(for: back.id).appending(path: HeardWords.fileName)) != nil, "words gone")
        #expect(Listened.read(lib.folder(for: back.id).appending(path: Listened.fileName)) != nil, "heard gone")
        #expect(await lib.book(back.id)?.speed == 1.5)
    }

    // E
    @Test func twoPartsOpenedAtOnce() async throws {
        var lost = 0
        for _ in 0..<80 {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            let lib = try Library(folder: root), imp = Importer(library: lib, reader: FakeReader())
            let dir = try emptyFolder(), a = dir.appending(path: "Part 1.m4b"), b = dir.appending(path: "Part 2.m4b")
            try Data("one".utf8).write(to: a); try Data("two".utf8).write(to: b)
            let book = try await imp.add(together: [a, b], move: false)
            try await lib.remove(book.id)
            async let x = try? imp.add(a, move: true)
            async let y = try? imp.add(b, move: true)
            _ = await (x, y)
            if await lib.books().count != 2 { lost += 1 }
        }
        #expect(lost == 0, "\(lost) of 80 ended with one book")
    }
    @Test func twoPartsAskedAtOnceGetTwoIDs() async throws {
        let lib = try Library(folder: r.root)
        var two = r.book(); two.files.append(BookFile(name: "b.m4b", duration: 100, fingerprint: "b"))
        try await r.add(lib, two); try await lib.remove(two.id)
        #expect(await lib.id(forFingerprint: "a") != lib.id(forFingerprint: "b"))
    }

    // F
    @Test func stoppedBeforeTheWordsWerePacked() async throws {
        let lib = try Library(folder: r.root), book = r.book()
        try await r.add(lib, book)
        let folder = lib.folder(for: book.id), maps = lib.map(for: book.id).deletingLastPathComponent(), aside = r.root.appending(path: "aside")
        try FileManager.default.copyItem(at: folder, to: aside)
        try await lib.remove(book.id)
        // As when there was no room for the words, the library was saved, and the app was stopped before clear packed them.
        for n in RemovedKeep.small { try FileManager.default.removeItem(at: maps.appending(path: n + RemovedKeep.packed)) }
        try FileManager.default.moveItem(at: aside, to: folder)
        let again = try Library(folder: r.root)
        #expect(HeardWords.recent(again.home(for: book.id).appending(path: HeardWords.fileName)) != nil)
        #expect(Story.kind(at: again.home(for: book.id).appending(path: Story.fileName)) != nil)
    }

    // G
    @Test func aNewerMapUnderANameHeardSince() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let p = Person(id: 1, name: "Josef", spellings: ["Josef": 3, "Stranger": 2], mentions: [50, 900, 8_000, 8_100, 8_200], narrator: false, narrated: [], mentionSpellings: ["Stranger", "Stranger", "Josef", "Josef", "Josef"])
        try Story(people: [p], scenes: [], links: [], kind: .on, madeFrom: 1, music: false).write(to: root.appending(path: Story.fileName))
        let from = MapDoor(m.book(), folder: root, map: root.appending(path: CastEdits.fileName))
        var e = CastEdits(); e.setNote("Owes money", for: p); e.stamp(s.day(1), at: 1_000)
        func send(_ at: Double) throws -> Data { try #require(try from.sending(listened: m.heard(36_000), place: at, words: nil, people: true, edits: e, names: true, notes: true, now: s.day(2))) }
        let door = try s.receiver(send(6_000)), l = m.heard(36_000)
        #expect(door.edits(listened: l, place: 20_000).notes.count == 1)
        try s.change(door, at: 20_000) { $0.notes = [:] }
        #expect(door.edits(listened: l, place: 20_000).notes.isEmpty)
        try door.use(#require(SentMap(send(9_000))))
        #expect(door.edits(listened: l, place: 20_000).notes.isEmpty, "\(door.edits(listened: l, place: 20_000).notes)")
    }

    // H: a typed name as the target of a line
    @Test func aNameTypedForALineIsTyped() throws {
        let d = try m.door(), l = m.heard(5_000)
        var e = CastEdits()
        let marta = try m.one("Marta Voss", d, at: 5_000)
        let t = try #require(marta.times.first)
        e.lines = [CastLineFix(times: [t], said: ["Marta Voss"], to: "Cousin Petra")]
        e.stamp(s.day(1), at: 1_000)
        let going = try #require(d.going(listened: l, place: 5_000, words: nil, people: true, edits: e, now: s.day(9)))
        let all = bookMap(try #require(d.story(listened: l, place: 5_000, words: nil)), listened: l, place: 5_000, edits: e, words: nil)
        let petra = all.first { $0.person.name.contains("Petra") }
        let off = String(decoding: try going.data(names: false, notes: false), as: UTF8.self)
        #expect(!off.contains("Petra"))
        if let petra { #expect(going.isTyped(petra.person), "shown on the sheet as going") } else { Issue.record("not on map") }
    }

    // I: names off, what the sheet says of people joined by hand is not this; a long note
    @Test func aLongNoteArrives() throws {
        let d = try m.door(); var e = CastEdits()
        e.setNote(String(repeating: "\u{6F6E}", count: 27_000), for: try m.one("Marta Voss", d, at: 5_000).person); e.stamp(s.day(1), at: 1_000)
        let data = try #require(try d.sending(listened: m.heard(5_000), place: 5_000, words: nil, people: true, edits: e, names: true, notes: true, now: s.day(2)))
        #expect(try s.receiver(data).edits(listened: m.heard(36_000), place: 20_000).notes.count == 1)
    }

    @Test func aPartWithMarksDoesNotWriteOverTheWhole() async throws {
        let lib = try Library(folder: r.root), imp = Importer(library: lib, reader: FakeReader()), marks = MarkStore(folder: r.root)
        let dir = try emptyFolder(), a = dir.appending(path: "Part 1.m4b"), b = dir.appending(path: "Part 2.m4b")
        try Data("one".utf8).write(to: a); try Data("two".utf8).write(to: b)
        let book = try await imp.add(together: [a, b], move: false)
        var l = Listened(); l.firstOpen(at: 0); l.add(from: 0, to: 900)
        try l.write(to: lib.folder(for: book.id).appending(path: Listened.fileName))
        _ = try await marks.press(book: book.id, place: 100, at: .now)
        try await lib.remove(book.id)
        for file in [a, b] {
            let part = try await imp.add(file, move: false)
            _ = try await marks.press(book: part.id, place: 5, at: .now)
            try await lib.remove(part.id)
        }
        #expect(await lib.removedBooks().count == 3)
        let back = try await imp.add(together: [a, b], move: false), part = try #require(await lib.removedBooks().first)
        #expect(back.id == book.id && part.id != book.id && Listened.read(lib.folder(for: back.id).appending(path: Listened.fileName)) != nil)
        // The parts keep their own way back.
        try await lib.remove(back.id)
        let before = await lib.removedBooks().map(\.id), again = try await imp.add(a, move: false)
        #expect(before.count == 3 && before.contains(again.id) && again.id != book.id)
        #expect(await lib.removedBooks().count == 2)
    }

    @Test func aFailedImportLeavesTheWayBackOpen() async throws {
        let lib = try Library(folder: r.root), book = r.book()
        try await r.add(lib, book); try await lib.remove(book.id)
        let prints = book.files.map(\.fingerprint), id = await lib.claim(forFiles: prints)
        #expect(id == book.id)
        #expect(await lib.claim(forFiles: prints) != book.id)
        await lib.release(id)
        #expect(await lib.claim(forFiles: prints) == book.id)
    }
}
