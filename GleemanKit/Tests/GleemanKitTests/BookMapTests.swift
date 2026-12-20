import Foundation
import Testing
@testable import GleemanKit

/// Places, things and ideas beside the people. Made-up lines and names only.
struct BookMapTests {
    private func words(_ text: String, from: Double = 0) -> [TimedWord] {
        text.split(separator: " ").enumerated().map { TimedWord(text: String($1), start: from + Double($0), end: from + Double($0) + 0.9) }
    }

    private func person(_ id: Int, _ name: String, _ at: [Double]) -> Person {
        Person(id: id, name: name, spellings: [name: at.count], mentions: at, narrator: false, narrated: [], mentionSpellings: at.map { _ in name })
    }

    private func heard(_ to: Double) -> Listened {
        var l = Listened()
        l.add(from: 0, to: to)
        return l
    }

    private func story(_ people: [Person], _ scenes: [(Double, Double)] = []) -> Story {
        Story(people: people, scenes: scenes.map { Scene(start: $0.0, end: $0.1, people: Story.named(people, from: $0.0, to: $0.1), lastLine: "", lastLineStart: $0.0) },
              links: [], kind: .on, madeFrom: 0, music: false)
    }

    private func mark(_ from: Double, _ to: Double, _ text: String = "A line.") -> Mark {
        Mark(id: UUID(), book: UUID(), start: from, end: to, pressed: to, text: text, textFrom: .phone, note: "", made: .now, changed: .now, reviewed: true, binned: nil)
    }

    private func map(_ story: Story, _ edits: CastEdits, _ words: [TimedWord]? = nil, marks: [Mark] = [], to place: Double = 10_000, people: Bool = true) -> [CastEntry] {
        bookMap(story, listened: heard(place), place: place, edits: edits, words: words, marks: marks, showPeople: people)
    }

    private func only(_ all: [CastEntry], _ name: String) -> CastEntry? { all.first { $0.person.name == name } }

    // MARK: Places and things

    /// Named once, in any case and with its article, a place is found at every use, plurals too.
    @Test func aPlaceNamedOnceIsFoundEverywhere() {
        let said = words("The harbour was dark. He left the Harbour. Two harbours later the harbour's lights went out.")
        var edits = CastEdits()
        edits.keep("The harbour", at: 3, as: .place)
        let all = map(story([]), edits, said)
        #expect(all.map(\.person.name) == ["The harbour"] && all.first?.person.kind == .place)
        #expect(all.first?.count == 4)
        #expect(map(story([]), edits, said, to: 8).first?.count == 2)
    }

    @Test func aThingShowsWithACapital() {
        var edits = CastEdits()
        edits.keep("ledger", at: 2, as: .thing)
        #expect(map(story([]), edits, words("A ledger fell.")).first?.person.name == "Ledger")
    }

    /// A name is still matched with its capital: Rose is not a rose.
    @Test func aPersonIsStillMatchedAsWritten() {
        var edits = CastEdits()
        edits.keep("Rose", at: 1, as: .person)
        #expect(map(story([]), edits, words("Then Rose picked a rose.")).first?.count == 1)
    }

    /// Kept again by the same name in another case, it is the same place.
    @Test func thePlaceKeptTwiceIsOne() {
        var edits = CastEdits()
        edits.keep("The harbour", at: 1, as: .place)
        edits.keep("Harbour", at: 5, as: .place)
        #expect(map(story([]), edits, words("The harbour slept. The harbour woke.")).count == 1)
    }

    /// Someone the phone took for a person can be put right, and back.
    @Test func aPersonCanBecomeAPlace() {
        let said = words("Then Marsh was quiet."), base = story([person(1, "Marsh", [1])])
        var edits = CastEdits()
        edits.setKind(base.people[0], to: .place)
        let marsh = map(base, edits, said).first
        #expect(marsh?.person.kind == .place)
        edits.setKind(marsh!.person, to: .person)
        #expect(map(base, edits, said).first?.person.kind == .person)
    }

