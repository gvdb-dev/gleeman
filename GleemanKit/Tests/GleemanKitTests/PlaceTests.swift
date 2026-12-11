import Foundation
import Testing
@testable import GleemanKit

struct PlaceTests {
    @Test func aPlaceSavedIsThereInANewStore() async throws {
        let folder = try emptyFolder(), book = UUID()
        let place = Place(seconds: 123.5, heard: [0...123.5], saved: Date(timeIntervalSince1970: 1000))
        try await PlaceStore(folder: folder).save(place, for: book)
        #expect(await PlaceStore(folder: folder).place(for: book) == place)
    }

    @Test func aBookNeverPlayedIsAtZero() async throws {
        let place = await PlaceStore(folder: try emptyFolder()).place(for: UUID())
        #expect(place.seconds == 0 && place.heard.isEmpty)
    }

    @Test func playingOnGrowsOneStretch() {
        var heard: [ClosedRange<Double>] = []
        for second in stride(from: 10.0, through: 20, by: 1) { hear(second, in: &heard) }
        #expect(heard == [10...20])
    }

    @Test func aJumpStartsASecond() {
        var heard: [ClosedRange<Double>] = []
        hear(10, in: &heard); hear(11, in: &heard); hear(500, in: &heard); hear(501, in: &heard)
        #expect(heard == [10...11, 500...501])
    }

    @Test func aJumpBackStartsASecondToo() {
        var heard: [ClosedRange<Double>] = []
        hear(100, in: &heard); hear(101, in: &heard); hear(40, in: &heard)
        #expect(heard == [100...101, 40...40])
    }
}

struct RulesTests {
    let chapters = [Chapter(title: "One", start: 0), Chapter(title: "Two", start: 100), Chapter(title: "Three", start: 250)]

    @Test func theChapterIsTheLastOneStarted() {
        #expect(chapterIndex(at: 0, in: chapters) == 0)
        #expect(chapterIndex(at: 99.9, in: chapters) == 0)
        #expect(chapterIndex(at: 100, in: chapters) == 1)
        #expect(chapterIndex(at: 9999, in: chapters) == 2)
        #expect(chapterIndex(at: -5, in: chapters) == 0)
    }

    @Test func aLongerPauseGoesFurtherBack() {
        #expect([59, 60, 3599, 3600, 86399, 86400].map { restartBack(pausedFor: $0) } == [0, 3, 3, 10, 10, 20])
    }

    @Test func restartNeverLeavesTheChapter() {
        #expect(restartPlace(from: 101, pausedFor: 86400, chapters: chapters) == 100)
        #expect(restartPlace(from: 200, pausedFor: 86400, chapters: chapters) == 180)
        #expect(restartPlace(from: 5, pausedFor: 3600, chapters: chapters) == 0)
        #expect(restartPlace(from: 200, pausedFor: 10, chapters: chapters) == 200)
    }

    @Test func theSoundFadesOverTheLastTwentySeconds() {
        #expect([30, 20, 10, 0, -1].map { sleepVolume(secondsLeft: $0) } == [1, 1, 0.5, 0, 0])
    }

    @Test func speedsRunFromHalfToThreeAndAHalf() {
        #expect(speeds.count == 61)
        #expect(speeds.first == 0.5 && speeds.last == 3.5)
        #expect(speeds.contains(1.25) && speeds.contains(1.2))
    }
}
