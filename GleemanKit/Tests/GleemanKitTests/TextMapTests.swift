import Foundation
import Testing
@testable import GleemanKit

let waldenPassage = "I went to the woods because I wished to live deliberately, to front only the essential facts of life, and see if I could not learn what it had to teach, and not, when I came to die, discover that I had not lived. I did not wish to live what was not life, living is so dear; nor did I wish to practise resignation, unless it was quite necessary. I wanted to live deep and suck out all the marrow of life, to live so sturdily and Spartan-like as to put to rout all that was not life, to cut a broad swath and shave close, to drive life into a corner, and reduce it to its lowest terms."
let waldenSecond = "Still we live meanly, like ants; though the fable tells us that we were long ago changed into men; like pygmies we fight with cranes; it is error upon error, and clout upon clout, and our best virtue has for its occasion a superfluous and evitable wretchedness. Our life is frittered away by detail. An honest man has hardly need to count more than his ten fingers, or in extreme cases he may add his ten toes, and lump the rest."

/// The words of a text as a voice would say them: one every half second from `start`.
func spoken(_ text: String, from start: Double = 0, step: Double = 0.5) -> [TimedWord] {
    text.split(separator: " ").enumerated().map { TimedWord(text: String($0.element), start: start + Double($0.offset) * step, end: start + Double($0.offset) * step + 0.4) }
}

struct TextMapTests {
    @Test func theVoicePastTheKnownWordsIsNearestTheLastOfThem() {
        let map = TextMap(anchors: [.init(time: 10, word: 0), .init(time: 20, word: 30), .init(time: 30, word: 60)])
        // An hour on, long after the last word known: no word is being spoken, but the last one is the nearest.
        #expect(map.word(atTime: 3600) == nil)
        #expect(map.nearestWord(atTime: 3600) == 60)
        // Before the first word known, the first one is.
        #expect(map.nearestWord(atTime: 2) == 0)
        // Among them, it is the word being spoken.
        #expect(map.nearestWord(atTime: 15) == map.word(atTime: 15))
        #expect(TextMap().nearestWord(atTime: 5) == nil)
    }