    /// Both halves of a place taken apart are places.
    @Test func splittingAPlaceKeepsItsKind() {
        let base = story([Person(id: 1, name: "Marsh", spellings: ["Marsh": 2, "Fen": 1], mentions: [1, 3, 5], narrator: false, narrated: [], mentionSpellings: ["Marsh", "Marsh", "Fen"])])
        var edits = CastEdits()
        edits.setKind(base.people[0], to: .place)
        let whole = map(base, edits)[0].person
        edits.split(["Fen"], from: whole, named: nil, people: base.people)
        #expect(Set(map(base, edits).map { "\($0.person.name) \($0.person.kind.rawValue)" }) == ["Marsh place", "Fen place"])
    }

    /// Where Was I? is about people: a harbour is never "new" or someone who was around.
    @Test func placesAreNotPeopleInTheCatchUp() {
        let said = words("Then Mara left the harbour. Mara saw the harbour."), base = story([person(1, "Mara", [1, 5])], [(0, 8.9)])
        var edits = CastEdits(), log = PlayLog()
        edits.keep("The harbour", at: 4, as: .place)
        log.started(at: 0, now: .now, car: false)
        log.stopped(at: 9, now: .now.addingTimeInterval(9))
        let made = catchUp(story: base, words: said, listened: heard(9), place: 9, log: log, chapters: [], away: 90_000, castOn: true, edits: edits)
        #expect(made.lastPeople == ["Mara"])
        #expect(!made.changed.contains { if case .new("The harbour") = $0 { true } else { false } })
    }

    // MARK: Ideas

    /// Nobody says the word: the idea holds the moments given to it, and who was there comes by itself.
    @Test func anIdeaKnowsWhoWasThere() {
        let base = story([person(1, "Clark", [90, 1000, 2000]), person(2, "Brandt", [100, 5000])], [(0, 3000), (4000, 6000)])
        var edits = CastEdits()
        edits.keepIdea("Loneliness", at: 100)
        edits.keepIdea("loneliness", at: 1010)
        edits.keepIdea("Loneliness", at: 2100)
        let all = map(base, edits), idea = only(all, "Loneliness")
        #expect(idea?.person.kind == .idea && idea?.count == 3 && idea?.first == 100)
        #expect(idea?.linked.map(\.name) == ["Clark"])
        #expect(idea?.linked.first?.phrase == "There in 3 of your 3 moments")
        #expect(only(all, "Clark")?.linked.first { $0.what == .idea }?.phrase == "In 3 of your moments")
        #expect(only(all, "Brandt")?.linked.contains { $0.what == .idea } == false)
    }

    /// Two minutes before and one after, and never across a scene.
    @Test func thereMeansCloseByInTheSameScene() {
        let base = story([person(1, "Near", [880]), person(2, "Far", [870]), person(3, "Soon", [1060]), person(4, "Late", [1070]), person(5, "Before", [995])], [(0, 1000), (1000.5, 4000)])
        func there(_ t: Double) -> Set<String> {
            var edits = CastEdits()
            edits.keepIdea("Debt", at: t)
            return Set(only(map(base, edits), "Debt")!.linked.map(\.name))
        }
        #expect(there(1000) == ["Near", "Before"])
        #expect(there(1001) == ["Soon"])
    }

    /// Words made since the story was: nobody from the last scene it knows of is there.
    @Test func aMomentPastTheLastSceneHasNobodyFromIt() {
        let base = story([person(1, "Clark", [995])], [(0, 1000)])
        var edits = CastEdits()
        edits.keepIdea("Debt", at: 1050)
        #expect(only(map(base, edits), "Debt")?.linked.isEmpty == true)
    }

    /// A moment that is a mark follows the mark: its words, its ends, and the bin.
    @Test func aMarkUnderAnIdea() {
        let m = mark(50, 60, "He ate alone."), base = story([])
        var edits = CastEdits()
        edits.keepIdea("Loneliness", at: 60, mark: m.id)
        edits.keepIdea("Loneliness", at: 60, mark: m.id)
        let line = only(map(base, edits, marks: [m]), "Loneliness")?.passages
        #expect(line?.count == 1 && line?.first?.text == "He ate alone." && line?.first?.range == 50...60 && line?.first?.mark == m.id)
        let empty = only(map(base, edits, marks: []), "Loneliness")
        #expect(empty?.count == 0 && empty?.passages.isEmpty == true)
    }

