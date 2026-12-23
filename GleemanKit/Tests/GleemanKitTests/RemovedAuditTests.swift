import Foundation
import Testing
@testable import GleemanKit

/// Found by the pattern audit of 20 December: what removing, adding again and forgetting a book must never lose or say wrongly.
struct RemovedAuditTests {
    let r = RemovedBooksTests(), m = MapDoorTests(), s = SentMapTests()
    func src(_ n: String, _ t: String) throws -> URL { let u = try emptyFolder().appending(path: n); try Data(t.utf8).write(to: u); return u }

    @Test func partsAddedOneByOneAfterRemoval() async throws {
        let lib = try Library(folder: r.root), imp = Importer(library: lib, reader: FakeReader())
        let dir = try emptyFolder(), a = dir.appending(path: "Part 1.m4b"), b = dir.appending(path: "Part 2.m4b")
        func make() throws { try Data("one".utf8).write(to: a); try Data("two".utf8).write(to: b) }
        try make()
        let book = try await imp.add(together: [a, b], move: false)
        try await lib.remove(book.id)
        _ = try await imp.add(a, move: true)
        _ = try await imp.add(b, move: true)
        let names = await lib.books().flatMap { $0.files.map(\.name) }
        #expect(names.sorted() == ["Part 1.m4b", "Part 2.m4b"])
        let left = FileManager.default.enumerator(atPath: r.root.appending(path: "Books").path)!.allObjects.map { "\($0)" }
        #expect(left.contains { $0.hasSuffix("Part 1.m4b") } || FileManager.default.fileExists(atPath: a.path), "part 1 is nowhere: \(left)")
    }

