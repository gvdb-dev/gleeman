import Foundation
import Testing
@testable import GleemanKit

@Suite struct PlayerLineTests {
    private let chapter = PlayerLine(whole: false, chapter: 1000...1600, length: 10_000)
    private let whole = PlayerLine(whole: true, chapter: 1000...1600, length: 10_000)

    @Test func theChapterIsTheUsualLine() {
        #expect(chapter.fraction(of: 1150) == 0.25)
        #expect(chapter.place(at: 0.5) == 1300)
        #expect(chapter.holds(1599) && !chapter.holds(1600) && !chapter.holds(999))
    }

    @Test func theWholeBookRunsFromItsStartToItsEnd() {
        #expect(whole.fraction(of: 1000) == 0.1)
        #expect(whole.place(at: 0.5) == 5000)
        #expect(whole.holds(9_999) && whole.holds(0))
    }

    @Test func aFractionStaysOnTheLine() {
        #expect(chapter.fraction(of: 10) == 0)
        #expect(whole.fraction(of: 99_999) == 1)
        #expect(chapter.place(at: -1) == 1000)
        #expect(whole.place(at: 4) == 10_000)
    }

    /// A book not measured yet has no length: the line is empty and nothing is divided by nothing.
    @Test func aBookWithoutALengthIsAtItsStart() {
        let none = PlayerLine(whole: true, chapter: 0...0, length: 0)
        #expect(none.fraction(of: 0) == 0)
        #expect(none.fraction(of: .nan) == 0)
    }

    /// Over a whole book a twentieth would be the better part of an hour, so a swipe moves as it does in the chapter.
    @Test func aSwipeOverTheWholeBookMovesAsInTheChapterAndCrossesIntoTheNext() {
        #expect(whole.step(from: 1300, forward: true) == 1330)
        #expect(whole.step(from: 1590, forward: true) == 1620)
        #expect(whole.step(from: 1010, forward: false) == 980)
        #expect(whole.step(from: 0, forward: false) == nil)
        #expect(whole.step(from: 9_999, forward: true) == nil)
        #expect(chapter.step(from: 1590, forward: true) == 1599)
    }

    @Test func thePercentageSaysWhatItIsOf() {
        #expect(bookPercentWords(0.236) == "23% of the book")
        #expect(bookPercentWords(1.4) == "100% of the book")
        #expect(bookPercentWords(.nan) == "0% of the book")
    }
}

@Suite struct HeadsetPressTests {
    @Test func aPressChangesTheChapterUnlessSkippingIsChosen() {
        #expect(headsetPress(forward: true, marks: false, skips: false, carPlay: false) == .chapter)
        #expect(headsetPress(forward: false, marks: false, skips: false, carPlay: false) == .chapter)
        #expect(headsetPress(forward: true, marks: false, skips: true, carPlay: false) == .skip)
        #expect(headsetPress(forward: false, marks: false, skips: true, carPlay: false) == .skip)
    }

    @Test func nextStillMakesAMarkForThoseWhoChoseThat() {
        #expect(headsetPress(forward: true, marks: true, skips: true, carPlay: false) == .mark)
        #expect(headsetPress(forward: false, marks: true, skips: true, carPlay: false) == .skip)
        #expect(headsetPress(forward: true, marks: true, skips: false, carPlay: true) == .mark)
    }

    @Test func theCarKeepsChangingChapter() {
        #expect(headsetPress(forward: true, marks: false, skips: true, carPlay: true) == .chapter)
        #expect(headsetPress(forward: false, marks: true, skips: true, carPlay: true) == .chapter)
    }
}