    /// Listening again from the start, an idea kept further on does not show.
    @Test func ideasFromFurtherOnDoNotShow() {
        let m = mark(800, 810)
        var edits = CastEdits()
        edits.keepIdea("Loss", at: 500)
        edits.keepIdea("Greed", at: 810, mark: m.id)
        edits.keepIdea("Debt", at: 100)
        edits.keepIdea("Debt", at: 700)
        #expect(map(story([]), edits, marks: [m], to: 400).map(\.person.name) == ["Debt"])
        #expect(map(story([]), edits, marks: [m], to: 400).first?.count == 1)
    }

    /// A mark under two ideas puts them together; so do two moments kept in one breath.
    @Test func twoIdeasTogether() {
        let m = mark(50, 60)
        var edits = CastEdits()
        edits.keepIdea("Debt", at: 60, mark: m.id)
        edits.keepIdea("Duty", at: 60, mark: m.id)
        edits.keepIdea("Debt", at: 500)
        edits.keepIdea("Duty", at: 530)
        edits.keepIdea("Loss", at: 900)
        let debt = only(map(story([]), edits, marks: [m]), "Debt")
        #expect(debt?.linked.map(\.name) == ["Duty"] && debt?.linked.first?.phrase == "Together in 2 of your moments")
        #expect(debt?.linked.first?.together?.mark == m.id)
    }

    /// Hope the person and hope the idea are two, with their own notes and links.
    @Test func thePersonAndTheIdeaOfOneNameStayApart() {
        let base = story([person(1, "Hope", [10, 20]), person(2, "Clark", [10, 20])], [(0, 15), (18, 25)])
        var edits = CastEdits()
        edits.keepIdea("Hope", at: 500)
        let all = map(base, edits), idea = all.first { $0.person.kind == .idea }!, who = all.first { $0.person.name == "Hope" && $0.person.kind == .person }!
        edits.setNote("The last thing left.", for: idea.person)
        edits.tie(only(all, "Clark")!.person, to: idea.person, .feels)
        let after = map(base, edits)
        #expect(after.first { $0.person.kind == .idea }?.note == "The last thing left.")
        #expect(after.first { $0.id == who.id }?.note == nil)
        #expect(after.first { $0.id == who.id }?.linked.first { $0.name == "Clark" }?.label == nil)
        #expect(after.first { $0.person.kind == .idea }?.linked.first?.label == "felt by")
        #expect(Set(after.map(\.id)).count == after.count)
    }

    @Test func renamingAndForgettingAnIdea() {
        var edits = CastEdits()
        edits.keepIdea("Loss", at: 1)
        edits.keepIdea("Debt", at: 2)
        let all = map(story([]), edits), loss = only(all, "Loss")!.person, debt = only(all, "Debt")!.person
        edits.tie(loss, to: debt, .leadsTo)
        edits.setNote("A note", for: loss)
        edits.rename(loss, to: "Grief")
        #expect(Set(map(story([]), edits).map(\.person.name)) == ["Grief", "Debt"])
        edits.rename(loss, to: "debt")
        #expect(edits.ideas.map(\.name) == ["Grief", "Debt"])
        edits.rename(loss, to: "  ")
        #expect(edits.ideas.map(\.name) == ["Grief", "Debt"])
        edits.forgetIdea(edits.ideas[0].id)
        #expect(edits.ideas.map(\.name) == ["Debt"] && edits.ties.isEmpty && edits.notes.isEmpty)
    }

    @Test func takingAMomentOut() {
        var edits = CastEdits()
        edits.keepIdea("Loss", at: 1)
        edits.keepIdea("Loss", at: 50)
        let line = map(story([]), edits)[0].passages[0]
        edits.drop(line.moment!, from: edits.ideas[0].id)
        #expect(map(story([]), edits)[0].passages.map(\.at) == [1])
    }

    /// "Lonely" is said in other lines heard: offered, without the ones already kept, and never from further on.
    @Test func linesThatSayTheWord() {
        let said = words("He felt lonely there. Nothing moved. The lonely road ran on. Loneliness is a room. A lone bird sang. She was lonely too.")
        var edits = CastEdits()
        edits.keepIdea("Loneliness", at: 3)
        let idea = only(map(story([]), edits, said), "Loneliness")
        #expect(idea?.said?.word == "Lonely")
        #expect(idea?.said?.lines.map(\.text) == ["She was lonely too.", "Loneliness is a room.", "The lonely road ran on."])
        #expect(only(map(story([]), edits, said, to: 11), "Loneliness")?.said?.lines.map(\.text) == ["The lonely road ran on."])
        edits.keepIdea("Second sight", at: 3)
        #expect(only(map(story([]), edits, said), "Second sight")?.said == nil)
    }

