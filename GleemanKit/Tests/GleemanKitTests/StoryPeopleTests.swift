import Foundation
import Testing
@testable import GleemanKit

/// Synthetic books only: made-up lines with the names in them, never a real book's words.
struct StoryPeopleTests {
    /// A line of text and the names the tagger found in it ("Moscow|place" for a place).
    private struct Said {
        var text: String
        var names: [String]
        init(_ text: String, _ names: String...) { self.text = text; self.names = names }
    }

    private struct Book {
        var hits: [NameHit] = []
        var lines: [StoryNames.Line] = []
        var chapters: [Chapter] = []
        var people: [Person] { StoryPeople.people(hits: hits, lines: lines, chapters: chapters) }
    }

    private func rep(_ n: Int, _ said: Said) -> [Said] { Array(repeating: said, count: n) }

    /// Each chapter starts with its title as a spoken line; lines are 1 s long, 1.5 s apart, chapters 10 s apart.
    private func book(_ chapters: [(title: String, lines: [Said])]) -> Book {
        var b = Book(), t = 0.0
        for chapter in chapters {
            b.chapters.append(Chapter(title: chapter.title, start: t))
            for said in [Said(chapter.title)] + chapter.lines {
                b.lines.append((said.text, t, t + 1))
                for name in said.names {
                    let parts = name.split(separator: "|").map(String.init)
                    let kind: NameHit.Kind = parts.count > 1 ? (parts[1] == "place" ? .place : .organisation) : .person
                    b.hits.append(NameHit(name: parts[0], at: t, kind: kind))
                }
                t += 1.5
            }
            t += 10
        }
        return b
    }

    private func book(_ lines: [Said]) -> Book { book([("Chapter 1.", lines)]) }

    /// A chapter told in the first person: "me" or "I" in 12 lines, 12 per 479 words (25 per 1,000), she/he twice.
    private func firstPerson(_ title: String, _ name: String) -> (title: String, lines: [Said]) {
        let lines = rep(3, Said("My mother called me \(name) that morning again.", name))
            + rep(9, Said("I walked to the station in the rain."))
            + rep(2, Said("She said he was tired."))
            + rep(37, Said("The train ran north past the fields and the river."))
        return (title, lines)
    }

    @Test func spellingsMerge() {
        let people = book(rep(8, Said("Gerasimov said no.", "Gerasimov")) + rep(2, Said("Gerasimof nodded.", "Gerasimof"))).people
        #expect(people.count == 1)
        #expect(people.first?.spellings == ["Gerasimov": 8, "Gerasimof": 2])
        #expect(people.first?.name == "Gerasimov")
        #expect(people.first?.mentions.count == 10)
    }

    /// The silent final e joins spellings of 5 letters or more. "Renee" and "Rene" stay apart in the research rule,
    /// because names under 5 letters must match exactly; Katrine and Katrin are the round 2 case.
    @Test func silentE() {
        let people = book(rep(4, Said("Katrine said hello.", "Katrine")) + rep(2, Said("Katrin smiled.", "Katrin"))).people
        #expect(people.count == 1)
        #expect(people.first?.spellings == ["Katrine": 4, "Katrin": 2])
        let short = book(rep(4, Said("Renee said hello.", "Renee")) + rep(2, Said("Rene smiled.", "Rene"))).people
        #expect(short.map(\.name) == ["Renee", "Rene"])
    }

    @Test func firstNameJoinsItsSurname() {
        let people = book(rep(3, Said("Then Misha Filitov said no.", "Misha Filitov")) + rep(5, Said("Filitov said yes.", "Filitov"))
            + rep(4, Said("Misha nodded.", "Misha"))).people
        #expect(people.count == 1)
        #expect(people.first?.name == "Misha Filitov")
        #expect(people.first?.spellings == ["Filitov": 5, "Misha": 4, "Misha Filitov": 3])
    }

    @Test func firstNameStaysAloneUnderThree() {
        let people = book(rep(2, Said("Then Jack Ryan said no.", "Jack Ryan")) + rep(6, Said("Jack nodded.", "Jack"))
            + rep(5, Said("Ryan said yes.", "Ryan"))).people
        #expect(people.map(\.name) == ["Jack", "Ryan"])
        #expect(people.first?.spellings == ["Jack": 6, "Jack Ryan": 2])
    }

    @Test func vonStaysWithTheSurname() {
        let people = book(rep(3, Said("Then Von Eyck said no.", "Von Eyck")) + rep(2, Said("Eyck nodded.", "Eyck"))).people
        #expect(people.count == 1)
        #expect(people.first?.spellings == ["Von Eyck": 3, "Eyck": 2])
        #expect(!people.contains { $0.name.lowercased() == "von" })
    }

    /// A short spelling that ends a longer one in the same chapter joins it, with no particle ("Renko" is "Bondarenko").
    /// "Kuso" does not join "Mancuso": "mancuso" ends in "cuso", and the research leaves them apart too.
    @Test func cutOffSpellingJoinsItsHost() {
        let people = book(rep(6, Said("Bondarenko said no.", "Bondarenko")) + rep(2, Said("Renko nodded.", "Renko"))).people
        #expect(people.count == 1)
        #expect(people.first?.spellings == ["Bondarenko": 6, "Renko": 2])
        let kuso = book(rep(6, Said("Mancuso said no.", "Mancuso")) + rep(2, Said("Kuso nodded.", "Kuso"))).people
        #expect(kuso.map(\.name) == ["Mancuso", "Kuso"])
    }

