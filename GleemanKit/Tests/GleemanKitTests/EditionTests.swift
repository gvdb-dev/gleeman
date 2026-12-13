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
}
