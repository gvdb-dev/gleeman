import Foundation
import Testing
@testable import GleemanKit

struct MarksTests {
    let book = UUID(), start = Date(timeIntervalSince1970: 1_000_000)

    @Test func aPressIsOnDiskWhenItReturns() async throws {
        let folder = try emptyFolder()
        let made = try await MarkStore(folder: folder).press(book: book, place: 100, at: start)
        #expect(made.isNew)
        #expect(try await MarkStore(folder: folder).marks(for: book) == [made.mark])
    }

    @Test func aMarkCoversTheHalfMinuteBefore() async throws {
        let mark = try await MarkStore(folder: try emptyFolder()).press(book: book, place: 100, at: start).mark
        #expect(mark.start == 70 && mark.end == 100 && mark.pressed == 100)
        #expect(mark.text == "" && mark.textFrom == .none && !mark.reviewed && mark.binned == nil)
    }

    @Test func aMarkNeverStartsBeforeTheBook() async throws {
        let mark = try await MarkStore(folder: try emptyFolder()).press(book: book, place: 12, at: start).mark
        #expect(mark.start == 0 && mark.end == 12)
    }

    @Test func twoPressesWithinFiveSecondsAreOneMark() async throws {
        let store = MarkStore(folder: try emptyFolder())
        let first = try await store.press(book: book, place: 100, at: start)
        let second = try await store.press(book: book, place: 104.9, at: start.addingTimeInterval(4.9))
        #expect(!second.isNew && second.mark.id == first.mark.id)
        #expect(second.mark.start == 70 && second.mark.end == 104.9)
        #expect(try await store.marks(for: book).count == 1)
    }

    @Test func pressesMoreThanFiveSecondsApartAreTwo() async throws {
        let store = MarkStore(folder: try emptyFolder())
        _ = try await store.press(book: book, place: 100, at: start)
        #expect(try await store.press(book: book, place: 105.1, at: start.addingTimeInterval(5.1)).isNew)
        #expect(try await store.marks(for: book).count == 2)
    }

    @Test func aPressOnAnotherBookIsItsOwnMark() async throws {
        let store = MarkStore(folder: try emptyFolder()), other = UUID()
        _ = try await store.press(book: book, place: 100, at: start)
        #expect(try await store.press(book: other, place: 100, at: start.addingTimeInterval(1)).isNew)
        #expect(try await store.marks(for: other).count == 1)
    }

    @Test func marksComeInTheOrderOfTheBook() async throws {
        let store = MarkStore(folder: try emptyFolder())
        _ = try await store.press(book: book, place: 500, at: start)
        _ = try await store.press(book: book, place: 100, at: start.addingTimeInterval(60))
        #expect(try await store.marks(for: book).map(\.end) == [100, 500])
    }

    @Test func aBinnedMarkCanComeBack() async throws {
        let store = MarkStore(folder: try emptyFolder())
        let mark = try await store.press(book: book, place: 100, at: start).mark
        try await store.bin(mark.id, in: book, at: start)
        #expect(try await store.marks(for: book).isEmpty)
        #expect(try await store.binned(for: book).map(\.id) == [mark.id])
        try await store.restore(mark.id, in: book)
        #expect(try await store.marks(for: book).map(\.id) == [mark.id])
    }

    @Test func theBinIsEmptiedAfterThirtyDaysAndRemembersWhat() async throws {
        let folder = try emptyFolder(), store = MarkStore(folder: folder), day = 86400.0
        let old = try await store.press(book: book, place: 100, at: start).mark
        let recent = try await store.press(book: book, place: 900, at: start.addingTimeInterval(60)).mark
        try await store.bin(old.id, in: book, at: start)
        try await store.bin(recent.id, in: book, at: start.addingTimeInterval(2 * day))
        try await store.emptyBin(now: start.addingTimeInterval(31 * day))
        #expect(try await store.binned(for: book).map(\.id) == [recent.id])
        #expect(try await MarkStore(folder: folder).deleted(for: book) == [old.id])
    }