    @Test func aVoiceThatSlowsAndHurriesStillHasEachWordAtItsOwnTime() {
        // Unevenly read: every fourth word is held three times as long as the others.
        var time = 0.0
        let heard = waldenPassage.split(separator: " ").enumerated().map { index, word in
            defer { time += index % 4 == 0 ? 0.9 : 0.3 }
            return TimedWord(text: String(word), start: time, end: time + 0.25)
        }
        let text = BookText(text: waldenPassage), map = TextMap.make(heard: heard, text: text)
        // "Spartan-like" is one heard word and two of the text's, so the count stops before it.
        for index in 0..<60 { #expect(map.word(atTime: heard[index].start + 0.1) == index, "word \(index)") }
    }

    @Test func aTextReadAloudExactlyMapsEveryWord() {
        let text = BookText(text: waldenPassage), map = TextMap.make(heard: spoken(waldenPassage), text: text)
        #expect(map.coverage > 0.9)
        for word in [0, 10, 37, 80, text.words.count - 1] {
            let time = try! #require(map.time(atWord: word))
            #expect(abs((map.word(atTime: time + 0.05) ?? -9) - word) <= 1)
        }
        #expect(map.word(atTime: 20.1) == 40)
    }

    @Test func misheardWordsBetweenAnchorsDoNotBreakTheMap() {
        var heard = spoken(waldenPassage)
        for index in stride(from: 8, to: heard.count, by: 9) { heard[index].text = "mumble" }
        let map = TextMap.make(heard: heard, text: BookText(text: waldenPassage))
        #expect(map.coverage > 0.8)
        for word in [12, 40, 77, 100] { #expect(abs((map.word(atTime: Double(word) * 0.5 + 0.05) ?? -9) - word) <= 1) }
    }

    @Test func pagesTheVoiceNeverReadsAreNotMapped() {
        let front = "Contents Economy Where I Lived Reading Sounds Solitude Visitors The Bean Field The Village The Ponds Baker Farm Higher Laws Brute Neighbors House Warming Former Inhabitants Winter Animals The Pond in Winter Spring Conclusion and many notes besides that nobody ever reads aloud at all\n"
        let text = BookText(text: front + waldenPassage), body = TextWords.words(of: front).count
        let map = TextMap.make(heard: spoken(waldenPassage), text: text)
        #expect(map.time(atWord: 5) == nil)
        #expect(map.word(atTime: 0.05) == body)
        #expect(map.time(atWord: body + 20) != nil)
    }

    @Test func aStretchReadTwiceIsNotAnAnchor() {
        let refrain = "simplicity simplicity simplicity I say let your affairs be as two or three and not a hundred or a thousand"
        let whole = waldenPassage + " " + refrain + " " + waldenSecond + " " + refrain
        let text = BookText(text: whole), map = TextMap.make(heard: spoken(whole), text: text)
        let first = TextWords.words(of: waldenPassage).count, length = TextWords.words(of: refrain).count
        let second = first + length + TextWords.words(of: waldenSecond).count
        // Every anchor but the last is where a run starts. The last is where the final run ends, five words on.
        for anchor in map.anchors.dropLast() {
            #expect(!(first...(first + length - TextMap.run)).contains(anchor.word))
            #expect(!(second...(second + length - TextMap.run)).contains(anchor.word))
        }
        #expect(map.coverage > 0.9)
    }

    @Test func creditsSpokenButNotWrittenGiveNoWord() {
        let credits = "this is a librivox recording all librivox recordings are in the public domain for more information or to volunteer please visit librivox dot org recording by a volunteer reader today"
        let heard = spoken(credits) + spoken(waldenPassage, from: 30) + spoken(credits, from: 120)
        let map = TextMap.make(heard: heard, text: BookText(text: waldenPassage))
        #expect(map.word(atTime: 2) == nil)
        #expect(map.word(atTime: 130) == nil)
        #expect(map.word(atTime: 30.05) == 0)
    }

    @Test func mapsOfTwoChaptersMergeInOrder() {
        let text = BookText(text: waldenPassage + "\n" + waldenSecond), first = TextWords.words(of: waldenPassage).count
        let one = TextMap.make(heard: spoken(waldenPassage), text: text, within: 0..<first)
        let two = TextMap.make(heard: spoken(waldenSecond, from: 600), text: text, within: first..<text.words.count)
        let both = two.merged(with: one)
        #expect(both.anchors == both.anchors.sorted { $0.time < $1.time })
        #expect(both.word(atTime: 10.05) == 20)
        #expect(both.word(atTime: 605.05) == first + 10)
        // Ten minutes of silence between the chapters is not a stretch of text being read.
        #expect(both.word(atTime: 300) == nil)
        #expect(both.coverage > 0.9)
    }

    @Test func theMapSurvivesBeingSavedAndRead() throws {
        let map = TextMap.make(heard: spoken(waldenPassage), text: BookText(text: waldenPassage))
        #expect(try JSONDecoder().decode(TextMap.self, from: JSONEncoder().encode(map)) == map)
        #expect(!map.anchors.isEmpty)
    }

    @Test func wordsTheVoiceRunsTogetherStillLineUp() {
        // The transcriber writes "shirt-sleeves" as one word; the text counts two.
        let line = "As I walk along the stony shore of the pond in my shirt-sleeves, though it is cool as well as cloudy and windy, and I see nothing special to attract me, all the elements are unusually congenial to me."
        let map = TextMap.make(heard: spoken(line), text: BookText(text: line))
        #expect(map.coverage > 0.9)
        #expect(map.word(atTime: 0.05) == 0)
    }

    @Test func aFewWordsMatchedFarAheadAreNotBelieved() {
        // The voice reads the passage, then six words that happen to stand, once, hundreds of pages on.
        let filler = (0..<700).map { "leaf\($0)" }.joined(separator: " ")
        let far = "nobody reads these six words aloud here"
        let text = BookText(text: waldenPassage + "\n" + filler + "\n" + far)
        let heard = spoken(waldenPassage) + spoken("nobody reads these six words aloud", from: 70)
        let map = TextMap.make(heard: heard, text: text), passage = TextWords.words(of: waldenPassage).count
        #expect((map.anchors.last?.word ?? 0) < passage)
        #expect(map.word(atTime: 71) == nil)
    }

    @Test func aRealJumpPastPagesNotReadIsStillFollowed() {
        let filler = (0..<700).map { "leaf\($0)" }.joined(separator: " ")
        let text = BookText(text: waldenPassage + "\n" + filler + "\n" + waldenSecond)
        let heard = spoken(waldenPassage) + spoken(waldenSecond, from: 70)
        let map = TextMap.make(heard: heard, text: text), passage = TextWords.words(of: waldenPassage).count
        #expect(map.word(atTime: 75.1) == passage + 700 + 10)
    }
}
