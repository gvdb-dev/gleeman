import Foundation
import Testing
@testable import GleemanKit

struct ReadAlongTests {
    private var book: Book { Book(title: "Walden", author: "Henry David Thoreau", narrator: "", files: [], chapters: [Chapter(title: "Walden", start: 0)], hasCover: false) }

    private func store() -> (ReadAlongStore, URL) {
        let root = URL.temporaryDirectory.appending(path: "read-along-\(UUID().uuidString)")
        return (ReadAlongStore { root.appending(path: $0.uuidString) }, root)
    }

    @Test func aBookSavedBeforeReadAlongStillOpens() throws {
        var walden = book
        var saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(walden)) as! [String: Any]
        saved["text"] = nil
        saved["readsAlong"] = nil
        let old = try JSONDecoder().decode(Book.self, from: JSONSerialization.data(withJSONObject: saved))
        #expect(old.text == nil && old.readsAlong == nil)
        walden.text = BookTextFile(name: "text.epub", added: Date(timeIntervalSince1970: 1_800_000_000), made: false)
        walden.readsAlong = true
        let back = try JSONDecoder().decode(Book.self, from: JSONEncoder().encode(walden))
        #expect(back.text?.name == "text.epub" && back.text?.made == false && back.readsAlong == true)
    }

    @Test func aChaptersMapIsKeptAndReadBack() async throws {
        let (first, root) = store(), id = UUID()
        let map = TextMap.make(heard: spoken(waldenPassage), text: BookText(text: waldenPassage))
        try await first.keep(map, chapter: 3, of: id)
        let again = ReadAlongStore { root.appending(path: $0.uuidString) }
        #expect(await again.map(id) == map)
        #expect(await again.chaptersDone(id) == [3])
    }

    @Test func aMapKeptBeforeWordsHadTheirOwnTimesIsLinedUpAgain() async throws {
        let (store, root) = store(), id = UUID()
        let folder = root.appending(path: id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"map":{"anchors":[{"time":1,"word":2},{"time":3,"word":9}],"seconds":3,"covered":2},"done":[0]}"#.utf8).write(to: folder.appending(path: "read-along.json"))
        #expect(await store.map(id) == nil)
        #expect(await store.chaptersDone(id).isEmpty)
    }

    @Test func twoChaptersMergeIntoOneMap() async throws {
        let (kept, _) = store(), id = UUID()
        let text = BookText(text: waldenPassage + "\n" + waldenSecond), first = TextWords.words(of: waldenPassage).count
        try await kept.keep(TextMap.make(heard: spoken(waldenSecond, from: 600), text: text, within: first..<text.words.count), chapter: 1, of: id)
        try await kept.keep(TextMap.make(heard: spoken(waldenPassage), text: text, within: 0..<first), chapter: 0, of: id)
        let map = try #require(await kept.map(id))
        #expect(map.word(atTime: 10.05) == 20 && map.word(atTime: 605.05) == first + 10)
        #expect(await kept.chaptersDone(id) == [0, 1])
    }

    @Test func aChapterWithNothingFoundIsStillDone() async throws {
        let (kept, _) = store(), id = UUID()
        try await kept.keep(TextMap(), chapter: 0, of: id)
        #expect(await kept.chaptersDone(id) == [0])
        #expect(await kept.map(id)?.anchors.isEmpty == true)
    }

    @Test func forgettingABooksTextForgetsItsMap() async throws {
        let (kept, _) = store(), id = UUID()
        try await kept.keep(TextMap.make(heard: spoken(waldenPassage), text: BookText(text: waldenPassage)), chapter: 0, of: id)
        try await kept.forget(id)
        #expect(await kept.map(id) == nil)
        #expect(await kept.chaptersDone(id).isEmpty)
    }

    @Test func theChapterBeingPlayedIsLinedUpFirstThenTheOnesAfter() {
        #expect(ReadAlongOrder.next(chapters: 5, done: [], playing: 2) == 2)
        #expect(ReadAlongOrder.next(chapters: 5, done: [2], playing: 2) == 3)
        #expect(ReadAlongOrder.next(chapters: 5, done: [2, 3, 4], playing: 2) == 1)
        #expect(ReadAlongOrder.next(chapters: 5, done: [1, 2, 3, 4], playing: 2) == 0)
        #expect(ReadAlongOrder.next(chapters: 5, done: [0, 1, 2, 3, 4], playing: 2) == nil)
    }

    @Test func aChapterIsCutIntoFiveMinutePieces() {
        #expect(ReadAlongOrder.pieces(of: 100...1000) == [100...400, 400...700, 700...1000])
        #expect(ReadAlongOrder.pieces(of: 0...650) == [0...300, 300...600, 600...650])
    }

    @Test func aShortChapterIsOnePiece() {
        #expect(ReadAlongOrder.pieces(of: 40...130) == [40...130])
        #expect(ReadAlongOrder.pieces(of: 40...40).isEmpty)
    }

    @Test func aMarkCoversTheSentencesSpokenInside() {
        let text = BookText(text: waldenSecond), map = TextMap.make(heard: spoken(waldenSecond), text: text)
        // "Our life is frittered away by detail." is the second sentence.
        let start = try! #require(map.time(atWord: text.sentences[1].lowerBound)), end = try! #require(map.time(atWord: text.sentences[1].upperBound - 1))
        #expect(text.sentences(markedBy: [start...end], map: map) == [1])
        #expect(text.sentences(markedBy: [0...end], map: map) == [0, 1])
    }

    @Test func aMarkOutsideTheMapCoversNothing() {
        let text = BookText(text: waldenSecond), map = TextMap.make(heard: spoken(waldenSecond, from: 100), text: text)
        #expect(text.sentences(markedBy: [5000...5030], map: map).isEmpty)
        #expect(text.sentences(markedBy: [], map: map).isEmpty)
    }

    @Test func howLongAPieceIsWaitedForFollowsThePhonesOwnPace() {
        // Not timed yet: a generous wait.
        #expect(ReadAlongOrder.patience(piece: 300, pace: nil) == 90)
        // A quick phone hears five minutes in three seconds, so twenty is plenty and a stall is soon seen.
        #expect(ReadAlongOrder.patience(piece: 300, pace: 92) == 20)
        // A slow one is given five times what it should need, and never more than three minutes.
        #expect(ReadAlongOrder.patience(piece: 300, pace: 10) == 150)
        #expect(ReadAlongOrder.patience(piece: 300, pace: 3) == 180)
    }
}
