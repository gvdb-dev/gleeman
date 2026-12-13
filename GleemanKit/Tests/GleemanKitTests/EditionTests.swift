import Foundation
import Testing
@testable import GleemanKit

private let third = "The mass of men lead lives of quiet desperation. What is called resignation is confirmed desperation. From the desperate city you go into the desperate country, and have to console yourself with the bravery of minks and muskrats. A stereotyped but unconscious despair is concealed even under what are called the games and amusements of mankind. There is no play in them, for this comes after work."
private let french = "Il y avait en Westphalie, dans le château de monsieur le baron, un jeune garçon à qui la nature avait donné les mœurs les plus douces. Sa physionomie annonçait son âme. Il avait le jugement assez droit, avec l'esprit le plus simple; c'est, je crois, pour cette raison qu'on le nommait Candide."

struct EditionTests {
    private let book = [waldenPassage, waldenSecond, third]

    @Test func threeStretchesAreTakenFromAcrossTheBook() {
        #expect(EditionCheck.stretches(duration: 36000) == [2880...2970, 18000...18090, 30600...30690])
    }

    @Test func aBookUnderFiveMinutesIsOneStretch() {
        #expect(EditionCheck.stretches(duration: 200) == [0...200])
    }

    @Test func theSameTextIsTheSameEdition() {
        let text = BookText(text: book.joined(separator: "\n"))
        #expect(EditionCheck.verdict(heard: book.enumerated().map { spoken($0.element, from: Double($0.offset) * 1000) }, text: text) == .same)
    }

    @Test func aLongIntroductionTheVoiceSkipsIsStillTheSameEdition() {
        let introduction = (1...300).map { "Introductory remark number \($0) by the editor of this edition." }.joined(separator: " ")
        let text = BookText(text: introduction + "\n" + book.joined(separator: "\n"))
        #expect(EditionCheck.verdict(heard: book.enumerated().map { spoken($0.element, from: Double($0.offset) * 1000) }, text: text) == .same)
    }

    @Test func oneStretchOfCreditsDoesNotSpoilTheSameEdition() {
        let credits = "this is a librivox recording all librivox recordings are in the public domain for more information please visit librivox dot org"
        let text = BookText(text: book.joined(separator: "\n"))
        #expect(EditionCheck.verdict(heard: [spoken(credits), spoken(book[1], from: 1000), spoken(book[2], from: 2000)], text: text) == .same)
    }

    @Test func anAbridgedTextIsADifferentEdition() {
        let text = BookText(text: book[0])
        #expect(EditionCheck.verdict(heard: book.enumerated().map { spoken($0.element, from: Double($0.offset) * 1000) }, text: text) == .different)
    }

    @Test func stretchesFoundInTheWrongOrderAreADifferentEdition() {
        let text = BookText(text: book.joined(separator: "\n"))
        #expect(EditionCheck.verdict(heard: [spoken(book[2]), spoken(book[0], from: 1000), spoken(book[1], from: 2000)], text: text) == .different)
    }

    @Test func wordsThatAreNowhereInTheTextMeanAnotherLanguage() {
        let text = BookText(text: book.joined(separator: "\n"))
        #expect(EditionCheck.verdict(heard: [spoken(french), spoken(french, from: 1000), spoken(french, from: 2000)], text: text) == .otherLanguage)
    }

    @Test func nothingHeardIsNotTheSameEdition() {
        #expect(EditionCheck.verdict(heard: [[], [], []], text: BookText(text: book[0])) == .different)
    }

    @Test func aRecordingThatLeavesOutMuchOfTheTextIsSeenToBeShorter() {
        // Two words a second, so the 100 seconds between stretches hold about 200 words. The text has 3000 there.
        let filler = (0..<3000).map { "leaf\($0)" }.joined(separator: " ")
        let text = BookText(text: [book[0], filler, book[1], filler, book[2]].joined(separator: "\n"))
        let heard = book.enumerated().map { spoken($0.element, from: Double($0.offset) * 100) }
        #expect(EditionCheck.verdict(heard: heard, text: text) == .same)
        #expect(EditionCheck.leavesOut(heard: heard, text: text))
    }

    @Test func aRecordingOfTheWholeTextIsNotCalledShorter() {
        let filler = (0..<3000).map { "leaf\($0)" }.joined(separator: " ")
        let text = BookText(text: [book[0], filler, book[1], filler, book[2]].joined(separator: "\n"))
        // Read in full: 3000 words at two a second lie between one stretch and the next.
        let heard = book.enumerated().map { spoken($0.element, from: Double($0.offset) * 1540) }
        #expect(!EditionCheck.leavesOut(heard: heard, text: text))
        #expect(!EditionCheck.leavesOut(heard: [spoken(book[0])], text: text))
    }

    @Test func whetherTheRecordingIsShorterIsKeptWithTheText() throws {
        let kept = try JSONDecoder().decode(BookTextFile.self, from: JSONEncoder().encode(BookTextFile(name: "text.epub", shorter: true)))
        #expect(kept.shorter == true)
        let old = try JSONDecoder().decode(BookTextFile.self, from: Data(#"{"name":"text.epub","added":0,"made":false}"#.utf8))
        #expect(old.shorter == nil)
    }
}
