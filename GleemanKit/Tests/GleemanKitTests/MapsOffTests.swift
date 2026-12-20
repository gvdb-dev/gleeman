import Foundation
import Testing
@testable import GleemanKit

/// Book maps turned off in Settings: nobody is looked for, nothing already made is lost, and Previously still knows the book.
@Suite struct MapsOffTests {
    private func said(_ text: String, at start: Double) -> [TimedWord] {
        text.split(separator: " ").enumerated().map { TimedWord(text: String($1), start: start + Double($0) * 0.4, end: start + Double($0) * 0.4 + 0.3) }
    }
    private var words: [TimedWord] {
        said("Marta lit the lamp and sat down.", at: 0) + said("Elias came in from the rain at last.", at: 60) + said("Nobody spoke until the tide had turned.", at: 120)
    }
    private let chapters = [Chapter(title: "One", start: 0), Chapter(title: "Two", start: 100)]

    @Test func theFirstMeasureOfMusicIsKeptWithNobodyInIt() throws {
        let kept = try #require(Story.keepingMusic(old: nil, music: true, measured: true))
        #expect(kept.music && kept.musicMeasured && kept.people.isEmpty && kept.kind == .undecided)
        // Every word is still new to it, so the people are looked for once maps are on again.
        let new = StoryRebuild.newWords(words, madeOver: kept.madeOver, madeFrom: kept.madeFrom)
        #expect(new == words.count)
        #expect(StoryRebuild.due(.ended, sinceLast: nil, newListened: 0, doneListened: false, newAll: new, doneAny: false, fewer: words.count < kept.madeFrom, older: kept.version < Story.currentVersion))
    }

    @Test func aStoryMadeBeforeKeepsItsPeople() throws {
        var old = Story.build(words: words, hits: StoryNames.hits(in: StoryNames.lines(words)), chapters: chapters, music: false)
        old.madeOver = [0...130]
        let kept = try #require(Story.keepingMusic(old: old, music: true, measured: true))
        #expect(kept.people == old.people && kept.scenes == old.scenes && kept.madeFrom == old.madeFrom && kept.madeOver == old.madeOver)
        #expect(kept.music && kept.musicMeasured)
    }

    @Test func nothingIsWrittenWithNothingNewToSay() {
        let measured = Story(people: [], scenes: [], links: [], kind: .on, madeFrom: 4, music: true, musicMeasured: true)
        #expect(Story.keepingMusic(old: measured, music: true, measured: true) == nil)
        #expect(Story.keepingMusic(old: nil, music: false, measured: false) == nil)
    }

    @Test func aRemovedBookDoesNotTellOfItsMap() {
        let book = Book(title: "Tide Tables", author: "M. R. Halloran", narrator: "", files: [], chapters: [Chapter(title: "Chapter 1", start: 0)], hasCover: false)
        let gone = RemovedBook(book: book, removed: .now, place: 0, hasMap: true)
        #expect(gone.words() == "Book map")
        #expect(gone.words(maps: false) == "")
    }

    @Test func theLinesFromEarlierScenesStay() {
        // Someone found while maps were on still tells the storylines apart; nobody is named.
        var words: [TimedWord] = []
        for i in 0..<5 { words += said("Then Marta Voss lit the lamp for Elias Voss. She asked Marta Voss nothing more.", at: Double(i) * 60) }
        let old = Story.build(words: words, hits: StoryNames.hits(in: StoryNames.lines(words)), chapters: chapters, music: false)
        #expect(!old.people.isEmpty)
        let story = Story.scenesOnly(words: words, chapters: chapters, music: false, people: old.people)
        #expect(story.scenes == old.scenes)
        var heard = Listened()
        heard.add(from: 0, to: 290)
        let up = catchUp(story: story, words: words, listened: heard, place: 290, log: PlayLog(), chapters: chapters, away: 90_000, castOn: false)
        #expect(!up.cues.isEmpty)
        #expect(up.cues.allSatisfy { $0.names.isEmpty })
    }

    @Test func thePlaceIsStillInItsScene() {
        let story = Story.scenesOnly(words: words, chapters: chapters, music: false)
        #expect(story.people.isEmpty && story.links.isEmpty)
        #expect(story.scenes.map(\.start) == [0, 60, 120])
        var heard = Listened()
        heard.add(from: 0, to: 125)
        let up = catchUp(story: story, words: words, listened: heard, place: 122, log: PlayLog(), chapters: chapters, away: 90_000, castOn: false)
        #expect(up.sceneReplay?.lowerBound == 120)
        #expect(up.lastPeople.isEmpty && up.changed.isEmpty && up.replay != nil && !up.lastLines.isEmpty)
        // With music under the voice the scenes are the chapters, as they are with maps on.
        #expect(Story.scenesOnly(words: words, chapters: chapters, music: true).scenes.map(\.start) == [0, 100])
    }
}
