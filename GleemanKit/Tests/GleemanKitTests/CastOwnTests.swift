import Foundation
import Testing
@testable import GleemanKit

/// What the listener adds to Cast and puts right by hand. Made-up lines and names only.
struct CastOwnTests {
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

    private func entries(_ story: Story, _ edits: CastEdits, _ words: [TimedWord]?, to place: Double = 1000) -> [CastEntry] {
        castEntries(story, listened: heard(place), place: place, edits: edits, words: words)
    }

    // MARK: Keeping a name

    /// Someone the phone missed: every use heard counts, and nothing after the place.
    @Test func aNameKeptByHandJoinsCastWithEveryUse() {
        let said = words("Then Halvard left. Nobody saw Halvard go. Later Halvard came back.")
        var edits = CastEdits()
        edits.keep("Halvard", at: 3)
        let all = entries(story([]), edits, said)
        #expect(all.map(\.person.name) == ["Halvard"])
        #expect(all.first?.count == 3)
        #expect(entries(story([]), edits, said, to: 7).first?.count == 2)
    }

    /// With no words yet the kept place is the one mention, and it plays.
    @Test func aNameKeptWithNoWordsHasItsPlace() {
        var edits = CastEdits()
        edits.keep("Halvard", at: 30)
        let one = entries(story([]), edits, nil).first
        #expect(one?.count == 1 && one?.first == 30)
        #expect(one?.passages.map(\.kept) == [true])
        #expect(one?.passages.first?.range.contains(30) == true)
        #expect(entries(story([]), edits, nil, to: 20).isEmpty)
    }

    /// Kept for someone already in Cast: no mention is added, and the line just before the press is marked.
    @Test func keepingSomeoneInCastMarksTheLine() {
        let said = words("Then Mara left. Nobody spoke. Then Mara came back.")
        var edits = CastEdits()
        edits.keep("Mara", at: 4)
        let mara = entries(story([person(1, "Mara", [1, 6])]), edits, said).first
        #expect(mara?.count == 2)
        #expect(mara?.passages.map(\.kept) == [false, true])
    }

    /// Pressed in the pause after a line that does not have the name: that line is the one kept.
    @Test func aPressInAPauseKeepsTheLineBefore() {
        let said = words("Then Mara left. Nobody spoke.") + words("So it went.", from: 60)
        var edits = CastEdits()
        edits.keep("Mara", at: 7)
        edits.keep("Mara", at: 50)
        let mara = entries(story([person(1, "Mara", [1])]), edits, said).first
        #expect(mara?.passages.map(\.text) == ["", "Then Mara left."])
        edits = CastEdits()
        edits.keep("Osk", at: 7)
        #expect(entries(story([]), edits, said).first?.passages.map(\.text) == ["Nobody spoke."])
    }

    /// When the story finds the name later, the kept one and the found one are the same person.
    @Test func aKeptNameIsTheStorysPersonOnceFound() {
        var edits = CastEdits()
        edits.keep("Halvard", at: 3)
        #expect(edits.apply(to: [person(1, "Halvard", [1, 5])]).count == 1)
    }

    @Test func aKeptNameCanBeMergedAndTheMergeUndone() {
        let people = [person(1, "Hale", [10, 20])]
        var edits = CastEdits()
        edits.keep("Hal", at: 3)
        let made = edits.apply(to: people)
        edits.merge(made.first { $0.name == "Hal" }!, into: made.first { $0.name == "Hale" }!, people: people)
        let joined = edits.apply(to: people)
        #expect(joined.map(\.name) == ["Hale"] && joined.first?.mentions == [3, 10, 20])
        let fix = edits.fixes.first { if case .merge = $0 { true } else { false } }!
        #expect(Set(edits.without(fix).apply(to: people).map(\.name)) == ["Hale", "Hal"])
    }

    // MARK: Not a person, and one line

    @Test func notAPersonGoesAndComesBack() {
        let said = words("Then Walrus met Mara.")
        let book = story([person(1, "Walrus", [1]), person(2, "Mara", [3])], [(0, 4)])
        var edits = CastEdits()
        edits.hide(book.people[0])
        #expect(entries(book, edits, said).map(\.person.name) == ["Mara"])
        #expect(book.applying(edits).scenes.first?.people == [2])
        #expect(entries(book, edits.without(.hide(["Walrus"])), said).count == 2)
        // Keeping the name by hand says they are a person after all.
        edits.keep("Walrus", at: 4)
        #expect(entries(book, edits, said).count == 2)
    }

