import Foundation
import Testing
@testable import GleemanKit

struct StoryRebuildTests {
    func due(_ ask: StoryRebuild.Ask, since: Double? = nil, newListened: Int = 0, doneListened: Bool = false, newAll: Int = 0, doneAny: Bool = false,
             fewer: Bool = false, older: Bool = false) -> Bool {
        StoryRebuild.due(ask, sinceLast: since, newListened: newListened, doneListened: doneListened, newAll: newAll, doneAny: doneAny, fewer: fewer, older: older)
    }

    @Test func whileMakingItWaitsForTwoThousandListenedWordsOrAListenedChapter() {
        #expect(!due(.piece, newListened: 1999, newAll: 50_000, doneAny: true))
        #expect(due(.piece, newListened: 2000))
        #expect(due(.piece, doneListened: true))
    }

    @Test func whileMakingItIsMadeAtMostEveryTenMinutes() {
        #expect(!due(.piece, since: 60, newListened: 9000))
        #expect(!due(.piece, since: 599, doneListened: true))
        #expect(!due(.piece, since: 30, fewer: true))
        #expect(due(.piece, since: 600, newListened: 2000))
        // Not made since the app started: no wait.
        #expect(due(.piece, since: nil, newListened: 2000))
    }

    @Test func whenTheMakingEndsAnyNewWordsAreEnough() {
        #expect(due(.ended, since: 5, newAll: 1))
        #expect(due(.ended, since: 5, doneAny: true))
        #expect(due(.ended, since: 5, fewer: true))
        #expect(due(.ended, since: 5, older: true))
        #expect(!due(.ended, since: 5000))
    }

    func words(_ starts: [Double]) -> [TimedWord] { starts.map { TimedWord(text: "w", start: $0, end: $0 + 0.3) } }

    @Test func newWordsAreThoseOutsideWhatTheStoryWasMadeFrom() {
        let all = words([1, 2, 3, 101, 102, 201, 202, 203])
        // Made from 0...100: five are new, two of them inside what was listened to.
        #expect(StoryRebuild.newWords(all, madeOver: [0...100], madeFrom: 3) == 5)
        #expect(StoryRebuild.newWords(all, madeOver: [0...100], madeFrom: 3, inside: [100...150]) == 2)
        // A story from before the stretches were kept counts by number.
        #expect(StoryRebuild.newWords(all, madeOver: nil, madeFrom: 3) == 5)
    }

    @Test func aChapterDoneCountsInsideWhatWasListenedTo() {
        let chapters = [Chapter(title: "1", start: 0), Chapter(title: "2", start: 100), Chapter(title: "3", start: 200)]
        #expect(StoryRebuild.chapterDone([2], chapters: chapters, duration: 300, inside: nil))
        #expect(!StoryRebuild.chapterDone([2], chapters: chapters, duration: 300, inside: [0...150]))
        #expect(StoryRebuild.chapterDone([1, 2], chapters: chapters, duration: 300, inside: [0...150]))
        #expect(!StoryRebuild.chapterDone([], chapters: chapters, duration: 300, inside: nil))
    }

    @Test func aStoryKeepsWhatItWasMadeOver() throws {
        var story = Story(people: [], scenes: [], links: [], kind: .undecided, madeFrom: 3, music: false)
        story.madeOver = [0...100]
        let back = try JSONDecoder().decode(Story.self, from: JSONEncoder().encode(story))
        #expect(back.madeOver == [0...100])
    }
}
