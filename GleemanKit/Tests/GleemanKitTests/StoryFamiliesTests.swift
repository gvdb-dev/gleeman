import Foundation
import Testing
@testable import GleemanKit

/// Families with one surname, told apart by how the book calls them. Made-up lines only.
struct StoryFamiliesTests {
    /// Each line is 1 s long with 1.5 s between starts. `names` are what the tagger finds, with "|place" for a place and "|organisation" for one.
    private func people(_ lines: [(text: String, names: [String])]) -> [Person] {
        var hits: [NameHit] = [], out: [StoryNames.Line] = []
        for (i, l) in lines.enumerated() {
            let t = Double(i) * 1.5
            out.append((l.text, t, t + 1))
            for n in l.names {
                let parts = n.split(separator: "|")
                hits.append(NameHit(name: String(parts[0]), at: t, kind: parts.count == 1 ? .person : parts[1] == "place" ? .place : .organisation))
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

    /// Said alone in a chapter of its own, "Quill" is still him, though Nora has a Quill of her own.
    @Test func aScrapOfHisIsHis() {
        func c(_ said: [String], _ chapter: Int) -> StoryPeople.Cluster {
            StoryPeople.Cluster(sp: Tally(said.map { ($0, 1) }), chapters: [chapter], times: said.indices.map { Double(100 * chapter + $0) }, said: said)
        }
        let him = c(Array(repeating: "Quill", count: 20), 0), scrap = c(["Quill", "Quill"], 1), nora = c(["Nora", "Nora", "Quill"], 2)
        var all = [him, scrap, nora]
        let lines = quills.enumerated().map { i, l in (text: l.text, start: Double(i), end: Double(i) + 1) }
        StoryPeople.addApart(&all, [], families: Families(lines: lines, names: quills.map(\.names)), lines: [])
        #expect(all.map(\.said.count) == [23, 2])
        #expect(him.chapters == [0, 1])
    }

    /// The tagger misses some of them: what is left is not all taken for his wife.
    @Test func aHusbandTheTaggerMissedIsThere() {
        let lines = rep(2, "Then Mr. Quill said no.", "Quill") + rep(5, "Then Mr. Quill said no.") + rep(8, "Then Mrs. Quill said yes.")
        #expect(named(people(lines)) == ["Mr. Quill": 7, "Mrs. Quill": 8])
    }

    /// What a listener fixed was kept by "Quill": he answers to it at every use, whatever the book calls him.
    @Test func theSurnameAloneStaysWithTheMan() {
        let man = people(quills).first { $0.name == "Mr. Quill" }
        #expect(man?.spellings == ["Quill": 6])
        #expect(man?.titled == ["Mr Quill": 6])
        var e = CastEdits()
        e.names["Quill"] = "The Quills"
        #expect(e.apply(to: people(quills)).map(\.name).sorted() == ["Miss Quill", "Mrs. Quill", "The Quills"])
    }

    // MARK: Fixes made before families were told apart

    @Test func aManTakenOutStaysOut() {
        var e = CastEdits()
        e.hidden = [["Quill"]]
        #expect(named(e.apply(to: people(quills))) == ["Mrs. Quill": 5, "Miss Quill": 4])
    }

    @Test func aManTakenApartIsThereOnce() {
        var e = CastEdits()
        e.split = [["Quill"]]
        #expect(named(e.apply(to: people(quills))) == ["Mr. Quill": 6, "Mrs. Quill": 5, "Miss Quill": 4])
    }

    /// The first line is his, the seventh hers. Both were "Quill" when they were put right.
    @Test func linesPutRightStayRight() {
        let nora = rep(8, "Then Nora said that her mind was made up.", "Nora") + rep(4, "Then Nora Quill said that her mind was made up.", "Nora Quill")
            + rep(3, "Then Ada Quill said that her mind was made up.", "Ada Quill")
        var e = CastEdits()
        e.lines = [CastLineFix(times: [0], said: ["Quill"], to: "Nora", kept: []), CastLineFix(times: [6 * 1.5 + 0.3], said: ["Quill"], to: "Nora", kept: [])]
        let after = named(e.apply(to: people(quills + nora)))
        #expect(after["Mr. Quill"] == 5 && after["Mrs. Quill"] == 4 && after["Nora Quill"] == 14)
        // Given to her then, she has it now.
        e.lines = [CastLineFix(times: [6 * 1.5 + 0.3], said: ["Quill"], to: "Mrs. Quill", kept: [])]
        #expect(named(e.apply(to: people(quills)))["Mrs. Quill"] == 5)
    }

    /// "Quill" was called "Mrs Quill" when all of it was one person.
    @Test func aNameTypedForHerIsHers() {
        for typed in ["Mrs Quill", "Mrs. Quill"] {
            var e = CastEdits()
            e.names["Quill"] = typed
            let after = e.apply(to: people(quills))
            #expect(after.first { $0.spellings["Quill"] != nil }?.name == "Mr. Quill")
            #expect(after.first { $0.spellings["Mrs Quill"] != nil }?.name == typed)
            // Taking the name back takes it back.
            e.rename(after.first { $0.spellings["Mrs Quill"] != nil }!, to: "")
            #expect(e.names.isEmpty)
        }
    }

    /// Nora had her father's uses when Nonie was joined to her.
    @Test func aJoinDoesNotBringTheFather() {
        let girls = rep(8, "Then Nora said that her mind was made up.", "Nora") + rep(4, "Then Nora Quill said that her mind was made up.", "Nora Quill")
            + rep(3, "Then Ada Quill said that her mind was made up.", "Ada Quill") + rep(5, "Then Bettina said that her mind was made up.", "Bettina")
        var e = CastEdits()
        e.merged = [["Nora", "Quill", "Nora Quill", "Bettina"]]
        let after = named(e.apply(to: people(quills + girls)))
        #expect(after["Mr. Quill"] == 6 && after["Nora Quill"] == 17)
        // One who is him is still joined to him.
        e.merged = [["Bettina", "Quill"]]
        #expect(e.apply(to: people(quills + girls)).first { $0.spellings["Bettina"] != nil }?.mentions.count == 11)
    }

    /// Named while she was "Mrs Quill", then kept by hand as "Mrs. Quill".
    @Test func aNameAndANoteOutliveKeepingHer() {
        var e = CastEdits()
        e.names["Mrs Quill"] = "Mother"
        e.notes["Mrs Quill"] = "Asks a lot"
        e.kept = [CastKept(at: 9, spelling: "Mrs. Quill")]
        let her = e.apply(to: people(quills)).filter { $0.name == "Mother" }
        #expect(her.count == 1)
        #expect(her.first.flatMap(e.note) == "Asks a lot")
    }

    @Test func aStoryKeepsWhatHeIsCalled() throws {
        let man = try #require(people(quills).first { $0.name == "Mr. Quill" })
        let read = try JSONDecoder().decode(Person.self, from: JSONEncoder().encode(man))
        #expect(read == man)
        #expect(heardName(read, [(0, "Quill")]) == "Mr. Quill")
    }

    private func one(_ id: Int, _ spellings: [String: Int]) -> Person {
        Person(id: id, name: "\(id)", spellings: spellings, mentions: [], narrator: false, narrated: [])
    }

    /// Nora was her father and Ada too when these were made: joined with Bettina, and taken out.
    @Test func whatWasMadeOnTheOldMapIsOfWhoWasMeant() {
        let old = [one(1, ["Nora": 9, "Quill": 6, "Nora Quill": 4, "Ada": 1]), one(2, ["Bettina": 5]), one(3, ["Cole": 4])]
        var father = one(1, ["Quill": 6])
        father.titled = ["Mr Quill": 5]
        let new = [father, one(2, ["Nora": 9, "Nora Quill": 4]), one(3, ["Ada": 7]), one(4, ["Bettina": 5]), one(5, ["Cole": 4])]
        var e = CastEdits()
        let group = ["Nora", "Quill", "Nora Quill", "Ada", "Bettina"]
        e.split = [group]
        e.hidden = [["Nora", "Quill", "Nora Quill", "Ada"]]
        e.merged = [["Cole", "Nora", "Quill", "Nora Quill", "Ada"]]
        e.when[CastFix.split(group).key] = Date(timeIntervalSince1970: 5)
        let now = e.carried(from: old, to: new)
        #expect(now.split == [["Nora", "Nora Quill", "Bettina"]])
        #expect(now.hidden == [["Nora", "Nora Quill"]])
        #expect(now.merged == [["Cole", "Nora", "Nora Quill"]])
        #expect(now.when == [CastFix.split(["Nora", "Nora Quill", "Bettina"]).key: Date(timeIntervalSince1970: 5)])
        #expect(now.carried(from: old, to: new) == now)
        // Ticked by hand out of one person, both stay.
        e = CastEdits()
        e.split = [["Ada", "Nora Quill", "Quill"]]
        let ticks = [one(1, ["Nora": 9, "Quill": 2, "Nora Quill": 4, "Ada": 3])]
        #expect(e.carried(from: ticks, to: new).split == [["Ada", "Nora Quill"]])
        // Bettina is called so by two of them: taking the father out does not take her.
        let shared = [one(1, ["Bettina": 90]), one(2, ["Quill": 9, "Bettina": 2])]
        e = CastEdits()
        e.hidden = [["Quill", "Bettina"]]
        #expect(e.carried(from: shared, to: new).hidden == [["Quill"]])
    }

    /// Someone said at these times, by these spellings.
    private func said(_ id: Int, _ uses: [(Double, String)]) -> Person {
        var p = one(id, Dictionary(uses.map { ($0.1, 1) }, uniquingKeysWith: +))
        (p.mentions, p.mentionSpellings) = (uses.map(\.0), uses.map(\.1))
        return p
    }

    /// She was called Quill more than Nora when all the family was, and most of what was hers is still hers.
    @Test func aFixIsCarriedByWhereTheyAreInTheBook() {
        let old = [said(1, [(1, "Quill"), (2, "Quill"), (3, "Quill"), (4, "Nora"), (5, "Nora"), (6, "Nora Quill"), (7, "Quill"), (8, "Quill")]), said(2, [(20, "Bettina")])]
        var father = said(1, [(1, "Quill"), (2, "Quill")])
        father.titled = ["Mr Quill": 2]
        let new = [father, said(2, [(4, "Nora"), (5, "Nora"), (6, "Nora Quill"), (6.5, "Miss Quill")]), said(3, [(20, "Bettina")])]
        var e = CastEdits()
        e.hidden = [["Quill", "Nora", "Nora Quill"]]
        e.merged = [["Bettina", "Quill", "Nora", "Nora Quill"]]
        let now = e.carried(from: old, to: new)
        #expect(Set(now.hidden.joined()) == ["Nora", "Nora Quill", "Miss Quill"])
        var hides = now
        hides.merged = []
        #expect(hides.apply(to: new).map(\.id).sorted() == [1, 3])
        #expect(Set(now.merged.joined()) == ["Bettina", "Nora", "Nora Quill", "Miss Quill"])
        #expect(now.carried(from: old, to: new) == now)
        // Known only as "Miss Quill" now.
        let sister = [father, said(2, [(3, "Miss Quill"), (7, "Miss Quill"), (8, "Miss Quill")])]
        e = CastEdits()
        e.hidden = [["Quill"]]
        #expect(e.carried(from: [said(1, [(1, "Quill"), (3, "Quill"), (7, "Quill"), (8, "Quill")])], to: sister).hidden == [["Miss Quill"]])
    }

    /// "NORA QUILL" was read as Cole's by mistake, and is hers as well since: joining Cole does not bring her.
    @Test func aSpellingSharedSinceBringsNobodyAlong() {
        let old = [said(1, [(1, "Cole"), (2, "Cole"), (3, "NORA QUILL")]), said(2, [(20, "Bettina")]), said(3, [(30, "Nora"), (31, "Nora"), (32, "Nora")])]
        let new = [old[0], old[1], said(3, [(30, "Nora"), (31, "Nora"), (32, "Nora"), (33, "NORA QUILL")])]
        var e = CastEdits()
        e.merge(old[0], into: old[1], people: old)
        #expect(e.apply(to: new).count == 1)
        #expect(Set(e.carried(from: old, to: new).apply(to: new).map(\.mentions.count)) == [4])
        #expect(e.carried(from: old, to: new).apply(to: new).count == 2)
    }

    /// A name goes with who had it, never to who has the surname now, and one split off stays as it was chosen.
    @Test func aNameIsCarriedToItsOwner() {
        let old = [said(1, [(1, "Quill"), (2, "Quill"), (3, "Quill"), (4, "Nora"), (5, "Nora")]), said(2, [(20, "Bettina")])]
        var father = said(1, [(1, "Quill")])
        father.titled = ["Mr Quill": 1]
        let new = [father, said(2, [(4, "Nora"), (5, "Nora")]), said(3, [(2, "Mrs Quill"), (3, "Mrs Quill")]), said(4, [(20, "Bettina")])]
        var e = CastEdits()
        e.rename(old[0], to: "Our girl")
        #expect(e.names == ["Quill": "Our girl"])
        // As many of hers are his wife's: the first of the two.
        let named = e.carried(from: old, to: new)
        #expect(named.names["Quill"] == nil)
        #expect(named.names.values.sorted() == ["Our girl"])
        e = CastEdits()
        e.rename(old[0], to: "Mr. Quill")
        #expect(e.carried(from: old, to: new) == e)
        e = CastEdits()
        e.split(["Quill"], from: old[0], named: "Papa", people: old)
        #expect(e.carried(from: old, to: new) == e)
        #expect(e.apply(to: new).first { $0.name == "Papa" }?.mentions == [1])
    }

    /// Two joins made on the old map, the second undone on the new: the first is still only hers.
    @Test func undoingAfterwardsBringsBackWhatWasCarried() {
        let old = [said(1, [(4, "Nora"), (5, "Nora"), (6, "Nora Quill"), (1, "Quill")]), said(2, [(20, "Bettina")]), said(3, [(30, "Cole")])]
        var father = said(1, [(1, "Quill")])
        father.titled = ["Mr Quill": 1]
        let new = [father, said(2, [(4, "Nora"), (5, "Nora"), (6, "Nora Quill")]), said(3, [(20, "Bettina")]), said(4, [(30, "Cole")])]
        var e = CastEdits()
        for who in ["Bettina", "Cole"] {
            let there = e.apply(to: old)
            e.merge(there.first { $0.spellings[who] != nil }!, into: there.first { $0.spellings["Nora"] != nil }!, people: old)
        }
        var now = e.carried(from: old, to: new)
        #expect(now.apply(to: new).map(\.mentions.count).sorted() == [1, 5])
        now = now.without(now.fixes.last { if case .merge = $0 { true } else if case .split = $0 { true } else { false } }!)
        #expect(now.apply(to: new).first { $0.spellings["Quill"] != nil }?.spellings == ["Quill": 1])
        #expect(now.apply(to: new).map(\.mentions.count).sorted() == [1, 1, 4])
    }

    @Test func aMisterKeptByHandIsNotThereTwice() {
        for typed in ["Mr. Quill", "Mr Quill"] {
            var e = CastEdits()
            e.kept = [CastKept(at: 0.4, spelling: typed)]
            #expect(named(e.apply(to: people(quills))) == ["Mr. Quill": 6, "Mrs. Quill": 5, "Miss Quill": 4])
            e.kept = []
            e.lines = [CastLineFix(times: [9], said: ["Quill"], to: typed, kept: [])]
            #expect(named(e.apply(to: people(quills))) == ["Mr. Quill": 7, "Mrs. Quill": 4, "Miss Quill": 4])
        }
    }

    @Test func aLineIsFoundWithWhoeverSaysIt() {
        var a = one(1, ["Quill": 1, "Tim": 5]), b = one(2, ["Quill": 2])
        (a.mentions, a.mentionSpellings) = ([1], ["Quill"])
        (b.mentions, b.mentionSpellings) = ([50, 60], ["Quill", "Quill"])
        var e = CastEdits()
        e.lines = [CastLineFix(times: [60], said: ["Quill"], to: nil, kept: [])]
        #expect(e.apply(to: [a, b]).first { $0.id == 2 }?.mentions == [50])
        // Slowly read: her title was said over half a second before.
        var her = one(3, ["Mrs Quill": 1])
        (her.mentions, her.mentionSpellings) = ([20], ["Mrs Quill"])
        e.lines = [CastLineFix(times: [20.9], said: ["Quill"], to: nil, kept: [])]
        #expect(e.apply(to: [her, b]).first { $0.id == 3 }?.mentions == [])
    }

    /// The same from the first use heard to the last.
    @Test func heIsMisterThroughout() {
        for (uses, mister) in [(24, false), (25, true), (26, true), (60, true)] {
            var p = one(1, ["Quill": 100])
            p.titled = ["Mr Quill": uses]
            let names = Set((1...100).map { n in heardName(p, (0..<n).map { (Double($0), "Quill") }) })
            #expect(names == [mister ? "Mr. Quill" : "Quill"])
        }
    }

    @Test func aLongLineWithADaughterIsQuick() {
        let nora = rep(4, "Then Nora said that her mind was made up.", "Nora") + rep(3, "Then Nora Quill said that her mind was made up.", "Nora Quill")
        let long = (text: String(repeating: "then Miss Quill came and Mrs. Quill went ", count: 9_000), names: Array(repeating: "Quill", count: 18_000))
        let start = ContinuousClock.now
        #expect(people(quills + nora + [long]).count >= 3)
        #expect(ContinuousClock.now - start < .seconds(8))
    }

    /// A map made before families were told apart has his wife's uses as his. What this app finds adds her for what came after.
    @Test func herUsesAreNotCountedTwiceInAMapFromBefore() {
        var old = MadeMap()
        old.things = [.init(kind: "person", names: [.init(name: "Quill", proper: true, told: .init(places: [0]), said: [0, 1.5, 9.3, 10.8])])]
        let all = people(quills), own = Story(people: all, scenes: [], links: [], kind: .on, madeFrom: 0, music: false)
        let made = old.extended(by: own, after: 11, heard: Heard(stretches: [0...100], place: 100), finding: true)
        #expect(all.first { $0.name == "Mrs. Quill" }?.mentions == [9, 10.5, 12, 13.5, 15])
        #expect(made.things.flatMap(\.names).first { $0.name == "Mrs Quill" }?.said == [12, 13.5, 15])
    }

    // MARK: Who is there

    /// The tagger calls her an organisation, and the book gives her whole name.
    @Test func aWholeNameOfTheFamilyIsSomeone() {
        let nurse = (0..<8).map { _ in (text: "They thought of Nanny Quill and her hat.", names: ["Nanny Quill|organisation"]) } + rep(3, "They thought of Nanny Quill and her hat.", "Nanny Quill")
            + rep(3, "They thought of Nanny and her hat.", "Nanny|organisation")
        #expect(named(people(quills.prefix(11) + nurse)) == ["Mr. Quill": 6, "Mrs. Quill": 5, "Nanny Quill": 14])
    }

    @Test func aDoubleSurnameIsNotTheFirstHalf() {
        for name in ["Quill-Brann", "Quill de Brann", "Quill von Brann"] {
            #expect(Families.titled.groups("Then Mrs. \(name) said no.").isEmpty)
        }
        #expect(Families.titled.groups("Then Mrs. Quill - who knew - said no.").count == 1)
    }

    /// Words with no pause in them are one line.
    @Test func aLongLineIsQuick() {
        let n = 12_000
        let text = String(repeating: "Then Mr. Quill asked Mrs. Quill and she said no. ", count: n)
        var names = [Array(repeating: "Nora", count: n) + Array(repeating: "Quill", count: 2 * n)]
        let lines: [StoryNames.Line] = [(text, 0, 1)]
        let families = Families(lines: lines, names: names)
        let start = ContinuousClock.now
        let apart = families.takeApart(lines: lines, names: &names)
        #expect(apart.first?.said.count == n && names[0].count == 2 * n)
        #expect(ContinuousClock.now - start < .seconds(3))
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
