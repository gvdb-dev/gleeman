import Foundation
import Testing
@testable import GleemanKit

/// Families with one surname, told apart by how the book calls them. Made-up lines only.
struct StoryFamiliesTests {
    /// Each line is 1 s long with 1.5 s between starts. `names` are what the tagger finds, with "|place" for a place.
    private func people(_ lines: [(text: String, names: [String])]) -> [Person] {
        var hits: [NameHit] = [], out: [StoryNames.Line] = []
        for (i, l) in lines.enumerated() {
            let t = Double(i) * 1.5
            out.append((l.text, t, t + 1))
            for n in l.names {
                let place = n.hasSuffix("|place")
                hits.append(NameHit(name: place ? String(n.dropLast(6)) : n, at: t, kind: place ? .place : .person))
            }
        }
        return StoryPeople.people(hits: hits, lines: out, chapters: [Chapter(title: "Chapter 1.", start: 0)])
    }

    private func rep(_ n: Int, _ text: String, _ names: String...) -> [(text: String, names: [String])] { Array(repeating: (text, names), count: n) }

    private var quills: [(text: String, names: [String])] {
        rep(6, "Then Mr. Quill said that his mind was made up.", "Quill") + rep(5, "Then Mrs. Quill said that her mind was made up.", "Quill")
            + rep(4, "Then Miss Quill said no.", "Quill")
    }

    private func named(_ people: [Person]) -> [String: Int] { Dictionary(people.map { ($0.name, $0.mentions.count) }, uniquingKeysWith: +) }

    @Test func aHusbandAWifeAndADaughterAreThree() {
        #expect(named(people(quills)) == ["Mr. Quill": 6, "Mrs. Quill": 5, "Miss Quill": 4])
    }

    /// The tagger misses some of them: what is left is not all taken for his wife.
    @Test func aHusbandTheTaggerMissedIsThere() {
        let lines = rep(2, "Then Mr. Quill said no.", "Quill") + rep(5, "Then Mr. Quill said no.") + rep(8, "Then Mrs. Quill said yes.")
        #expect(named(people(lines)) == ["Mr. Quill": 7, "Mrs. Quill": 8])
    }

    /// What a listener fixed was kept by "Quill": someone still answers to it, whatever the book calls him.
    @Test func theSurnameAloneStaysWithTheMan() {
        let man = people(quills).first { $0.name == "Mr. Quill" }
        #expect(man?.spellings == ["Quill": 1, "Mr Quill": 5])
        var e = CastEdits()
        e.names["Quill"] = "The Quills"
        #expect(e.apply(to: people(quills)).map(\.name).sorted() == ["Miss Quill", "Mrs. Quill", "The Quills"])
    }

    @Test func aDaughterWithHerFirstNameIsNotHerFather() {
        let nora = rep(8, "Then Nora said that her mind was made up.", "Nora") + rep(4, "Then Nora Quill said that her mind was made up.", "Nora Quill")
        let ada = rep(5, "Then Ada said that her mind was made up.", "Ada") + rep(3, "Then Ada Quill said that her mind was made up.", "Ada Quill")
        #expect(named(people(quills + nora + ada)) == ["Mr. Quill": 6, "Mrs. Quill": 5, "Miss Quill": 4, "Nora Quill": 12, "Ada Quill": 8])
    }

    /// "Miss Ada" makes Ada a woman, though the book says nothing else of her.
    @Test func missBeforeAFirstNameIsEnough() {
        let ada = rep(4, "Then Miss Ada said no.", "Ada") + rep(3, "Then Ada Quill said yes.", "Ada Quill") + rep(3, "Then Bess Quill said yes.", "Bess Quill")
            + rep(3, "Then Miss Bess said no.", "Bess")
        let all = named(people(quills + ada))
        #expect(all["Mr. Quill"] == 6 && all["Ada Quill"] == 7 && all["Bess Quill"] == 6)
    }

    @Test func aManIsCalledAsTheBookCallsHim() {
        #expect(displayName(["Mr Quill": 30, "Quill": 5, "Ada Quill": 3]) == "Mr. Quill")
        #expect(displayName(["Mr Brann": 30, "Brann": 200, "Tobias": 80, "Tobias Brann": 20]) == "Tobias Brann")
        #expect(displayName(["Mrs Quill": 3]) == "Mrs. Quill")
        #expect(writtenName("Mrs Quill") == "Mrs. Quill")
        #expect(writtenName("Quill") == "Quill")
    }

    /// Only one daughter has a name, and the book never puts Miss Quill beside her: they are one.
    @Test func anOnlyDaughterIsMissQuill() {
        let nora = rep(8, "Then Nora said that her mind was made up.", "Nora") + rep(4, "Then Nora Quill said that her mind was made up.", "Nora Quill")
        #expect(named(people(quills + nora)) == ["Mr. Quill": 6, "Mrs. Quill": 5, "Nora Quill": 16])
        // Said together, they are two.
        let both = rep(2, "Then Miss Quill told Nora that she was late.", "Quill", "Nora")
        #expect(named(people(quills + nora + both)) == ["Mr. Quill": 6, "Mrs. Quill": 5, "Nora Quill": 14, "Miss Quill": 6])
    }

