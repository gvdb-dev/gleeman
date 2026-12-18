import Foundation
import Testing
@testable import GleemanKit

/// Speech is turned into text as English only: a stretch that does not sound like English gets no made-up English words.
struct SpokenTests {
    private func words(_ confidences: [Double]) -> [TimedWord] {
        confidences.enumerated().map { TimedWord(text: "w\($0.offset)", start: Double($0.offset), end: Double($0.offset) + 0.5, confidence: $0.element) }
    }

    @Test func englishSoundsEnglish() {
        // As measured on English speech: about 0.95 a word.
        #expect(Spoken.soundsEnglish(words(Array(repeating: 0.95, count: 40) + [0.3, 0.4, 0.2])) == true)
    }

    @Test func dutchAndGermanDoNot() {
        // As measured: Dutch 96% and German 70% of words below 0.5.
        #expect(Spoken.soundsEnglish(words(Array(repeating: 0.1, count: 23) + [0.9])) == false)
        #expect(Spoken.soundsEnglish(words(Array(repeating: 0.3, count: 30) + Array(repeating: 0.8, count: 13))) == false)
    }

    @Test func tooFewWordsOrNoConfidenceSaysNothing() {
        #expect(Spoken.soundsEnglish(words([0.1, 0.1, 0.1])) == nil)
        #expect(Spoken.soundsEnglish((0..<40).map { TimedWord(text: "w", start: Double($0), end: Double($0) + 0.5) }) == nil)
    }

    @Test func confidenceIsNotKeptOnDisk() throws {
        let word = TimedWord(text: "pond", start: 1, end: 2, confidence: 0.9)
        let json = String(decoding: try JSONEncoder().encode(word), as: UTF8.self)
        #expect(!json.contains("confidence"))
        #expect(try JSONDecoder().decode(TimedWord.self, from: Data(json.utf8)) == word)
    }
}