    @Test func theWordsOfAnIdea() {
        func has(_ idea: String, _ word: String) -> Bool { ideaForms(idea).contains(word) }
        #expect(has("Duty", "duties") && has("Duty", "dutiful") && has("Love", "loving") && has("Greed", "greedy") && has("Happiness", "happily"))
        #expect(!has("Care", "car") && !has("Hope", "hop") && !has("Loss", "los") && !has("Friendship", "friend"))
    }

    /// A book whose people are left out: none of them shows, not even as a link, but one kept by hand does.
    @Test func withoutPeople() {
        let base = story([person(1, "Clark", [99]), person(2, "Brandt", [98])], [(0, 200)])
        var edits = CastEdits()
        edits.keepIdea("Habit", at: 100)
        edits.keep("Brandt", at: 100)
        let all = map(base, edits, people: false)
        #expect(Set(all.map(\.person.name)) == ["Habit", "Brandt"])
        #expect(only(all, "Habit")?.linked.map(\.name) == ["Brandt"])
    }

    // MARK: Words for links

    @Test func linkWordsFitThePair() {
        #expect(CastTieKind.offered(.idea, .idea) == [.leadsTo, .comesFrom, .against, .exampleOf, .partOf, .standsFor])
        #expect(CastTieKind.offered(.person, .idea) == [.feels, .wants, .fears, .standsFor, .against])
        #expect(CastTieKind.offered(.person, .place).first == .livesIn)
        #expect(CastTieKind.offered(.person, .person) == CastTieKind.offered)
        for kind in CastTieKind.allCases { #expect(kind.other.other == kind) }
    }

    /// From the side it was said on, an idea's line in the list says the link; from the other it names who was there.
    @Test func anIdeasLineInTheList() {
        let base = story([person(1, "Clark", [100, 1000]), person(2, "Brandt", [100])], [(0, 3000)])
        var edits = CastEdits()
        edits.keepIdea("Loneliness", at: 100)
        edits.keepIdea("Duty", at: 5000)
        edits.keep("The harbour", at: 1000, as: .place)
        let all = map(base, edits)
        edits.tie(only(all, "Duty")!.person, to: only(all, "Loneliness")!.person, .against)
        let after = map(base, edits)
        #expect(only(after, "Duty")?.about == "Against loneliness, you said")
        #expect(only(after, "Loneliness")?.about == "Brandt, Clark")
        #expect(only(after, "Loneliness")?.linked.first?.row == "Against, you said")
    }

    @Test func aPlacesLinks() {
        let base = story([person(1, "Clark", [10, 110]), person(2, "Mara", [10])], [(0, 50), (100, 150)])
        var edits = CastEdits()
        edits.keep("Pier", at: 12, as: .place)
        edits.keep("Pier", at: 112, as: .place)
        var pier = only(map(base, edits), "Pier")
        #expect(pier?.linked.map(\.row) == ["Often there"])
        edits.tie(base.people[1], to: pier!.person, .livesIn)
        pier = only(map(base, edits), "Pier")
        #expect(pier?.linked.first?.row == "Lives here, you said")
        #expect(only(map(base, edits), "Mara")?.linked.first?.row == "Lives in Pier, you said")
    }

    // MARK: Keeping while listening

    private func just(_ said: [TimedWord], _ people: [Person], _ place: Double) -> [JustHeard] {
        justHeard(said, people: people, listened: heard(place), place: place, tag: { _ in [] })
    }

    /// A place named before is listened for, in lower case too.
    @Test func placesNamedBeforeAreJustHeard() {
        let said = words("Lights shone along the harbour then.")
        var edits = CastEdits()
        edits.keep("The harbour", at: 400, as: .place)
        let people = story([]).applying(edits, words: said).people
        let found = just(said, people, 8)
        #expect(found.map(\.spelling) == ["harbour"] && found.first?.kind == .place && found.first?.known == true && found.first?.name == "The harbour")
    }

    @Test func guessingWhatAWordIs() {
        let said = words("Then old Halvard spoke of greed. He went to Marlow with the ledger. Nobody knew Halvard.")
        func guess(_ s: String) -> MapKind {
            guessKind(s, words: said) { lines in lines.filter { $0.text.contains("Marlow") }.map { NameHit(name: "Marlow", at: $0.start, kind: .place) } }
        }
        #expect(guess("Halvard") == .person)
        #expect(guess("greed") == .idea && guess("Greed") == .idea)
        #expect(guess("The ledger") == .thing)
        #expect(guess("Marlow") == .place)
        #expect(guess("Loneliness") == .idea)
        #expect(guess("Zebrowski") == .person)
        // With no word list on the device nothing is known, so nothing is taken for a name.
        #expect(guessKind("Loneliness", words: said, known: { _ in false }) == .idea)
    }

    // MARK: The file

    /// What an older Gleeman kept, and what a newer one might: both read.
    @Test func filesFromOtherVersionsRead() throws {
        let old = try JSONDecoder().decode(CastEdits.self, from: Data(#"{"names":{"Rose":"Rose Fenn"}}"#.utf8))
        #expect(old.names == ["Rose": "Rose Fenn"] && old.kinds.isEmpty && old.ideas.isEmpty)
        let new = try JSONDecoder().decode(CastEdits.self, from: Data(#"{"kinds":{"Pier":"place","Tide":"season"},"ties":[{"a":"A","b":"B","kind":"haunts","word":""}]}"#.utf8))
        #expect(new.kinds == ["Pier": .place, "Tide": .thing])
        #expect(new.ties == [CastTie(a: "A", b: "B", kind: nil, word: "haunts")])
        var edits = CastEdits()
        edits.keepIdea("Loss", at: 3, mark: UUID())
        edits.keep("Pier", at: 3, as: .place)
        #expect(try JSONDecoder().decode(CastEdits.self, from: JSONEncoder().encode(edits)) == edits)
    }

    @Test func whatTheMapHas() {
        #expect(mapWords([]) == nil)
        #expect(mapWords([.person, .person]) == "2 people")
        #expect(mapWords([.person, .idea, .place, .thing, .idea]) == "1 person, 2 places and things and 2 ideas")
        #expect(mapWords([.place]) == "1 place")
    }

    /// One of one is said in words.
    @Test func oneMomentReadsAsOne() {
        func link(_ from: MapKind, _ what: MapKind, _ scenes: Int, _ moments: Int) -> String {
            CastLinked(id: 1, name: "Mara", scenes: scenes, label: nil, kind: nil, together: nil, from: from, what: what, moments: moments).phrase
        }
        #expect(link(.idea, .person, 1, 1) == "There at your one moment")
        #expect(link(.idea, .person, 1, 3) == "There in 1 of your 3 moments")
        #expect(link(.idea, .idea, 1, 3) == "Together in one of your moments")
        #expect(link(.person, .idea, 1, 1) == "In one of your moments")
    }

    /// After a jump nothing there counts as listened to, and what the listener keeps there still shows. Nothing from further on does.
    @Test func whatIsKeptAfterAJumpShows() {
        var edits = CastEdits()
        edits.keepIdea("Greed", at: 500, mark: nil)
        edits.keep("Halvard", at: 500, as: .person)
        func names(_ place: Double) -> Set<String> {
            Set(bookMap(story([]), listened: heard(100), place: place, edits: edits, words: words("One. Two.")).map(\.person.name))
        }
        #expect(names(501) == ["Greed", "Halvard"])
        #expect(names(400).isEmpty)
    }

    // MARK: Found in review

    /// In the bin or gone, a mark from further on still tells nothing.
    @Test func anIdeaFromFurtherOnHidesWhenItsMarkIsBinned() {
        let m = mark(5000, 5010)
        var edits = CastEdits()
        edits.keepIdea("Murder", at: 5010, mark: m.id)
        #expect(map(story([]), edits, marks: [], to: 100).isEmpty)
        #expect(map(story([]), edits, marks: [], to: 6000).map(\.person.name) == ["Murder"])
    }

    /// A mark that runs on past the place shows only what was said before it.
    @Test func aMarkShowsNothingPastThePlace() {
        var m = mark(2, 8, "Anna met the killer by name tonight.")
        m.pressed = 4
        var edits = CastEdits()
        edits.keepIdea("Murder", at: 4, mark: m.id)
        let said = words("One. Two. Anna met the killer by name tonight. More.")
        let line = map(story([]), edits, said, marks: [m], to: 5).first?.passages.first
        #expect(line?.text == "Anna met the" && line?.range == 2...5)
        #expect(map(story([]), edits, said, marks: [m], to: 20).first?.passages.first?.text == m.text)
    }

    /// Rose is someone, and a rose is a thing.
    @Test func aThingWithAPersonsNameIsItsOwn() {
        let said = words("Then Rose took a rose. He drank at the Rose with Rose."), base = story([person(1, "Rose", [1, 11])])
        #expect(isCommonWord("Rose", in: said) && !isCommonWord("Marlow", in: words("He left Marlow.")))
        var edits = CastEdits()
        edits.keep("Rose", at: 5, as: .thing, common: true)
        let all = map(base, edits, said)
        #expect(all.filter { $0.person.name == "Rose" }.map(\.person.kind).sorted { $0.rawValue < $1.rawValue } == [.person, .thing])
        // "a rose" and "the Rose", not the person.
        #expect(all.first { $0.person.kind == .thing }?.count == 2)
        #expect(base.applying(edits, words: said).peopleOnly.people.map(\.name) == ["Rose"])
        var pub = CastEdits()
        pub.keep("The Rose", at: 9, as: .place)
        #expect(Set(map(base, pub, said).map(\.person.name)) == ["Rose", "The Rose"])
    }

    /// A name the book only ever writes with a capital is put right, as it was meant.
    @Test func aPlaceTakenForAPersonIsPutRight() {
        let said = words("He left Marlow early."), base = story([person(1, "Marlow", [2])])
        var edits = CastEdits()
        edits.keep("Marlow", at: 3, as: .place)
        #expect(map(base, edits, said).map(\.person.kind) == [.place])
    }

    /// Every spelling of a joined one is what the listener says it is, and stays so when taken apart again.
    @Test func aKindIsOfEverySpelling() {
        let said = words("The harbour slept. The Quay woke. The quay slept. The harbour woke."), base = story([])
        var edits = CastEdits()
        edits.keep("The harbour", at: 2, as: .place)
        edits.keep("The quay", at: 5, as: .place)
        func who(_ name: String) -> Person? { only(map(base, edits, said), name)?.person }
        edits.merge(who("The quay")!, into: who("The harbour")!, people: edits.adding(to: [], uses: edits.uses(in: said, people: [])))
        #expect(map(base, edits, said).map(\.count) == [4])
        edits.setKind(who("The harbour")!, to: .thing)
        #expect(map(base, edits, said).map(\.count) == [4])
        let join = edits.fixes.first { if case .merge = $0 { true } else { false } }
        if let join { edits = edits.without(join) }
        #expect(map(base, edits, said).allSatisfy { $0.person.kind == .thing })
    }

    @Test func undoingARenameBringsTheArticleBack() {
        let said = words("The harbour slept.")
        var edits = CastEdits()
        edits.keep("The harbour", at: 2, as: .place)
        func who() -> Person { map(story([]), edits, said)[0].person }
        edits.rename(who(), to: "Saltmouth")
        edits.rename(who(), to: "Saltport")
        #expect(who().name == "Saltport")
        edits = edits.without(.name("harbour"))
        #expect(who().name == "The harbour")
        edits.rename(who(), to: "Saltmouth")
        edits.rename(who(), to: "")
        #expect(who().name == "The harbour")
    }

    /// A place kept in the first part is on the map of every part that says it.
    @Test func namesAreFoundInEveryPart() throws {
        var edits = CastEdits()
        edits.keep("The harbour", at: 2, as: .place)
        edits.keep("Hope", at: 3)
        edits.setNote("Where it began", for: map(story([]), edits, words("The harbour slept."))[0].person)
        let second = edits.part(1000..<2000), said = words("The harbour woke. Then Hope came.")
        let kept = try JSONDecoder().decode(CastEdits.self, from: JSONEncoder().encode(second))
        let all = map(story([]), kept, said, people: false)
        #expect(Set(all.map(\.person.name)) == ["The harbour", "Hope"])
        #expect(only(all, "The harbour")?.count == 1 && only(all, "The harbour")?.note == "Where it began")
        // One never said there does not show.
        #expect(map(story([]), kept, words("Nothing here.")).isEmpty)
        // Joined again, each shows once.
        let back = CastEdits.joined([(edits.part(0..<1000), 0), (second, 1000)])
        #expect(map(story([]), back, words("The harbour slept.") + words("The harbour woke.", from: 1000)).filter { $0.person.kind == .place }.map(\.count) == [2])
    }

    @Test func someoneKeptInOnePartIsNotHiddenByAnother() {
        let said = words("Then Hope came. Then Hope left."), base = story([person(1, "Hope", [1, 4])])
        var a = CastEdits(), b = CastEdits()
        a.hide(base.people[0])
        b.keep("Hope", at: 1)
        #expect(map(base, .joined([(a, 0), (b, 3)]), said).count == 1)
        #expect(map(base, .joined([(b, 0), (a, 3)]), said).count == 1)
        #expect(map(base, .joined([(a, 0), (CastEdits(), 3)]), said).isEmpty)
    }

    @Test func aPlaceInTwoPartsIsOneInAnyCase() {
        let base = story([])
        var a = CastEdits(), b = CastEdits()
        a.keep("The harbour", at: 2, as: .place)
        b.keep("Harbour", at: 1, as: .place)
        b.setNote("Cold", for: map(base, b, words("Harbour lights."))[0].person)
        let all = map(base, .joined([(a, 0), (b, 100)]), words("The harbour slept.") + words("Harbour lights.", from: 100))
        #expect(all.count == 1 && all.first?.count == 2 && all.first?.note == "Cold")
    }

    /// Two ideas that were one before the book was split keep apart.
    @Test func ideasRenamedApartStayApart() {
        var edits = CastEdits()
        edits.keepIdea("Loss", at: 5)
        edits.keepIdea("Loss", at: 1005)
        var second = edits.part(1000..<2000)
        second.renameIdea(map(story([]), second)[0].person, to: "Grief")
        second.setNote("Only here", for: map(story([]), second)[0].person)
        let all = CastEdits.joined([(edits.part(0..<1000), 0), (second, 1000)])
        #expect(Set(all.ideas.map(\.id)).count == 2 && all.ideas.map(\.name) == ["Loss", "Grief"])
        #expect(only(map(story([]), all), "Grief")?.note == "Only here" && only(map(story([]), all), "Loss")?.note == nil)
    }

    // MARK: Books joined and split

    @Test func joiningBooksKeepsEveryIdea() {
        var a = CastEdits(), b = CastEdits()
        a.keepIdea("Loss", at: 10)
        b.keepIdea("loss", at: 20)
        b.keepIdea("Debt", at: 30)
        b.keep("Pier", at: 40, as: .place)
        let people = map(story([]), b).map(\.person)
        b.setNote("From the second", for: people.first { $0.name == "Loss" || $0.name == "loss" }!)
        b.tie(people.first { $0.name.lowercased() == "loss" }!, to: people.first { $0.name == "Debt" }!, .leadsTo)
        let all = CastEdits.joined([(a, 0), (b, 1000)]), after = map(story([]), all)
        #expect(only(after, "Loss")?.passages.map(\.at) == [1020, 10])
        #expect(only(after, "Loss")?.note == "From the second")
        #expect(only(after, "Loss")?.linked.first?.label == "leads to")
        #expect(only(after, "Pier")?.first == 1040)
    }

    @Test func splittingABookSharesItsIdeas() {
        var whole = CastEdits()
        whole.keepIdea("Loss", at: 10)
        whole.keepIdea("Loss", at: 1020)
        whole.keepIdea("Debt", at: 1030)
        whole.keep("Pier", at: 1040, as: .place)
        let first = whole.part(0..<1000), second = whole.part(1000..<2000)
        #expect(first.ideas.map(\.name) == ["Loss"] && first.ideas[0].moments.map(\.at) == [10] && first.kept.isEmpty)
        #expect(second.ideas.map(\.name) == ["Loss", "Debt"] && second.ideas[0].moments.map(\.at) == [20] && second.kept.map(\.at) == [40])
    }
}