    /// The hero is called by his surname; his mother is Mrs.
    @Test func aManKeepsHisFirstNameAndHisSurname() {
        let hero = rep(12, "Then Brann said that his mind was made up.", "Brann") + rep(5, "Then Tobias said that his mind was made up.", "Tobias")
            + rep(4, "Then Tobias Brann said that his mind was made up.", "Tobias Brann") + rep(4, "Then Mrs. Brann said that her mind was made up.", "Brann")
        #expect(named(people(hero)) == ["Tobias Brann": 21, "Mrs. Brann": 4])
    }

    /// Called Brann, and Miss Brann to her face: one woman.
    @Test func aWomanCalledByHerSurnameIsOne() {
        let her = rep(12, "Then Brann said that her mind was made up.", "Brann") + rep(4, "Good evening, Miss Brann, said the clerk.", "Brann")
            + rep(4, "Then Eva Brann said that her mind was made up.", "Eva Brann") + rep(5, "Then Eva said that her mind was made up.", "Eva")
        #expect(named(people(her)) == ["Eva Brann": 25])
    }

    @Test func aRankIsNotAnotherMan() {
        let one = rep(5, "Then Colonel Brann said that his mind was made up.", "Colonel Brann") + rep(5, "Then Mr. Brann said that his mind was made up.", "Brann")
        #expect(people(one).count == 1)
    }

    /// Said once or twice, a title makes nobody.
    @Test func aSlipMakesNobody() {
        #expect(people(rep(9, "Then Mr. Quill said that his mind was made up.", "Quill") + rep(2, "Then Mrs. Quill said no.", "Quill")).count == 1)
    }

    @Test func eachIsTimedAtTheirOwnName() {
        let text = "Then Mr. Quill asked Mrs. Quill, and Mrs. Quill laughed."
        let words = text.split(separator: " ").enumerated().map { TimedWord(text: String($1), start: Double($0), end: Double($0) + 0.9) }
        func who(_ id: Int, _ said: [String]) -> Person {
            Person(id: id, name: said[0], spellings: [said[0]: said.count], mentions: said.map { _ in 0 }, narrator: false, narrated: [], mentionSpellings: said)
        }
        let timed = StoryPeople.timed([who(1, ["Mr Quill"]), who(2, ["Mrs Quill", "Mrs Quill"])], words: words)
        #expect(timed.map(\.mentions) == [[1], [4, 7]])
    }

    /// Kept while listening, before the story knew her, she is not there twice after.
    @Test func whoWasKeptByHandIsNotThereTwice() {
        var e = CastEdits()
        e.kept = [CastKept(at: 9, spelling: "Mrs. Quill")]
        let after = e.apply(to: people(quills))
        #expect(after.filter { $0.name == "Mrs. Quill" }.count == 1)
        #expect(after.count == 3)
    }

    /// A mother and her daughter, and no man: Lucy is the daughter. What was fixed by the surname still finds someone.
    @Test func aMotherIsNotHerDaughter() {
        let lines = rep(9, "Then Lucy said that her mind was made up.", "Lucy") + rep(3, "Then Lucy Quill said that her mind was made up.", "Lucy Quill")
            + rep(4, "Then Miss Quill said yes.", "Quill") + rep(6, "Then Mrs. Quill said no.", "Quill")
        let all = people(lines)
        #expect(named(all) == ["Lucy Quill": 16, "Mrs. Quill": 6])
        #expect(all.filter { $0.spellings["Quill"] != nil }.count == 1)
    }

    /// A ship is a "she" with a history, and says nothing.
    @Test func aShipCalledAPlaceIsNotAPerson() {
        #expect(people(rep(3, "Then Orsa had gone.", "Orsa") + rep(12, "He looked up, and Orsa was near.", "Orsa|place")).isEmpty)
    }

    /// The tagger calls Ivana a place most of the time, and she is never in it, at it or from it. Orsa is.
    @Test func aWomanCalledAPlaceIsAWoman() {
        let lines = rep(3, "No, cried Ivana.", "Ivana") + rep(4, "He left, and Ivana was sorry.", "Ivana|place") + rep(9, "They thought of Ivana again.", "Ivana|place")
            + rep(3, "Then Orsa had gone.", "Orsa") + rep(4, "He cried, and Orsa was cold.", "Orsa|place") + rep(4, "They slept in Orsa again.", "Orsa|place")
            + rep(5, "They thought of Orsa again.", "Orsa|place")
        #expect(people(lines).map(\.name) == ["Ivana"])
    }
}