    @Test func updatingSetsChanged() async throws {
        let store = MarkStore(folder: try emptyFolder())
        let mark = try await store.press(book: book, place: 100, at: start).mark
        try await store.update(mark.id, in: book) { $0.note = "Use this" }
        let after = try #require(try await store.marks(for: book).first)
        #expect(after.note == "Use this" && after.changed > mark.changed)
    }

    @Test func wordlessFindsOnlyMarksWithoutText() async throws {
        let store = MarkStore(folder: try emptyFolder())
        let with = try await store.press(book: book, place: 100, at: start).mark
        let without = try await store.press(book: UUID(), place: 100, at: start.addingTimeInterval(60)).mark
        try await store.update(with.id, in: book) { $0.text = "words"; $0.textFrom = .phone }
        #expect(await store.wordless(since: start.addingTimeInterval(-1)).map(\.id) == [without.id])
        #expect(await store.wordless(since: start.addingTimeInterval(3600)).isEmpty)
    }

    // MARK: Kept in step with another device

    private func one(_ note: String = "", id: UUID = UUID()) -> Mark {
        Mark(id: id, book: book, start: 70, end: 100, pressed: 100, text: "", textFrom: .none, note: note, made: start, changed: start, reviewed: false, binned: nil)
    }

    @Test func aReceivedMarkIsWrittenAsItIs() async throws {
        let store = MarkStore(folder: try emptyFolder()), mark = one("Theirs")
        #expect(try await store.receive([MarkNews(id: mark.id, was: nil, now: mark, at: start)], in: book) == [mark.id])
        #expect(try await store.marks(for: book) == [mark])
        var later = mark
        later.note = "Theirs, longer"
        #expect(try await store.receive([MarkNews(id: mark.id, was: mark, now: later, at: start)], in: book) == [mark.id])
        #expect(try await store.marks(for: book) == [later])
    }

    @Test func aReceivedMarkDoesNotCoverANewerChangeHere() async throws {
        let store = MarkStore(folder: try emptyFolder()), mark = one()
        _ = try await store.receive([MarkNews(id: mark.id, was: nil, now: mark, at: start)], in: book)
        try await store.update(mark.id, in: book) { $0.note = "Mine" }
        var theirs = mark
        theirs.note = "Theirs"
        #expect(try await store.receive([MarkNews(id: mark.id, was: mark, now: theirs, at: start), MarkNews(id: mark.id, was: mark, now: nil, at: start)], in: book).isEmpty)
        #expect(try await store.marks(for: book).map(\.note) == ["Mine"])
    }

    @Test func anEmptiedMarkGoesAndIsRemembered() async throws {
        let store = MarkStore(folder: try emptyFolder()), mark = one(), when = start.addingTimeInterval(9)
        _ = try await store.receive([MarkNews(id: mark.id, was: nil, now: mark, at: start)], in: book)
        #expect(try await store.receive([MarkNews(id: mark.id, was: mark, now: nil, at: when)], in: book) == [mark.id])
        let all = try await store.all(for: book)
        #expect(all.marks.isEmpty && all.deleted == [mark.id: when])
        // And it can come back whole, from the device that still has it.
        _ = try await store.receive([MarkNews(id: mark.id, was: nil, now: mark, at: start)], in: book)
        let back = try await store.all(for: book)
        #expect(back.marks == [mark] && back.deleted.isEmpty)
    }

    @Test func foundWordsAreNoChangeByTheListener() async throws {
        let store = MarkStore(folder: try emptyFolder()), mark = try await store.press(book: book, place: 100, at: start).mark
        try await store.update(mark.id, in: book, byListener: false) { $0.text = "Words"; $0.textFrom = .phone }
        let after = try #require(try await store.marks(for: book).first)
        #expect(after.text == "Words" && after.changed == mark.changed)
    }

    @Test func binningIsNoChangeAndPuttingBackIs() async throws {
        let store = MarkStore(folder: try emptyFolder()), mark = try await store.press(book: book, place: 100, at: start).mark, when = start.addingTimeInterval(60)
        try await store.bin(mark.id, in: book, at: when)
        let gone = try #require(try await store.binned(for: book).first)
        #expect(gone.binned == when && gone.changed == mark.changed)
        try await store.restore(mark.id, in: book)
        let back = try #require(try await store.marks(for: book).first)
        #expect(back.binned == nil && back.changed > when)
    }