    /// "Rose petals": that line is nobody, and the others stay hers.
    @Test func oneLineIsTakenOut() {
        let said = words("Then Rose left. Rose petals fell. Then Rose came back.")
        let book = story([person(1, "Rose", [1, 3, 7])])
        var edits = CastEdits()
        edits.move(book.people[0], line: CastPassage(at: 3, text: "", range: 3...5.9), to: nil)
        let rose = entries(book, edits, said).first
        #expect(rose?.count == 2)
        #expect(rose?.passages.map(\.text) == ["Then Rose came back.", "Then Rose left."])
        #expect(entries(book, edits.without(edits.fixes[0]), said).first?.count == 3)
    }

    /// The line goes to someone else: in Cast already, or new.
    @Test func oneLineIsSomeoneElses() {
        let said = words("Then Foley left. Then Foley came back. Then Mary sat.")
        let book = story([person(1, "Foley", [1, 4]), person(2, "Mary", [8])])
        var edits = CastEdits()
        edits.move(book.people[0], line: CastPassage(at: 3, text: "", range: 3...6.9), to: "Mary")
        let out = entries(book, edits, said)
        #expect(out.first { $0.person.name == "Mary" }?.passages.map(\.text) == ["Then Mary sat.", "Then Foley came back."])
        #expect(out.first { $0.person.name == "Foley" }?.count == 1)
        var fresh = CastEdits()
        fresh.move(book.people[0], line: CastPassage(at: 3, text: "", range: 3...6.9), to: "Ed")
        #expect(entries(book, fresh, said).first { $0.person.name == "Ed" }?.count == 1)
    }

    // MARK: Notes and links

    @Test func aNoteStaysThroughAMerge() {
        let people = [person(1, "Hale", [10, 20]), person(2, "Hal", [3])]
        var edits = CastEdits()
        edits.setNote("  The harbour master. ", for: people[0])
        edits.setNote("Limps.", for: people[1])
        #expect(edits.note(people[0]) == "The harbour master.")
        edits.merge(people[1], into: people[0], people: people)
        let one = edits.apply(to: people)[0]
        #expect(edits.note(one) == "The harbour master.\nLimps.")
        edits.setNote("", for: one)
        #expect(edits.note(one) == nil)
    }

    /// A link reads from both sides, shows with no scene shared, and comes before those only often together.
    @Test func aLinkReadsFromBothSides() {
        let people = [person(1, "Katrin", [1, 21, 41]), person(2, "Brandt", [60]), person(3, "Clark", [2, 22, 42])]
        let book = story(people, [(0, 10), (20, 30), (40, 50), (55, 65)])
        var edits = CastEdits()
        edits.tie(people[0], to: people[1], .niece)
        let out = entries(book, edits, nil)
        let katrin = out.first { $0.person.name == "Katrin" }!, brandt = out.first { $0.person.name == "Brandt" }!
        #expect(katrin.linked.map(\.name) == ["Brandt", "Clark"])
        #expect(katrin.linked[0].label == "niece or nephew of" && katrin.linked[0].scenes == 0)
        #expect(katrin.linked[1].label == nil && katrin.linked[1].scenes == 3)
        #expect(brandt.linked.first?.label == "aunt or uncle of")
        // Saying it again changes it, whichever side it is said from.
        edits.tie(people[1], to: people[0], word: "lodger")
        #expect(edits.ties.count == 1)
        #expect(entries(book, edits, nil).first { $0.person.name == "Katrin" }?.linked.first?.label == "lodger")
        edits.untie(people[0], people[1])
        #expect(edits.ties.isEmpty)
    }

    /// A link to someone not heard yet does not show.
    @Test func aLinkToSomeoneAheadStaysHidden() {
        let people = [person(1, "Katrin", [1]), person(2, "Brandt", [60])]
        var edits = CastEdits()
        edits.tie(people[0], to: people[1], .friend)
        #expect(entries(story(people), edits, nil, to: 50).first?.linked.isEmpty == true)
    }

    /// The first scene together plays from the line where the second of them is named.
    @Test func theFirstSceneTogether() {
        let said = words("Katrin waited. The rain fell. Then Brandt came in.")
        let people = [person(1, "Katrin", [0]), person(2, "Brandt", [6])]
        var edits = CastEdits()
        edits.tie(people[0], to: people[1], .worksFor)
        #expect(entries(story(people, [(0, 9)]), edits, said).first?.linked.first?.together?.text == "Then Brandt came in.")
    }

