import Foundation
import Testing
@testable import GleemanKit

struct WordsSavingTests {
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    @Test func theFirstWriteIsAtOnce() {
        #expect(WordsSaving.wait(lastWrite: nil, now: now, force: false, words: 5_000) == 0)
    }

    @Test func whileMakingTheWordsAreWrittenAtMostEveryTwoMinutes() {
        #expect(WordsSaving.wait(lastWrite: now - 3, now: now, force: false, words: 5_000) == 117)
        #expect(WordsSaving.wait(lastWrite: now - 120, now: now, force: false, words: 5_000) == 0)
        #expect(WordsSaving.wait(lastWrite: now - 600, now: now, force: false, words: 5_000) == 0)
    }

    @Test func anEndAPauseOrTheBackgroundWritesAtOnce() {
        #expect(WordsSaving.wait(lastWrite: now - 1, now: now, force: true, words: 300_000) == 0)
    }

    /// All of a book's words are one file: 13 MB for 200,000. A longer one is written less often, so an hour of listening writes about as much whatever the book.
    @Test func aLongBookIsWrittenLessOften() {
        #expect(WordsSaving.gap(words: 0) == 120 && WordsSaving.gap(words: 30_000) == 120)
        for words in [50_000, 100_000, 200_000, 280_000] {
            let anHour = 3600 / WordsSaving.gap(words: words) * Double(words) * 64
            #expect(anHour < 75_000_000 && anHour > 60_000_000)
        }
        // Never more than a quarter of an hour of words to find again.
        #expect(WordsSaving.gap(words: 900_000) == 900)
        #expect(WordsSaving.wait(lastWrite: now - 130, now: now, force: false, words: 200_000) == 510)
    }
}
