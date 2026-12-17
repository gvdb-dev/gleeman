import Foundation
import Testing
@testable import GleemanKit

struct WordsSavingTests {
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    @Test func theFirstWriteIsAtOnce() {
        #expect(WordsSaving.wait(lastWrite: nil, now: now, force: false) == 0)
    }

    @Test func whileMakingTheWordsAreWrittenAtMostEveryTwoMinutes() {
        #expect(WordsSaving.wait(lastWrite: now - 3, now: now, force: false) == 117)
        #expect(WordsSaving.wait(lastWrite: now - 120, now: now, force: false) == 0)
        #expect(WordsSaving.wait(lastWrite: now - 600, now: now, force: false) == 0)
    }

    @Test func anEndAPauseOrTheBackgroundWritesAtOnce() {
        #expect(WordsSaving.wait(lastWrite: now - 1, now: now, force: true) == 0)
    }
}