    // MARK: Found in review

    private func fixes(_ who: CastEntry, _ s: Story, _ e: CastEdits, to place: Double = 1000) -> [String] {
        castFixes(who.person, story: s, listened: heard(place), place: place, edits: e, words: nil).map(\.text)
    }

    /// The story knows Brandt only from further on: keeping him here still shows him, and gives nothing else away.
    @Test func aNameKnownOnlyFromAheadIsKept() {
        let book = story([person(1, "Brandt", [500, 510])])
        var edits = CastEdits()
        edits.keep("Brandt", at: 30)
        let one = entries(book, edits, nil, to: 100)
        #expect(one.map(\.person.name) == ["Brandt"] && one.first?.count == 1 && one.first?.last == 30)
    }

    /// A fix made further on is not told before it.
    @Test func aLineFixAheadIsNotTold() {
        let book = story([person(1, "Foley", [10, 200]), person(2, "Mary", [20])])
        var edits = CastEdits()
        edits.move(book.people[0], line: CastPassage(at: 200, text: "", range: 199...201), to: "Mary")
        let foley = entries(book, edits, nil, to: 100).first { $0.person.name == "Foley" }!
        #expect(fixes(foley, book, edits, to: 100).isEmpty)
        #expect(fixes(foley, book, edits) == ["A line moved to Mary"])
    }

    /// Hill was taken out; later the story finds Hill is also Mara Hill. She stays.
    @Test func takingOutOneSpellingLeavesTheRest() {
        var edits = CastEdits()
        edits.hide(person(1, "Hill", [5]))
        var mara = person(1, "Mara Hill", [10, 20, 30])
        mara.spellings["Hill"] = 1
        mara.mentions.append(40)
        mara.mentionSpellings.append("Hill")
        let out = entries(story([mara]), edits, nil)
        #expect(out.map(\.person.name) == ["Mara Hill"] && out.first?.count == 3)
    }

    @Test func undoingASplitTakesItsNameToo() {
        var rose = person(1, "Rose", [10, 20, 30])
        rose.spellings["Rosie"] = 1
        rose.mentions.append(40)
        rose.mentionSpellings.append("Rosie")
        var edits = CastEdits()
        edits.split(["Rosie"], from: rose, named: "Rosa Blake", people: [rose])
        #expect(Set(edits.apply(to: [rose]).map(\.name)) == ["Rose", "Rosa Blake"])
        #expect(edits.without(.split(["Rosie"])).apply(to: [rose]).map(\.name) == ["Rose"])
    }

    @Test func undoingAJoinBringsBackTheNameTyped() {
        let people = [person(1, "Helena", [10, 20]), person(2, "Hal", [40])]
        var edits = CastEdits()
        edits.rename(people[1], to: "Hal Smith")
        edits.merge(edits.apply(to: people).first { $0.name == "Hal Smith" }!, into: people[0], people: people)
        #expect(edits.apply(to: people).map(\.name) == ["Helena"])
        let join = edits.fixes.first { if case .merge = $0 { true } else { false } }!
        #expect(Set(edits.without(join).apply(to: people).map(\.name)) == ["Helena", "Hal Smith"])
    }

    /// Split off, then joined to someone else: undoing the join leaves them split off.
    @Test func undoingAJoinBringsBackTheSplit() {
        var x = person(1, "Xan", [10, 20, 30])
        x.spellings["Abel"] = 1
        x.mentions.append(40)
        x.mentionSpellings.append("Abel")
        let people = [x, person(2, "Yara", [50, 60])]
        var edits = CastEdits()
        edits.split(["Abel"], from: x, named: nil, people: people)
        let made = edits.apply(to: people)
        edits.merge(made.first { $0.name == "Abel" }!, into: made.first { $0.name == "Yara" }!, people: people)
        #expect(Set(edits.apply(to: people).map(\.name)) == ["Xan", "Yara"])
        let last = edits.fixes.first { f in switch f { case .merge(let g), .split(let g): Set(g) == ["Abel", "Yara"]; default: false } }!
        #expect(Set(edits.without(last).apply(to: people).map(\.name)) == ["Xan", "Yara", "Abel"])
    }