    @Test func patronymicIsSplit() {
        let people = book(rep(3, Said("Mikhail Semyonovich Filitov said no.", "Mikhail Semyonovich Filitov"))).people
        #expect(people.map(\.name) == ["Mikhail Filitov"])
        #expect(displayName(["Mikhail Semyonovich Filitov": 3]) == "Mikhail Filitov")
    }

    /// Two first names on one surname are two people. "Mr. Bledsoe" and "Mrs. Bledsoe" both clean to "Bledsoe" in the
    /// research rule (titles are stripped before anything else), so they are one person there.
    @Test func familyStaysApart() {
        let people = book(rep(3, Said("Jim Bledsoe said no.", "Jim Bledsoe")) + rep(3, Said("Mary Bledsoe said yes.", "Mary Bledsoe"))).people
        #expect(people.map(\.name) == ["Jim Bledsoe", "Mary Bledsoe"])
        let titled = book(rep(3, Said("Mr. Bledsoe said no.", "Mr. Bledsoe")) + rep(3, Said("Mrs. Bledsoe said yes.", "Mrs. Bledsoe"))).people
        #expect(titled.map(\.name) == ["Bledsoe"])
    }

    @Test func nationalitiesAreNotPeople() {
        let people = book(rep(3, Said("The French said no.", "French")) + rep(3, Said("Russians said yes.", "Russians"))
            + rep(3, Said("Then the French said so.", "the French"))).people
        #expect(people.isEmpty)
    }

    @Test func acronymsAreNotPeople() {
        let people = book(rep(3, Said("CIA said no.", "CIA")) + rep(3, Said("KGB said yes.", "KGB"))).people
        #expect(people.isEmpty)
    }

    @Test func placesAreNotPeople() {
        let people = book(rep(3, Said("Moscow said no.", "Moscow|place")) + [Said("Moscow said yes.", "Moscow")]
            + rep(3, Said("Then Vatutin said no.", "Vatutin"))).people
        #expect(people.map(\.name) == ["Vatutin"])
    }

    /// "Monsieur" is never taken as a first name. A name said only with the honorific is shown as said.
    @Test func honorificsAreNotFirstNames() {
        let people = book(rep(4, Said("Ronnie said no.", "Ronnie")) + rep(3, Said("Then Monsieur Ronnie said yes.", "Monsieur Ronnie"))).people
        #expect(people.map(\.name) == ["Ronnie"])
        #expect(displayName(["Monsieur Ronnie": 3, "Ronnie": 4]) == "Ronnie")
    }

    @Test func familyWordsAreNotPeople() {
        let people = book(rep(3, Said("Maman said no.", "Maman")) + rep(4, Said("Then Madame Ruffanche said yes.", "Madame Ruffanche"))
            + rep(3, Said("Madame said so.", "Madame"))).people
        #expect(people.map(\.name) == ["Madame Ruffanche"])
        #expect(people.first?.spellings == ["Madame Ruffanche": 4, "Madame": 3])
    }

    /// Eve, tagged 3 times, counts wherever she is capitalised mid-sentence; not at a line start, after a full stop or a quote.
    @Test func knownNamesPropagate() {
        let lines = rep(3, Said("Eve said hello.", "Eve")) + rep(4, Said("Then Eve went home."))
            + [Said("Eve went home."), Said("He left. Eve went home."), Said("\u{201C}Eve went home.\u{201D}"), Said("He said \"Eve went.\""), Said("He waited… Eve went.")]
            + rep(3, Said("Then Eve and Eve went home."))
        let people = book(lines).people
        #expect(people.map(\.name) == ["Eve"])
        #expect(people.first?.spellings == ["Eve": 13])
        #expect(people.first?.mentions.count == 13)
    }

    @Test func narratorFromTheChapterTitle() {
        let b = book([firstPerson("Chapter 3. Charlie.", "Charlie")])
        let people = b.people
        #expect(people.count == 1)
        let charlie = people.first
        #expect(charlie?.name == "Charlie" && charlie?.narrator == true)
        let narrated = b.lines.filter { $0.text.contains("I walked") || $0.text.contains(" me ") }.map(\.start)
        #expect(charlie?.narrated == narrated)
        #expect(charlie?.mentions.count == 3)
    }

    /// Any length of title: the first 3 capitalised words after "Chapter N" are tried.
    @Test func narratorFromALongTitle() {
        let people = book([firstPerson("Chapter 3. Charlie Goes to Town", "Charlie")]).people
        #expect(people.map(\.name) == ["Charlie"])
        #expect(people.first?.narrator == true && people.first?.narrated.count == 12)
    }

    @Test func unnamedNarrator() {
        let people = book([firstPerson("Chapter 3.", "Charlie")]).people
        #expect(people.map(\.name) == ["The narrator", "Charlie"])
        #expect(people.first?.narrator == true && people.first?.narrated.count == 12)
        #expect(people.last?.narrator == false && people.last?.narrated.isEmpty == true)
    }

    @Test func severalDiaristsGetNoNarrator() {
        let people = book([firstPerson("Chapter 1. Charlie.", "Charlie"), firstPerson("Chapter 2. Eve.", "Eve"), firstPerson("Chapter 3. Rose.", "Rose")]).people
        #expect(people.map(\.name) == ["Charlie", "Eve", "Rose"])
        #expect(people.allSatisfy { $0.narrator && $0.narrated.count == 12 })
    }

    @Test func narratedLinesRankAtAQuarter() {
        let people = book([firstPerson("Chapter 3.", "Charlie")]).people
        // The narrator: 1 + 12 / 4 = 4, ahead of Charlie's 3 mentions.
        #expect(people.first?.name == "The narrator")
        #expect(people.map(\.id) == [1, 2])
    }
}
