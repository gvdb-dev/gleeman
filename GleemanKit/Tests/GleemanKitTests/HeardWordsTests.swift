import Foundation
import Testing
@testable import GleemanKit

struct HeardWordsTests {
    @Test func wordsFromTheAudioAreTheirOwnText() {
        let text = BookText(heard: spoken(waldenPassage))
        #expect(text.text == waldenPassage)
        #expect(text.sentences.count == 3 && text.paragraphs.count == 1)
        #expect(text.words == TextWords.words(of: waldenPassage))
    }

    @Test func aLongPauseAfterASentenceStartsAParagraph() {
        let first = spoken("Our life is frittered away by detail."), second = spoken("Simplify, simplify. I say, let your affairs be as two or three.", from: 6)
        let text = BookText(heard: first + second)
        #expect(text.text == "Our life is frittered away by detail.\nSimplify, simplify. I say, let your affairs be as two or three.")
        #expect(text.paragraphs.count == 2)
    }

    @Test func chaptersOfTheAudioAreChaptersOfTheText() {
        let heard = spoken("Our life is frittered away by detail.") + spoken("Simplify, simplify.", from: 100)
        let text = BookText(heard: heard, chapters: [("Economy", 0), ("Where I Lived", 100)])
        #expect(text.chapters == [BookText.Chapter(title: "Economy", word: 0), BookText.Chapter(title: "Where I Lived", word: 7)])
    }

    @Test func theirMapIsExact() {
        let heard = spoken(waldenPassage), text = BookText(heard: heard), map = TextMap(exact: heard)
        #expect(map.coverage > 0.95)
        var word = 0
        for said in heard {
            let made = TextWords.words(of: said.text)
            if let first = made.first {
                #expect(map.word(atTime: said.start + 0.1) == word)
                #expect(text.words[word] == first)
            }
            word += made.count
        }
        #expect(word == text.words.count)
    }

    @Test func aChapterNotHeardYetIsNotOnTheMap() {
        let heard = spoken("Our life is frittered away by detail.") + spoken("Simplify, simplify. I say, let your affairs be as two or three.", from: 900)
        let map = TextMap(exact: heard)
        #expect(map.word(atTime: 2.1) == 4)
        #expect(map.word(atTime: 400) == nil)
        #expect(map.word(atTime: 900.1) == 7)
    }

    @Test func heardWordsAreKeptAndReadBack() throws {
        let file = URL.temporaryDirectory.appending(path: "heard-\(UUID().uuidString).json")
        var kept = HeardWords()
        kept.add(spoken("Simplify, simplify.", from: 300), from: 300, to: 600)
        kept.add(spoken("Our life is frittered away by detail."), from: 0, to: 300)
        kept.done = [0, 1]
        try kept.write(to: file)
        let back = try #require(HeardWords.read(file))
        #expect(back == kept && back.words.first?.text == "Our" && back.words.last?.text == "simplify.")
        #expect(HeardWords.read(URL.temporaryDirectory.appending(path: "nothing-\(UUID().uuidString).json")) == nil)
    }

    @Test func aStretchHeardAgainTakesThePlaceOfWhatWasHeardBefore() {
        var kept = HeardWords()
        kept.add(spoken("Our life is frittered away by detail."), from: 0, to: 300)
        kept.add(spoken("Simplify, simplify."), from: 0, to: 300)
        #expect(kept.words.map(\.text) == ["Simplify,", "simplify."])
    }
}