    /// A line that was kept goes with its mark, and comes back with it.
    @Test func aKeptLineCanBeTakenOutOrMoved() {
        let said = words("Then Mara left. Nobody spoke. Then Mara came back.")
        let book = story([person(1, "Mara", [1, 6]), person(2, "Vera", [0])])
        var edits = CastEdits()
        edits.keep("Mara", at: 2)
        func mara(_ e: CastEdits) -> CastEntry { entries(book, e, said).first { $0.person.name == "Mara" }! }
        let line = mara(edits).passages.last!
        #expect(line.kept)
        var out = edits
        out.move(mara(edits).person, line: line, to: nil)
        #expect(mara(out).passages.map(\.text) == ["Then Mara came back."] && mara(out).passages.map(\.kept) == [false])
        #expect(mara(out.without(out.fixes[0])).passages.map(\.kept) == [false, true])
        var moved = edits
        moved.move(mara(edits).person, line: line, to: "Vera")
        #expect(entries(book, moved, said).first { $0.person.name == "Vera" }!.passages.contains { $0.kept })
    }

    /// Kept in a pause on the wrong person, where they are not named: it can be taken off them.
    @Test func aMomentKeptOnTheWrongPersonComesOff() {
        let said = words("Then Mara left. Nobody spoke.", from: 100)
        let book = story([person(1, "Helena", [5])])
        var edits = CastEdits()
        edits.keep("Helena", at: 107)
        let helena = entries(book, edits, said)[0]
        #expect(helena.count == 2 && helena.passages.first?.text == "Nobody spoke.")
        edits.move(helena.person, line: helena.passages[0], to: nil)
        #expect(entries(book, edits, said)[0].count == 1)
        #expect(!entries(book, edits, said)[0].passages.contains { $0.kept })
    }

    /// Someone whose only line was taken out can be put back, as can those taken out whole.
    @Test func theOnesTakenOutCanBePutBack() {
        let book = story([person(1, "Walrus", [10]), person(2, "Mara", [20, 30]), person(3, "Saracen", [40]), person(4, "Ahead", [900])])
        var edits = CastEdits()
        edits.move(book.people[0], line: CastPassage(at: 10, text: "", range: 9...11), to: nil)
        edits.hide(book.people[2])
        edits.hide(book.people[3])
        let gone = castTakenOut(story: book, listened: heard(100), place: 100, edits: edits, words: nil, members: entries(book, edits, nil, to: 100))
        #expect(Set(gone.map(\.text)) == ["Walrus", "Saracen"])
        #expect(gone.reduce(edits) { $0.without($1.fix) }.apply(to: book.people).filter { !$0.mentions.isEmpty }.count == 3)
    }

    /// The line moved starts its paragraph, and its new owner is named later in it.
    @Test func aMovedLineThatOpensAParagraphShowsItself() {
        let said = words("Foley left. Rain fell. Mary sat.")
        let book = story([person(1, "Foley", [0]), person(2, "Mary", [4])])
        var edits = CastEdits()
        edits.move(book.people[0], line: CastPassage(at: 0, text: "", range: 0...1.9), to: "Mary")
        #expect(entries(book, edits, said).first?.passages.map(\.text) == ["Mary sat.", "Foley left."])
    }

    @Test func typedNamesMatchTheBooksWriting() {
        let said = words("Then O'Brien left. Then Jean-Paul's boat sank.")
        var edits = CastEdits()
        edits.keep("O\u{2019}Brien.", at: 2)
        edits.keep("Jean-Paul", at: 7)
        let out = entries(story([]), edits, said)
        #expect(Set(out.map(\.person.name)) == ["O'Brien", "Jean Paul"])
        #expect(out.flatMap { $0.passages.map(\.text) }.sorted() == ["Then Jean-Paul's boat sank.", "Then O'Brien left."])
    }

    // MARK: The list of fixes

