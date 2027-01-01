import Testing
@testable import GleemanKit

@Suite struct CaptionTests {
    private func all(_ text: BookText) -> [Caption] { text.words.indices.compactMap { text.caption(atWord: $0) } }

    @Test func aShortSentenceIsOneLine() throws {
        let text = BookText(text: "He sat down. This is a delicious evening, when the body is one sense.")
        let caption = try #require(text.caption(atWord: 5))
        #expect(caption.said == "This is ")
        #expect(caption.toSay == "a delicious evening, when the body is one sense.")
        #expect(text.caption(atWord: 0)?.whole == "He sat down.")
        #expect(text.caption(atWord: 99) == nil && text.caption(atWord: -1) == nil)
    }

    @Test func aLongSentenceIsCutIntoPiecesThatFit() {
        let text = BookText(text: "It was the best of times, it was the worst of times, it was the age of wisdom, it was the age of foolishness, it was the epoch of belief, it was the epoch of incredulity, it was the season of Light, it was the season of Darkness.")
        var pieces: [String] = []
        for caption in all(text) where pieces.last != caption.whole { pieces.append(caption.whole) }
        #expect(pieces.count >= 3)
        #expect(pieces.allSatisfy { $0.count <= BookText.captionLength })
        // Cut after a comma where there is one, and nothing is lost.
        #expect(pieces.dropLast().allSatisfy { $0.hasSuffix(",") })
        #expect(pieces.joined(separator: " ") == text.text)
    }

    @Test func aLongSentenceWithoutACommaIsCutBetweenWords() {
        let words = (0..<60).map { "word\($0)" }
        let text = BookText(text: words.joined(separator: " ") + ".")
        for (i, caption) in all(text).enumerated() {
            #expect(caption.whole.count <= BookText.captionLength)
            #expect(caption.toSay.hasPrefix("word\(i)"))
        }
    }

    /// Two words left over on a line of their own would come and go too fast to read.
    @Test func theLastPieceIsNotAScrap() {
        let text = BookText(text: (0..<14).map { "words\($0)" }.joined(separator: " ") + ", or two.")
        let last = text.caption(atWord: text.words.count - 1)?.whole ?? ""
        #expect(last.count >= 20)
    }

    /// The quote mark before the first word and the stop after the last belong to the line.
    @Test func marksAroundTheWordsAreKept() {
        let text = BookText(text: "\u{201C}Is that so?\u{201D} He was not sure.")
        #expect(text.caption(atWord: 1)?.whole == "\u{201C}Is that so?\u{201D}")
    }
}