    @Test func whenEachBooksMarksWereLastWrittenIsKnownWithoutReadingThem() async throws {
        let store = MarkStore(folder: try emptyFolder())
        #expect(await store.stamps().isEmpty)
        let mark = try await store.press(book: book, place: 100, at: start).mark
        let first = await store.stamps(), again = await store.stamps()
        #expect(Array(first.keys) == [book] && first == again)
        try await store.update(mark.id, in: book) { $0.note = "x" }
        let after = await store.stamps()
        #expect(try #require(after[book]) > first[book]!)
    }

    @Test func aBrokenMarksFileIsNotOverwritten() async throws {
        let folder = try emptyFolder(), file = folder.appending(path: "Marks/\(book.uuidString).json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{".utf8).write(to: file)
        let store = MarkStore(folder: folder)
        await #expect(throws: MarkError.unreadable) { try await store.press(book: book, place: 100, at: start) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "{")
    }
}

struct MarkWordsTests {
    /// Sentences of five words, a word every two seconds, beginning at the times given.
    func words(sentencesAt starts: [Double], closing: String = ".") -> [TimedWord] {
        starts.flatMap { start in
            (0..<5).map { TimedWord(text: $0 == 4 ? "end\(closing)" : "word", start: start + Double($0) * 2, end: start + Double($0) * 2 + 1) }
        }
    }

    @Test func theMarkStartsAtTheSentenceBefore() {
        #expect(markStart(pressed: 100, words: words(sentencesAt: [50, 62, 75])) == 62)
    }

    @Test func aSentenceBeginningExactlyThirtySecondsBackIsUsed() {
        #expect(markStart(pressed: 100, words: words(sentencesAt: [58, 70, 82])) == 70)
    }

    /// "A mark keeps the last 15 s" did nothing up to 1.1.1: every mark went back 30 or more.
    @Test(arguments: [(15.0, 82.0), (30, 62), (45, 50), (60, 38)]) func aMarkGoesBackAsFarAsItWasSet(length: Double, begins: Double) async throws {
        let store = MarkStore(folder: try emptyFolder())
        let mark = try await store.press(book: UUID(), place: 100, at: .now, length: length).mark
        #expect(markStart(pressed: mark.pressed, words: words(sentencesAt: [26, 38, 50, 62, 75, 82, 90]), length: mark.reach) == begins)
    }

    @Test func pressedTwiceItStillBeginsWhereTheFirstPressAsked() async throws {
        let store = MarkStore(folder: try emptyFolder()), book = UUID(), now = Date.now
        _ = try await store.press(book: book, place: 100, at: now, length: 15)
        let mark = try await store.press(book: book, place: 104, at: now.addingTimeInterval(4), length: 15).mark
        #expect(markStart(pressed: mark.pressed, words: words(sentencesAt: [62, 75, 85, 88]), length: mark.reach) == 85)
    }

    @Test(arguments: [15.0, 30, 60]) func pressedAgainAfterSkippingBackItTakesInWhatLedUpToThatToo(length: Double) async throws {
        let store = MarkStore(folder: try emptyFolder()), book = UUID(), now = Date.now
        _ = try await store.press(book: book, place: 100, at: now, length: length)
        let mark = try await store.press(book: book, place: 72, at: now.addingTimeInterval(3), length: length).mark
        #expect(mark.start == 72 - length && mark.end == 100 && mark.reach == length)
    }

    @Test func withNoEarlySentenceItStartsAtTheFirstWord() {
        #expect(markStart(pressed: 100, words: words(sentencesAt: [80, 90])) == 80)
    }

    @Test func withNoWordsItIsThirtySecondsBack() {
        #expect(markStart(pressed: 100, words: []) == 70)
        #expect(markStart(pressed: 12, words: []) == 0)
    }

    @Test func aClosingQuoteStillEndsASentence() {
        #expect(markStart(pressed: 100, words: words(sentencesAt: [50, 62, 75], closing: "?\u{201D}")) == 62)
    }

