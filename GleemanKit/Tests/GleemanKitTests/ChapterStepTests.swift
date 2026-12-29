import Testing
@testable import GleemanKit

@Suite struct ChapterStepTests {
    @Test func aSwipeMovesATwentiethOfTheChapter() {
        #expect(chapterStep(from: 1000, start: 400, end: 2800, forward: true) == 1120)
        #expect(chapterStep(from: 1000, start: 400, end: 2800, forward: false) == 880)
    }

    @Test func aShortChapterMovesFifteenSeconds() {
        #expect(chapterStep(from: 30, start: 0, end: 60, forward: true) == 45)
        #expect(chapterStep(from: 30, start: 0, end: 60, forward: false) == 15)
    }

    @Test func itStaysInTheChapter() {
        #expect(chapterStep(from: 2790, start: 400, end: 2800, forward: true) == 2799)
        #expect(chapterStep(from: 410, start: 400, end: 2800, forward: false) == 400)
    }

    @Test func atTheEndsItGoesNowhere() {
        #expect(chapterStep(from: 2799.5, start: 400, end: 2800, forward: true) == nil)
        #expect(chapterStep(from: 400, start: 400, end: 2800, forward: false) == nil)
        #expect(chapterStep(from: 0, start: 0, end: 0, forward: true) == nil)
    }
}