    @Test func aBookWhoseRecordCannotBeKeptStays() async throws {
        let lib = try Library(folder: r.root), book = r.book()
        try await r.add(lib, book)
        var l = Listened(); l.firstOpen(at: 0); l.add(from: 0, to: 100); l.add(from: 2400, to: 2500)
        try l.write(to: lib.folder(for: book.id).appending(path: Listened.fileName))
        var e = CastEdits(); e.setNote("Kind", for: r.person()); try e.write(to: lib.map(for: book.id))
        _ = try await MarkStore(folder: r.root).press(book: book.id, place: 100, at: .now)
        let maps = lib.map(for: book.id).deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: maps.path)
        try? await lib.remove(book.id)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: maps.path)
        let inLib = await lib.book(book.id) != nil, listed = await lib.removedBooks().count
        #expect(inLib || listed == 1, "in library \(inLib), listed \(listed)")
        try? await lib.add(r.book(id: book.id))
        #expect(Listened.read(lib.folder(for: book.id).appending(path: Listened.fileName)) != nil, "what was heard is gone")
    }

    @Test func withNoMarksAndNoPeopleWhatWasHeardIsKept() async throws {
        let lib = try Library(folder: r.root), book = r.book()
        try await r.add(lib, book, kind: .undecided)
        try await lib.remove(book.id)
        try await lib.add(r.book(id: book.id))
        #expect(Listened.read(lib.folder(for: book.id).appending(path: Listened.fileName)) != nil)
        #expect(await lib.book(book.id)?.speed == 1.5)
    }

    func linked(_ lib: Library) async throws -> (Book, String) {
        var book = r.book("link:Books/a"); book.link = BookLink(folder: UUID(), path: "a"); book.files[0].name = "a.m4b"
        try await r.add(lib, book)
        return (book, try fingerprint(of: lib.folder(for: book.id).appending(path: "a.m4b")))
    }
    func sentFor(_ print: String) throws -> SentMap {
        let j = #"{"format":"book-map","version":1,"book":{"title":"T","seconds":4000,"files":[{"fingerprint":"\#(print)"}]},"made":{"things":[]},"yours":[]}"#
        return try #require(SentMap(Data(j.utf8)))
    }

    @Test func linkedBookFreedAfterListening() async throws {
        let lib = try Library(folder: r.root), (book, print) = try await linked(lib)
        MapDoor(book, in: lib).know()
        lib.free(book)
        #expect(try MapDoor(book, in: lib).matches(sentFor(print)))
    }
    @Test func aLinkedBookThatIsHereIsKnown() async throws {
        let lib = try Library(folder: r.root), (book, print) = try await linked(lib)
        #expect(try MapDoor(book, in: lib).matches(sentFor(print)))
    }

    @Test func removedLinkedBookAddedAsAFile() async throws {
        let lib = try Library(folder: r.root), (book, _) = try await linked(lib)
        _ = try await MarkStore(folder: r.root).press(book: book.id, place: 100, at: .now)
        try await lib.remove(book.id)
        let back = try await Importer(library: lib, reader: FakeReader(found: Found(duration: 4000))).add(src("a.m4b", "audio"), move: false)
        #expect(back.id == book.id)
    }

    @Test func whatWasTakenAwayIsKeptInOneWrite() throws {
        let door = try s.receiver(s.sent()), l = m.heard(MapDoorTests.length)
        var e = door.laid(over: CastEdits.read(door.map), listened: l, place: 21_000)
        #expect(!e.notes.isEmpty)
        e.notes = [:]
        let gone = e.settle(); e.stamp(at: 21_000)
        #expect(!gone.isEmpty)
        try e.write(to: door.map)
        #expect(door.edits(listened: l, place: 21_000).notes.isEmpty)
    }

    @Test func aNewerMapDoesNotBringBackWhatWasTakenAway() throws {
        let door = try s.receiver(s.sent()), l = m.heard(MapDoorTests.length)
        var e = door.laid(over: CastEdits.read(door.map), listened: l, place: 21_000)
        e.notes = [:]
        e.settle(); e.stamp(at: 21_000)
        try e.write(to: door.map)
        #expect(door.edits(listened: l, place: 21_000).notes.isEmpty)
        try door.use(#require(SentMap(s.sent(at: 22_000))))
        #expect(door.edits(listened: l, place: 21_000).notes.isEmpty)
    }

    @Test func aHalfAddedCopyNeverHidesTheKeptMap() async throws {
        let lib = try Library(folder: r.root), book = r.book()
        try await r.add(lib, book)
        try await lib.remove(book.id)
        let gone = try #require(await lib.removedBooks().first)
        try FileManager.default.createDirectory(at: lib.folder(for: book.id), withIntermediateDirectories: true)
        // Stopped while it was copied; the app starts again.
        let again = try Library(folder: r.root)
        var l = Listened(); l.add(from: 0, to: 2500)
        #expect(MapDoor(gone.book, in: again).story(listened: l, place: 2500, words: nil)?.people.count == 1)
        try await lib.forget(book.id)
        #expect(!FileManager.default.fileExists(atPath: lib.folder(for: book.id).path))
    }

    @Test func forgetHalfDoneCanBeTriedAgain() async throws {
        let lib = try Library(folder: r.root), book = r.book()
        try await r.add(lib, book)
        try await lib.remove(book.id)
        let places = r.root.appending(path: "Places")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: places.path)
        await #expect(throws: (any Error).self) { try await lib.forget(book.id) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: places.path)
        #expect(await lib.removedBooks().count == 1)
    }

    @Test func theListSaysMapOnlyWhenThereIsOne() async throws {
        let lib = try Library(folder: r.root), book = r.book()
        try await r.add(lib, book)
        var e = CastEdits(); e.hide(r.person()); try e.write(to: lib.map(for: book.id))
        try await lib.remove(book.id)
        let gone = try #require(await lib.removedBooks().first), door = MapDoor(gone.book, in: lib)
        var l = Listened(); l.add(from: 0, to: 2500)
        let edits = door.edits(listened: l, place: 2500), story = try #require(door.story(listened: l, place: 2500, words: nil))
        let shown = !bookMap(story, listened: l, place: 2500, edits: edits, words: nil).isEmpty
        #expect(gone.hasMap == shown, "list says map: \(gone.hasMap), page shows one: \(shown)")
    }

    @Test func withNoRoomForItsWordsTheyAreKeptOnceTheAudioIsGone() async throws {
        let lib = try Library(folder: r.root), book = r.book()
        try await r.add(lib, book)
        // Something in the way of the words, as no room would be.
        let maps = lib.map(for: book.id).deletingLastPathComponent(), folder = lib.folder(for: book.id)
        _ = try RemovedKeep.keep(book, from: folder, to: maps, place: 2500, marks: 0)
        for name in RemovedKeep.small { try FileManager.default.removeItem(at: maps.appending(path: name + RemovedKeep.packed)) }
        #expect(RemovedKeep.read(maps) != nil && RemovedKeep.unpacked(maps.appending(path: HeardWords.fileName)) == nil)
        #expect(RemovedKeep.pack(from: folder, to: maps) && RemovedKeep.unpacked(maps.appending(path: HeardWords.fileName)) != nil)
    }

    @Test func removedBooksAreReadOnceUntilTheyChange() async throws {
        let lib = try Library(folder: r.root), book = r.book(), marks = MarkStore(folder: r.root)
        try await r.add(lib, book)
        let mark = try await marks.press(book: book.id, place: 100, at: .now).mark
        try await lib.remove(book.id)
        _ = await lib.removedBooks()
        let before = await lib.removedRead
        #expect(await lib.removedBooks().first?.marks == 1)
        #expect(await lib.removedRead == before)
        try await marks.bin(mark.id, in: book.id, at: .now)
        #expect(await lib.removedBooks().first?.marks == 0)
    }

    @Test func nothingTypedGoesWithBothSwitchesOff() throws {
        let d = try m.door()
        var e = CastEdits()
        e.keep("My sister Wilma", at: 900, as: .person); e.keep("where dad died", at: 950, as: .place); e.setKind(try m.one("Marta Voss", d, at: 5_000).person, to: .thing)
        e.stamp(s.day(1), at: 1_000)
        let going = try #require(d.going(listened: m.heard(5_000), place: 5_000, words: nil, people: true, edits: e, now: s.day(9)))
        #expect(going.counts.namesWords == "2 names you gave and 1 fix")
        let off = String(decoding: try going.data(names: false, notes: false), as: UTF8.self), on = String(decoding: try going.data(names: true, notes: false), as: UTF8.self)
        #expect(!off.contains("Wilma") && !off.contains("dad") && on.contains("Wilma") && on.contains("dad"))
        // When each was written stays home.
        #expect(!on.contains(CastEdits.text(CastEdits.thousandths(s.day(1)))))
        let l = m.heard(5_000), all = bookMap(try #require(d.story(listened: l, place: 5_000, words: nil)), listened: l, place: 5_000, edits: e, words: nil)
        #expect(all.filter { going.isTyped($0.person) }.count == 2 && all.count > 2)
    }

    @Test func aMapWithAbsurdTextOrTooMuchOfItDoesNoHarm() throws {
        let long = String(repeating: "x", count: 100_000)
        func entry(_ i: Int, _ name: String) -> String { #"{"id":"name:A\#(i)","what":"name","value":{"of":"A\#(i)","name":"\#(name)"},"at":5}"# }
        let yours = ([entry(0, long)] + (1...6_000).map { entry($0, "B") }).joined(separator: ",")
        let j = #"{"format":"book-map","version":1,"book":{"title":"\#(long)","files":[{"fingerprint":"one"}]},"made":{"things":[]},"yours":[\#(yours)]}"#
        let sent = try #require(SentMap(Data(j.utf8)))
        #expect(sent.title.count == 200)
        let names = try s.receiver(Data(j.utf8)).edits(listened: m.heard(36_000), place: 20_000).names
        #expect(names["A0"] == nil && names.count == 1_000)
        #expect(SentMap(Data(count: SentMap.largest + 1)) == nil)
    }

    @Test func aFileFromANewerAppIsPutAsideBeforeItIsWrittenOver() throws {
        let newer = try JSONDecoder().decode(CastEdits.self, from: Data(#"{"version":2,"names":{"A":"B"},"moods":["grim"]}"#.utf8))
        #expect(newer.dropped == 1 && newer.names == ["A": "B"])
        #expect(try JSONDecoder().decode(CastEdits.self, from: JSONEncoder().encode(CastEdits())).dropped == 0)
        #expect(try JSONDecoder().decode(CastEdits.self, from: Data(#"{"names":{}}"#.utf8)).dropped == 0)
    }

    @Test func aLongTitleStillMakesAFile() {
        for title in [String(repeating: "Tide ", count: 80), String(repeating: "\u{6F6E}", count: 200), "", "///"] {
            #expect(MapDoor.fileName(for: title).utf8.count < 200 && MapDoor.fileName(for: title).count > 9)
        }
    }
}