    @Test func fixesSayWhatWasDone() {
        let people = [person(1, "Rose", [10, 20, 30]), person(2, "Rosie", [40]), person(3, "Hale", [50])]
        let book = story(people)
        var edits = CastEdits()
        edits.merge(people[1], into: people[0], people: people)
        edits.rename(edits.apply(to: people).first { $0.spellings["Rose"] != nil }!, to: "Rose Fenn")
        edits.stamp(Date(timeIntervalSince1970: 100))
        let rose = entries(book, edits, nil).first { $0.person.spellings["Rose"] != nil }!
        let fixes = castFixes(rose.person, story: book, listened: heard(1000), place: 1000, edits: edits, words: nil)
        #expect(Set(fixes.map(\.text)) == ["Joined with Rosie", "Renamed to Rose Fenn"])
        #expect(fixes.allSatisfy { $0.when == Date(timeIntervalSince1970: 100) })
        let hale = entries(book, edits, nil).first { $0.person.name == "Hale" }!
        #expect(castFixes(hale.person, story: book, listened: heard(1000), place: 1000, edits: edits, words: nil).isEmpty)
    }

    /// Helena, said more, joined into Hal: Hal's page names Helena, not Hal.
    @Test func aJoinNamesTheOtherOne() {
        let people = [person(1, "Helena", [10, 20, 30]), person(2, "Hal", [40])], book = story(people)
        var edits = CastEdits()
        edits.merge(people[0], into: people[1], people: people)
        let hal = entries(book, edits, nil)[0]
        #expect(hal.person.name == "Hal")
        #expect(castFixes(hal.person, story: book, listened: heard(1000), place: 1000, edits: edits, words: nil).map(\.text) == ["Joined with Helena"])
    }

    @Test func anOldEditsFileStillReads() throws {
        let old = try JSONDecoder().decode(CastEdits.self, from: Data(#"{"names":{"Rose":"Rose Fenn"},"merged":[],"split":[]}"#.utf8))
        #expect(old.names == ["Rose": "Rose Fenn"] && old.kept.isEmpty && old.ties.isEmpty)
        var edits = CastEdits()
        edits.keep("Halvard", at: 3)
        edits.tie(person(1, "A", [1]), to: person(2, "B", [1]), .worksFor)
        #expect(try JSONDecoder().decode(CastEdits.self, from: JSONEncoder().encode(edits)) == edits)
    }

    // MARK: Just heard

    private func just(_ said: String, _ people: [Person], at place: Double, tagged: [String] = []) -> [JustHeard] {
        justHeard(words(said), people: people, listened: heard(place), place: place) { lines in
            lines.flatMap { l in tagged.filter { l.text.contains($0) }.map { NameHit(name: $0, at: l.start, kind: .person) } }
        }
    }

    /// The newest first; someone the story has, someone only the tagger found, and someone neither knew.
    @Test func namesJustHeard() {
        let said = "Then Brandt sat down. They saw old Halvard there. But soon Osk and Katrin left."
        let found = just(said, [person(1, "Brandt", [1]), person(2, "Katrin", [12])], at: 14, tagged: ["Halvard"])
        #expect(found.map(\.name) == ["Katrin", "Osk", "Halvard", "Brandt"])
        #expect(found.map(\.known) == [true, false, false, true])
        #expect(found[3].text == "Then Brandt sat down.")
    }

    /// Nothing after the press, nothing more than 30 seconds before it, and each person once.
    @Test func onlyTheLastHalfMinute() {
        let said = "Then Brandt sat. " + Array(repeating: "so", count: 30).joined(separator: " ") + " then Katrin and Katrin left and Mara came."
        let people = [person(1, "Brandt", [1]), person(2, "Katrin", [34, 36]), person(3, "Mara", [39])]
        #expect(just(said, people, at: 38).map(\.name) == ["Katrin"])
    }

    /// The start of a sentence, "I" and days are not names.
    @Test func ordinaryCapitalsAreNotNames() {
        #expect(just("Nobody came. So I left on Monday. The Russian waited.", [], at: 20).isEmpty)
    }

    /// A full stop lost in the transcript leaves a capital inside a line: a word the book also has in lower case is not a name.
    @Test func aWordAlsoInLowerCaseIsNotAName() {
        #expect(just("She asked Osk Then they left. Nobody spoke Because it was late, because of then.", [], at: 20).map(\.name) == ["Osk"])
        #expect(just("She asked Osk Then they left", [], at: 20).map(\.name) == ["Osk"])
    }

    // MARK: The map

    @Test func theMapPutsPeopleRoundTheMiddle() {
        let four = castMapPlaces(4)
        #expect(four.count == 4 && abs(four[0].x) < 0.001 && abs(four[0].y + 1) < 0.001 && abs(four[1].x - 1) < 0.001)
        #expect(castMapPlaces(0).isEmpty)
    }
}
