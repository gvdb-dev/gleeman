import Foundation
import Testing
@testable import GleemanKit

@Suite struct TrimmingTests {
    /// Ten words, each a second long, from 100 seconds in: w0 at 100 to w9 at 109.
    private let words = (0..<10).map { TimedWord(text: "w\($0)", start: 100 + Double($0), end: 101 + Double($0)) }

    private func mark(start: Double, end: Double, pressed: Double? = nil, text: String = "", from: TextSource = .none) -> Mark {
        Mark(id: UUID(), book: UUID(), start: start, end: end, pressed: pressed ?? end, text: text, textFrom: from, note: "",
             made: .now, changed: .now, reviewed: false, binned: nil)
    }

    @Test func opensOnTheWordsTheMarkHolds() throws {
        // A fresh mark ends where Mark was pressed, which can be in the middle of a word.
        let trim = try #require(WordTrim(words: words, start: 102, end: 106.4))
        #expect(trim.first == 2)
        #expect(trim.last == 6)
        #expect(trim.text == "w2 w3 w4 w5 w6")
        #expect(trim.start == 102)
        #expect(trim.end == 107)
    }

    @Test func opensAgainOnTheSameWordsAfterATrim() throws {
        var trim = try #require(WordTrim(words: words, start: 102, end: 106.4))
        trim.moveStart(to: 4)
        trim.moveEnd(to: 5)
        // The end is now the end of a word, which is also the start of the next.
        let again = try #require(WordTrim(words: words, start: trim.start, end: trim.end))
        #expect(again.text == "w4 w5")
    }

    @Test func aStartHeardALittleDifferentlyStillFindsItsWord() throws {
        let trim = try #require(WordTrim(words: words, start: 102.1, end: 106))
        #expect(trim.first == 2)
    }

    @Test func noWordsInTheMarkOpensNothing() {
        #expect(WordTrim(words: words, start: 200, end: 230) == nil)
        #expect(WordTrim(words: [], start: 100, end: 105) == nil)
    }

    @Test func anEndCannotPassTheOther() throws {
        var trim = try #require(WordTrim(words: words, start: 102, end: 106.4))
        trim.moveStart(to: 9)
        #expect(trim.first == 6)
        trim.moveEnd(to: 0)
        #expect(trim.last == 6)
        #expect(trim.text == "w6")
        trim.moveStart(to: -4)
        #expect(trim.first == 0)
        trim.moveEnd(to: 40)
        #expect(trim.last == 9)
    }

    @Test func aTapMovesTheNearerEnd() throws {
        var trim = try #require(WordTrim(words: words, start: 103, end: 106.4))
        trim.tap(1)
        #expect(trim.first == 1)
        trim.tap(8)
        #expect(trim.last == 8)
        trim.tap(3)
        #expect((trim.first, trim.last) == (3, 8))
        trim.tap(7)
        #expect((trim.first, trim.last) == (3, 7))
        // Half way between the two, the end moves: cutting a tail is the commoner wish.
        trim.tap(5)
        #expect((trim.first, trim.last) == (3, 5))
    }

    @Test func saysWhichWordsWereLetGo() throws {
        var trim = try #require(WordTrim(words: words, start: 102, end: 106.4))
        trim.moveStart(to: 4)
        #expect(trim.wasKept(3))
        #expect(!trim.wasKept(4))
        #expect(!trim.wasKept(1))
        #expect(trim.changed)
    }

    @Test func widerWordsKeepTheSameStretch() throws {
        var trim = try #require(WordTrim(words: Array(words[2...7]), start: 102, end: 106.4))
        trim.moveStart(to: 2)
        let before = trim.text
        trim.widen(to: words)
        #expect(trim.text == before)
        #expect(trim.wasKept(2))
        #expect(trim.words.count == 10)
    }

    @Test func aTrimmedMarkTakesTheNewWordsAndIsKept() throws {
        var trim = try #require(WordTrim(words: words, start: 102, end: 106.4))
        trim.moveStart(to: 4)
        let book = mark(start: 102, end: 106.4, text: "The book's wording.", from: .book)
        let done = trim.applied(to: book)
        #expect(done.start == 104)
        #expect(done.end == 107)
        #expect(done.text == "w4 w5 w6")
        #expect(done.textFrom == .phone)
        #expect(done.reviewed)
        #expect(done.trimmed == true)
        #expect(done.pressed == 106.4)
    }

    @Test func correctedWordsAreLeftAlone() throws {
        var trim = SecondTrim(mark: mark(start: 100, end: 130, text: "As I wrote it.", from: .edited), limits: 0...1000)
        trim.moveStart(to: 110)
        let done = trim.applied(to: mark(start: 100, end: 130, text: "As I wrote it.", from: .edited))
        #expect(done.text == "As I wrote it.")
        #expect(done.textFrom == .edited)
        #expect(done.start == 110)
        #expect(done.reviewed)
        #expect(done.trimmed == true)
    }

    @Test func secondsKeepWithinLimitsAndAtLeastOne() {
        var trim = SecondTrim(mark: mark(start: 100, end: 130), limits: 90...140)
        trim.moveStart(to: 50)
        #expect(trim.start == 90)
        trim.moveEnd(to: 500)
        #expect(trim.end == 140)
        trim.moveStart(to: 200)
        #expect(trim.start == 139)
        trim.moveEnd(to: 0)
        #expect(trim.end == 140)
        trim.moveEnd(to: 139.2)
        #expect(trim.end == 140)
        #expect(trim.changed)
    }

    @Test func aMarkGrowsNoFurtherThanTwoMinutesFromThePress() {
        #expect(trimLimits(pressed: 500, fileStart: 0, fileEnd: 3000) == 380...620)
        #expect(trimLimits(pressed: 60, fileStart: 0, fileEnd: 100) == 0...100)
        // In a book of several files a mark stays in the file it was pressed in.
        #expect(trimLimits(pressed: 1010, fileStart: 1000, fileEnd: 1500) == 1000...1130)
    }

    @Test func marksWrittenBeforeTrimmingStillRead() throws {
        let old = #"{"id":"6F1E1A2C-0000-4000-8000-000000000001","book":"6F1E1A2C-0000-4000-8000-000000000002","start":1,"end":2,"pressed":2,"text":"","textFrom":"none","note":"","made":0,"changed":0,"reviewed":false}"#
        let read = try JSONDecoder().decode(Mark.self, from: Data(old.utf8))
        #expect(read.trimmed == nil)
    }
}