    @Test func aWordInsideASentenceIsNotAStart() {
        let run = (0..<30).map { TimedWord(text: "word", start: 55 + Double($0), end: 55.5 + Double($0)) }
        #expect(markStart(pressed: 100, words: run) == 55)
    }

    @Test func textJoinsTheWordsInRange() {
        let all = [TimedWord(text: "Before.", start: 1, end: 2), TimedWord(text: "The", start: 10, end: 11), TimedWord(text: "cost", start: 11, end: 12), TimedWord(text: "after", start: 30, end: 31)]
        #expect(text(of: all, from: 10, to: 20) == "The cost")
    }

    private func line(_ text: String, from start: Double) -> [TimedWord] {
        text.split(separator: " ").enumerated().map { TimedWord(text: String($1), start: start + Double($0), end: start + Double($0) + 0.5) }
    }

    @Test func theMarkRunsOnToTheEndOfTheSentenceBeingSpoken() {
        let words = line("We stumble over one another, and I think that we thus lose respect. Then more.", from: 90)
        // Pressed on "I" (96): the sentence ends on "respect.", spoken 102 to 102.5.
        #expect(markEnd(pressed: 96.2, words: words) == 102.5)
    }

    @Test func aPressBetweenSentencesAddsNothing() {
        let words = line("It ends here. Next one starts.", from: 90)
        // "here." is spoken from 92 to 92.5; pressed at 92.7, before "Next".
        #expect(markEnd(pressed: 92.7, words: words) == 92.5)
    }

    @Test func aPressOnTheLastWordOfASentenceKeepsThatWord() {
        let words = line("It ends here. Next one.", from: 90)
        #expect(markEnd(pressed: 92.3, words: words) == 92.5)
    }

    @Test func aSentenceRunningOnPastTwentySecondsIsCutAtTheNextComma() {
        let long = (0..<40).map { "word" + ($0 == 6 ? "," : "") }.joined(separator: " ") + " end."
        let words = line(long, from: 90)
        #expect(markEnd(pressed: 92, words: words) == 96.5)
    }

    @Test func withNoEndOrCommaWithinTwentySecondsItStopsAtThePress() {
        let words = line(Array(repeating: "word", count: 40).joined(separator: " "), from: 90)
        #expect(markEnd(pressed: 92, words: words) == 92)
    }

    @Test func withNoWordsItStopsAtThePress() {
        #expect(markEnd(pressed: 92, words: []) == 92)
    }

    @Test func aFileThatCannotBeReadDoesNotKeepTheBinOfTheOthers() async throws {
        let folder = try emptyFolder(), store = MarkStore(folder: folder), start = Date(timeIntervalSince1970: 0)
        var books: [UUID] = []
        for _ in 0..<6 {
            let book = UUID(), mark = try await store.press(book: book, place: 100, at: start).mark
            try await store.bin(mark.id, in: book, at: start)
            books.append(book)
        }
        for _ in 0..<3 { try Data("{".utf8).write(to: folder.appending(path: "Marks/\(UUID().uuidString).json")) }
        try await store.emptyBin(now: start.addingTimeInterval(31 * 86_400))
        for book in books { #expect(try await store.binned(for: book).isEmpty) }
    }

    @Test func forgettingABookTakesAllItsMarks() async throws {
        let store = MarkStore(folder: try emptyFolder()), book = UUID(), other = UUID()
        _ = try await store.press(book: book, place: 100, at: .now)
        _ = try await store.press(book: other, place: 100, at: .now)
        try await store.forget(book)
        #expect(try await store.marks(for: book).isEmpty)
        #expect(try await store.marks(for: other).count == 1)
    }
}

struct MarkWhilePausedTests {
    @Test func aPressFromOutsideTheAppNeedsTheBookPlaying() {
        #expect(MarkPress.allowed(inApp: false, playing: true))
        #expect(!MarkPress.allowed(inApp: false, playing: false))
    }

    @Test func theAppsOwnButtonMarksWhilePaused() {
        // The book is in front of the listener, so a paused mark there is meant.
        #expect(MarkPress.allowed(inApp: true, playing: false))
    }
}
