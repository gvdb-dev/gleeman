import Foundation
import Testing
@testable import GleemanKit

/// Synthetic books only: made-up lines and made-up names.
struct CastEditsTests {
    /// Lines 1 s long and 1.5 s apart in one chapter, each with the names the tagger found in it.
    private func built(_ said: [(text: String, names: [String])]) -> [Person] {
        var hits: [NameHit] = [], lines: [StoryNames.Line] = [], t = 0.0
        for s in [("Chapter 1.", [String]())] + said {
            lines.append((s.0, t, t + 1))
            for n in s.1 { hits.append(NameHit(name: n, at: t, kind: .person)) }
            t += 1.5
        }
        return StoryPeople.people(hits: hits, lines: lines, chapters: [Chapter(title: "Chapter 1.", start: 0)])
    }

    private func rep(_ n: Int, _ text: String, _ names: String...) -> [(text: String, names: [String])] {
        Array(repeating: (text, names), count: n)
    }

    private func listened(_ stretches: [ClosedRange<Double>]) -> Listened {
        var l = Listened()
        for s in stretches { l.add(from: s.lowerBound, to: s.upperBound) }
        return l
    }

    /// A person whose mentions are said in each spelling in turn, from `at`, a second apart.
    private func person(_ id: Int, _ spellings: [(String, Int)], from at: Double = 0) -> Person {
        var mentions: [Double] = [], said: [String] = [], t = at
        for (s, n) in spellings {
            for _ in 0..<n { mentions.append(t); said.append(s); t += 1 }
        }
        return Person(id: id, name: displayName(Dictionary(uniqueKeysWithValues: spellings)), spellings: Dictionary(uniqueKeysWithValues: spellings),
                      mentions: mentions, narrator: false, narrated: [], mentionSpellings: said)
    }

    private func story(_ people: [Person], _ scenes: [GleemanKit.Scene] = [], kind: CastShown = .on) -> Story {
        Story(people: people, scenes: scenes, links: [], kind: kind, madeFrom: 0, music: false)
    }

    @Test func peopleKnowTheSpellingOfEachMention() {
        let people = built(rep(6, "Gerasimov said no.", "Gerasimov") + rep(2, "Gerasimof nodded.", "Gerasimof"))
        let p = try! #require(people.first)
        #expect(p.mentionSpellings.count == p.mentions.count)
        #expect(p.mentionSpellings.filter { $0 == "Gerasimof" }.count == 2)
        // In time order with the mentions: the two Gerasimofs come last.
        #expect(Array(p.mentionSpellings.suffix(2)) == ["Gerasimof", "Gerasimof"])
    }

    @Test func anOldStoryFileStillReads() throws {
        let json = #"{"id":1,"name":"Brann","spellings":{"Brann":2},"mentions":[1,2],"narrator":false,"narrated":[]}"#
        let p = try JSONDecoder().decode(Person.self, from: Data(json.utf8))
        #expect(p.mentionSpellings == [])
        #expect(p.mentions == [1, 2])
    }

    @Test func renameSurvivesARebuild() {
        let said = rep(6, "Gerasimov said no.", "Gerasimov") + rep(5, "Tobin said yes.", "Tobin")
        var edits = CastEdits()
        edits.names["Gerasimov"] = "Nikolay Gerasimov"
        // Built twice from the same hits: ids are not kept, spellings are.
        let first = edits.apply(to: built(said)), again = edits.apply(to: built(said).reversed())
        #expect(first.contains { $0.name == "Nikolay Gerasimov" && $0.spellings["Gerasimov"] == 6 })
        #expect(again.contains { $0.name == "Nikolay Gerasimov" && $0.spellings["Gerasimov"] == 6 })
        #expect(again.contains { $0.name == "Tobin" }, "\(again.map { ($0.name, $0.spellings) })")
    }

    @Test func mergeJoins() {
        let people = [person(1, [("Mina", 5)]), person(2, [("Nina", 3)], from: 100), person(3, [("Tobin", 4)], from: 200)]
        var edits = CastEdits()
        edits.merged = [["Nina", "Mina"]]
        let out = edits.apply(to: people)
        #expect(out.count == 2)
        let joined = try! #require(out.first { $0.spellings["Mina"] != nil })
        #expect(joined.spellings == ["Mina": 5, "Nina": 3])
        #expect(joined.mentions.count == 8)
        #expect(joined.mentions == joined.mentions.sorted())
        // The first spelling's person is the one picked, and keeps its name.
        #expect(joined.name == "Nina")
    }

    @Test func splitTakesSpellingsOut() {
        // Each spelling said at its own times, so the moved mentions can be told apart.
        let mixed = person(4, [("Violette", 116), ("Cameron", 42), ("Violet", 15)], from: 10)
        let cameronTimes = Array(mixed.mentions[116..<158])
        var edits = CastEdits()
        edits.split = [["Cameron"]]
        edits.names["Cameron"] = "Cameron"
        for people in [[mixed, person(1, [("Tobin", 4)], from: 900)],
                       // a rebuild: other ids, other order
                       [person(9, [("Tobin", 4)], from: 900), { var p = mixed; p.id = 2; return p }()]] {
            let out = edits.apply(to: people)
            #expect(out.count == 3)
            let violette = try! #require(out.first { $0.spellings["Violette"] != nil })
            let cameron = try! #require(out.first { $0.spellings["Cameron"] != nil })
            #expect(violette.spellings == ["Violette": 116, "Violet": 15])
            #expect(violette.mentions.count == 131)
            #expect(Set(violette.mentionSpellings) == ["Violette", "Violet"])
            #expect(cameron.spellings == ["Cameron": 42])
            #expect(cameron.mentions == cameronTimes)
            #expect(cameron.name == "Cameron")
            #expect(violette.id != cameron.id)
            #expect(Set(out.map(\.id)).count == out.count)
        }
    }

    @Test func mergeThenSplitUndoes() {
        let people = [person(1, [("Hale", 10)]), person(2, [("Owen", 3)], from: 100)]
        var edits = CastEdits()
        edits.merge(people[1], into: people[0], people: people)
        #expect(edits.apply(to: people).count == 1)
        #expect(edits.apply(to: people).first?.name == "Hale")
        let merged = edits.apply(to: people)[0]
        edits.split(["Owen"], from: merged, named: "Owen", people: people)
        let back = edits.apply(to: people)
        #expect(back.count == 2)
        #expect(back.contains { $0.spellings == ["Owen": 3] && $0.name == "Owen" })
        #expect(back.contains { $0.spellings == ["Hale": 10] && $0.name == "Hale" })
    }

    @Test func splitThenMergeUndoes() {
        let people = [person(1, [("Anna", 6), ("Lind", 11), ("Annika", 5), ("Berg", 2)])]
        var edits = CastEdits()
        edits.split(["Annika", "Berg"], from: people[0], named: "Annika Berg", people: people)
        let parted = edits.apply(to: people)
        #expect(parted.count == 2)
        let annika = try! #require(parted.first { $0.spellings["Annika"] != nil })
        #expect(annika.name == "Annika Berg")
        let anna = try! #require(parted.first { $0.spellings["Anna"] != nil })
        edits.merge(annika, into: anna, people: people)
        let whole = edits.apply(to: people)
        #expect(whole.count == 1)
        #expect(whole[0].spellings.count == 4)
        #expect(edits.split.isEmpty)
    }

    @Test func mergingIntoASplitOffPersonTakesOnlyThatPerson() {
        let people = [person(1, [("Anna", 6), ("Annika", 5), ("Berg", 2)]), person(2, [("Owen", 3)], from: 100)]
        var edits = CastEdits()
        edits.split(["Annika", "Berg"], from: people[0], named: "Annika Berg", people: people)
        let parted = edits.apply(to: people)
        let annika = try! #require(parted.first { $0.spellings["Annika"] != nil })
        let owen = try! #require(parted.first { $0.spellings["Owen"] != nil })
        edits.merge(owen, into: annika, people: people)
        let out = edits.apply(to: people)
        #expect(out.count == 2)
        #expect(out.contains { $0.spellings == ["Anna": 6] })
        #expect(out.contains { Set($0.spellings.keys) == ["Annika", "Berg", "Owen"] && $0.name == "Annika Berg" })
    }

    @Test func scenesAndLinksFollowTheEdits() {
        let a = person(1, [("Mina", 2)], from: 0), b = person(2, [("Nina", 2)], from: 50), c = person(3, [("Tobin", 2)], from: 100)
        let scenes = [GleemanKit.Scene(start: 0, end: 40, people: [1], lastLine: "", lastLineStart: 0),
                      GleemanKit.Scene(start: 50, end: 90, people: [2], lastLine: "", lastLineStart: 50),
                      GleemanKit.Scene(start: 100, end: 140, people: [3], lastLine: "", lastLineStart: 100)]
        var edits = CastEdits()
        edits.merged = [["Mina", "Nina"]]
        let edited = story([a, b, c], scenes).applying(edits)
        #expect(edited.people.count == 2)
        let id = try! #require(edited.people.first { $0.spellings["Nina"] != nil }?.id)
        #expect(edited.scenes[0].people == [id])
        #expect(edited.scenes[1].people == [id])
        #expect(edited.links.isEmpty)
    }

    @Test func castSoFarStopsAtThePlace() {
        // Mara at 10 to 14 and 200 to 204; Odile first named at 300, after the place.
        let mara = Person(id: 1, name: "Mara", spellings: ["Mara": 10], mentions: [10, 11, 12, 13, 14, 200, 201, 202, 203, 204], narrator: false, narrated: [],
                          mentionSpellings: Array(repeating: "Mara", count: 10))
        let odile = person(2, [("Odile", 5)], from: 300)
        let tobin = person(3, [("Tobin", 2)], from: 20)
        let cast = castSoFar(story([mara, odile, tobin]), listened: listened([0...400]), place: 250, edits: CastEdits())
        #expect(cast.map(\.person.name) == ["Mara", "Tobin"])
        #expect(cast[0].count == 10)
        let early = castSoFar(story([mara, odile, tobin]), listened: listened([0...400]), place: 100, edits: CastEdits())
        #expect(early.map(\.person.name) == ["Mara", "Tobin"])
        #expect(early[0].count == 5)
        #expect(early[0].first == 10)
        #expect(early[0].last == 14)
    }

    @Test func castSoFarLeavesOutSkipped() {
        let mara = person(1, [("Mara", 6)], from: 10)   // 10 to 15
        let brann = person(2, [("Brann", 3)], from: 50) // 50 to 52, skipped
        let cast = castSoFar(story([mara, brann]), listened: listened([0...12.5, 40...45, 60...100]), place: 90, edits: CastEdits())
        #expect(cast.map(\.person.name) == ["Mara"])
        #expect(cast[0].count == 3)
        #expect(cast[0].last == 12)
    }

    @Test func castSoFarSortsByCountThenFirstHeard() {
        let a = person(1, [("Ellis", 3)], from: 50), b = person(2, [("Brann", 3)], from: 10), c = person(3, [("Mara", 5)], from: 80)
        let cast = castSoFar(story([a, b, c]), listened: listened([0...200]), place: 200, edits: CastEdits())
        #expect(cast.map(\.person.name) == ["Mara", "Brann", "Ellis"])
    }

    @Test func oftenWithCountsHeardScenesSharedTwiceOrMore() {
        let mara = Person(id: 1, name: "Mara", spellings: ["Mara": 4], mentions: [1, 21, 41, 61], narrator: false, narrated: [], mentionSpellings: Array(repeating: "Mara", count: 4))
        let tobin = Person(id: 2, name: "Tobin", spellings: ["Tobin": 3], mentions: [2, 22, 62], narrator: false, narrated: [], mentionSpellings: Array(repeating: "Tobin", count: 3))
        let ellis = Person(id: 3, name: "Ellis", spellings: ["Ellis": 2], mentions: [3, 42], narrator: false, narrated: [], mentionSpellings: ["Ellis", "Ellis"])
        let scenes = [0.0, 20, 40, 60].map { GleemanKit.Scene(start: $0, end: $0 + 10, people: [], lastLine: "", lastLineStart: $0) }
        // The scene at 60 is after the place.
        let cast = castSoFar(story([mara, tobin, ellis], scenes), listened: listened([0...100]), place: 50, edits: CastEdits())
        let m = try! #require(cast.first { $0.person.name == "Mara" })
        #expect(m.often.map(\.0) == ["Ellis", "Tobin"])
        #expect(m.often.map(\.1) == [2, 2])
        let t = try! #require(cast.first { $0.person.name == "Tobin" })
        #expect(t.often.map(\.0) == ["Mara"])
    }

    @Test func castSoFarUsesTheEdits() {
        let people = [person(1, [("Mina", 5)]), person(2, [("Nina", 3)], from: 100)]
        var edits = CastEdits()
        edits.merged = [["Mina", "Nina"]]
        edits.names["Nina"] = "Nina Ross"
        let cast = castSoFar(story(people), listened: listened([0...200]), place: 200, edits: edits)
        #expect(cast.map(\.person.name) == ["Nina Ross"])
        #expect(cast[0].count == 8)
    }

    @Test func passagesAreHeardLinesNewestFirst() {
        // Three lines with long pauses between, the second after a skip.
        let words = [TimedWord(text: "Mara", start: 0, end: 0.4), TimedWord(text: "waited.", start: 0.5, end: 1),
                     TimedWord(text: "Mara", start: 10, end: 10.4), TimedWord(text: "ran.", start: 10.5, end: 11),
                     TimedWord(text: "Mara", start: 20, end: 20.4), TimedWord(text: "slept.", start: 20.5, end: 21)]
        let mara = Person(id: 1, name: "Mara", spellings: ["Mara": 3], mentions: [0, 10, 20], narrator: false, narrated: [], mentionSpellings: ["Mara", "Mara", "Mara"])
        let out = castPassages(mara, words: words, listened: listened([0...5, 15...30]), place: 25)
        #expect(out.map(\.text) == ["Mara slept.", "Mara waited."])
        #expect(out.map(\.range) == [20...21, 0...1])
    }

    @Test func spellingsHeardSoFar() {
        let p = person(1, [("Anna", 3), ("Annika", 2), ("Berg", 2)], from: 0) // Anna 0-2, Annika 3-4, Berg 5-6
        let out = heardSpellings(p, listened: listened([0...100]), place: 5.5)
        #expect(out.map(\.spelling) == ["Anna", "Annika", "Berg"])
        #expect(out.map(\.count) == [3, 2, 1])
        #expect(out[1].first == 3 && out[1].last == 4)
    }

    @Test func castStateFollowsTheSwitchThenTheRule() {
        #expect(castState(showCast: nil, kind: nil) == .reading)
        #expect(castState(showCast: nil, kind: .undecided) == .reading)
        #expect(castState(showCast: nil, kind: .on) == .shown)
        #expect(castState(showCast: nil, kind: .off) == .hidden)
        #expect(castState(showCast: true, kind: .off) == .shown)
        #expect(castState(showCast: true, kind: nil) == .reading)
        #expect(castState(showCast: false, kind: .on) == .hidden)
        #expect(castState(showCast: false, kind: .undecided) == .hidden)
        #expect(castOn(showCast: nil, kind: .on))
        #expect(!castOn(showCast: false, kind: .on))
        #expect(castOn(showCast: true, kind: .off))
    }

    @Test func editsAreKeptInAFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: CastEdits.fileName)
        #expect(CastEdits.read(url) == CastEdits())
        var edits = CastEdits()
        edits.names["Mara"] = "Mara Quint"
        edits.merged = [["Hale", "Owen"]]
        try edits.write(to: url)
        #expect(CastEdits.read(url) == edits)
    }

    // MARK: Fix round 1

    /// Anna said once at 10; "Anna Lind" five times from 300, after the place; Lindy twice at 20 and 30.
    private func anna() -> Person {
        Person(id: 1, name: "Anna Lind", spellings: ["Anna": 1, "Anna Lind": 5, "Lindy": 2], mentions: [10, 20, 30, 300, 301, 302, 303, 304],
               narrator: false, narrated: [], mentionSpellings: ["Anna", "Lindy", "Lindy", "Anna Lind", "Anna Lind", "Anna Lind", "Anna Lind", "Anna Lind"])
    }

    @Test func aNameHeardOnlyLaterIsNotShownEarly() {
        let cast = castSoFar(story([anna()]), listened: listened([0...400]), place: 100, edits: CastEdits())
        #expect(cast.map(\.person.name) == ["Lindy"])
        let more = Person(id: 1, name: "Anna Lind", spellings: ["Anna": 3, "Anna Lind": 5], mentions: [10, 11, 12, 300, 301, 302, 303, 304],
                          narrator: false, narrated: [], mentionSpellings: ["Anna", "Anna", "Anna", "Anna Lind", "Anna Lind", "Anna Lind", "Anna Lind", "Anna Lind"])
        #expect(castSoFar(story([more]), listened: listened([0...400]), place: 100, edits: CastEdits()).map(\.person.name) == ["Anna"])
        #expect(castSoFar(story([more]), listened: listened([0...400]), place: 400, edits: CastEdits()).map(\.person.name) == ["Anna Lind"])
    }

    @Test func aNameHeardOnlyLaterIsNotShownEarlyAfterAMerge() {
        let annaAlone = Person(id: 1, name: "Anna Lind", spellings: ["Anna": 3, "Anna Lind": 5], mentions: [10, 11, 12, 300, 301, 302, 303, 304],
                               narrator: false, narrated: [], mentionSpellings: ["Anna", "Anna", "Anna", "Anna Lind", "Anna Lind", "Anna Lind", "Anna Lind", "Anna Lind"])
        let annie = person(2, [("Annie", 2)], from: 50)
        let people = [annaAlone, annie]
        var edits = CastEdits()
        let seen = castSoFar(story(people), listened: listened([0...400]), place: 100, edits: edits)
        edits.merge(seen.first { $0.person.id == 2 }!.person, into: seen.first { $0.person.id == 1 }!.person, people: people)
        #expect(edits.names.isEmpty)
        let cast = castSoFar(story(people), listened: listened([0...400]), place: 100, edits: edits)
        #expect(cast.map(\.person.name) == ["Anna"])
        #expect(cast[0].count == 5)
    }

    @Test func aNameHeardOnlyLaterIsNotShownEarlyAfterASplit() {
        let people = [anna()]
        var edits = CastEdits()
        let seen = castSoFar(story(people), listened: listened([0...400]), place: 100, edits: edits)
        edits.split(["Lindy"], from: seen[0].person, named: "Lindy", people: people)
        // Only the name the listener gave is kept; the rest is named at display time.
        #expect(edits.names == ["Lindy": "Lindy"])
        let cast = castSoFar(story(people), listened: listened([0...400]), place: 100, edits: edits)
        #expect(Set(cast.map(\.person.name)) == ["Anna", "Lindy"])
    }

    @Test func catchUpNamesAreHeardNamesToo() {
        let more = Person(id: 1, name: "Anna Lind", spellings: ["Anna": 3, "Anna Lind": 5], mentions: [10, 11, 12, 300, 301, 302, 303, 304],
                          narrator: false, narrated: [], mentionSpellings: ["Anna", "Anna", "Anna", "Anna Lind", "Anna Lind", "Anna Lind", "Anna Lind", "Anna Lind"])
        var log = PlayLog()
        let noon = Date(timeIntervalSinceReferenceDate: 800_000_000)
        log.started(at: 0, now: noon, car: false)
        log.reached(100, now: noon + 100)
        log.stopped(at: 100, now: noon + 100)
        let c = catchUp(story: story([more]), words: [], listened: listened([0...400]), place: 100, log: log, chapters: [], away: 90_000, castOn: true)
        #expect(c.lastPeople == ["Anna"])
        #expect(c.changed == [.new("Anna")])
        #expect(c.changedPeople == ["Anna Lind"])
    }

    @Test func anOldFileShowsASingleWordSpelling() {
        let old = Person(id: 1, name: "Anna Lind", spellings: ["Anna": 1, "Anna Lind": 5], mentions: [10, 300, 301, 302, 303, 304], narrator: false, narrated: [])
        #expect(castSoFar(story([old]), listened: listened([0...400]), place: 100, edits: CastEdits()).map(\.person.name) == ["Anna"])
        #expect(heardSpellings(old, listened: listened([0...400]), place: 400).isEmpty)
    }

    @Test func aStoryFromBeforeSpellingsIsAnOldVersion() throws {
        let json = #"{"people":[],"scenes":[],"links":[],"kind":"on","madeFrom":0,"music":false}"#
        #expect(try JSONDecoder().decode(Story.self, from: Data(json.utf8)).version == 1)
        #expect(Story.currentVersion == 3)
        #expect(story([]).version == Story.currentVersion)
    }

    @Test func aPassageIsTheSentenceWithTheName() {
        let words = ["Mara", "ran.", "Tobin", "slept", "well."].enumerated().map { TimedWord(text: $1, start: Double($0), end: Double($0) + 0.5) }
        let tobin = Person(id: 1, name: "Tobin", spellings: ["Tobin": 1], mentions: [0], narrator: false, narrated: [], mentionSpellings: ["Tobin"])
        let out = castPassages(tobin, words: words, listened: listened([0...10]), place: 10)
        #expect(out.map(\.text) == ["Tobin slept well."])
        #expect(out.map(\.range) == [2...4.5])
    }

    @Test func aNameInAnUnheardTailIsNotCounted() {
        let words = ["Mara", "ran.", "Then", "Tobin", "slept."].enumerated().map { TimedWord(text: $1, start: Double($0), end: Double($0) + 0.5) }
        let tobin = Person(id: 1, name: "Tobin", spellings: ["Tobin": 1], mentions: [0], narrator: false, narrated: [], mentionSpellings: ["Tobin"])
        // Heard up to 2.2: the line starts heard, but "Tobin", at 3, was not.
        let cast = castSoFar(story([tobin]), listened: listened([0...2.2, 6...10]), place: 10, edits: CastEdits(), words: words)
        #expect(cast.isEmpty)
        let all = castSoFar(story([tobin]), listened: listened([0...10]), place: 10, edits: CastEdits(), words: words)
        #expect(all.count == 1)
    }

    @Test func anUnknownSpellingGivesNoSpellingRow() {
        let p = Person(id: 1, name: "Mara", spellings: ["Mara": 2], mentions: [1, 2], narrator: false, narrated: [], mentionSpellings: ["Mara", ""])
        #expect(heardSpellings(p, listened: listened([0...10]), place: 10).map(\.spelling) == ["Mara"])
    }

    @Test func oftenWithCarriesIds() {
        let mara = Person(id: 7, name: "Mara", spellings: ["Mara": 2], mentions: [1, 21], narrator: false, narrated: [], mentionSpellings: ["Mara", "Mara"])
        let tobin = Person(id: 9, name: "Tobin", spellings: ["Tobin": 2], mentions: [2, 22], narrator: false, narrated: [], mentionSpellings: ["Tobin", "Tobin"])
        let scenes = [0.0, 20].map { GleemanKit.Scene(start: $0, end: $0 + 10, people: [], lastLine: "", lastLineStart: $0) }
        let entries = castEntries(story([mara, tobin], scenes), listened: listened([0...100]), place: 50, edits: CastEdits(), words: nil)
        #expect(entries.first { $0.person.id == 7 }?.often.map(\.id) == [9])
    }

    @Test func aSpellingTheWordsLackCountsWhenTheWholeLineWasHeard() {
        // The EPUB spells him "Tobyn"; the words say "Tobin". One line, 0 to 4.5.
        let words = ["Mara", "ran.", "Then", "Tobin", "slept."].enumerated().map { TimedWord(text: $1, start: Double($0), end: Double($0) + 0.5) }
        let tobyn = Person(id: 1, name: "Tobyn", spellings: ["Tobyn": 1], mentions: [0], narrator: false, narrated: [], mentionSpellings: ["Tobyn"])
        #expect(castSoFar(story([tobyn]), listened: listened([0...10]), place: 10, edits: CastEdits(), words: words).count == 1)
        #expect(castSoFar(story([tobyn]), listened: listened([0...3.2, 6...10]), place: 10, edits: CastEdits(), words: words).isEmpty)
    }

    // MARK: Fix round 2

    /// Lines at 0, 10 and 20, far apart. The last is "Then Anna Lind met Bram Holt.", a word a second from 20.
    private func midLineWords() -> [TimedWord] {
        func line(_ text: String, _ at: Double) -> [TimedWord] {
            text.split(separator: " ").enumerated().map { TimedWord(text: String($1), start: at + Double($0), end: at + Double($0) + 0.5) }
        }
        return line("Anna ran home.", 0) + line("Anna slept well.", 10) + line("Then Anna Lind met Bram Holt.", 20)
    }

    @Test func theCatchUpCountsANameOnlyWhereItWasHeard() {
        let anna = Person(id: 1, name: "Anna Lind", spellings: ["Anna": 2, "Anna Lind": 1], mentions: [0, 10, 20], narrator: false, narrated: [],
                          mentionSpellings: ["Anna", "Anna", "Anna Lind"])
        let bram = Person(id: 2, name: "Bram Holt", spellings: ["Bram Holt": 1], mentions: [20], narrator: false, narrated: [], mentionSpellings: ["Bram Holt"])
        var log = PlayLog()
        let noon = Date(timeIntervalSinceReferenceDate: 800_000_000)
        log.started(at: 8, now: noon, car: false)
        log.reached(21.7, now: noon + 14)
        log.stopped(at: 21.7, now: noon + 14)
        // Stopped after "Then Anna", before "Lind" and Bram.
        let c = catchUp(story: story([anna, bram]), words: midLineWords(), listened: listened([0...21.7]), place: 21.7, log: log,
                        chapters: [], away: 90_000, castOn: true)
        #expect(c.lastPeople == ["Anna"])
        #expect(c.changed.isEmpty)
        #expect(castSoFar(story([anna, bram]), listened: listened([0...21.7]), place: 21.7, edits: CastEdits(), words: midLineWords())
            .map(\.person.name) == ["Anna"])
    }

    @Test func aMergeMadeAsASplitKeepsThePickedName() throws {
        let people = [person(1, [("Anna", 6), ("Annika", 5), ("Berg", 2)]), person(2, [("Owen", 9)], from: 100)]
        var edits = CastEdits()
        edits.split(["Annika", "Berg"], from: people[0], named: nil, people: people)
        #expect(edits.names.isEmpty)
        let parted = castSoFar(story(people), listened: listened([0...200]), place: 200, edits: edits)
        let annika = try #require(parted.first { $0.person.spellings["Annika"] != nil }).person
        let owen = try #require(parted.first { $0.person.spellings["Owen"] != nil }).person
        edits.merge(owen, into: annika, people: people)
        #expect(edits.names.isEmpty)
        let out = castSoFar(story(people), listened: listened([0...200]), place: 200, edits: edits)
        let joined = try #require(out.first { $0.person.spellings["Owen"] != nil }).person
        #expect(Set(joined.spellings.keys) == ["Annika", "Berg", "Owen"])
        #expect(joined.name == annika.name)
        // Splitting Owen back off names the rest from what is left.
        edits.split(["Owen"], from: joined, named: nil, people: people)
        #expect(edits.namedFrom.allSatisfy { !$0.contains("Owen") })
    }

    @Test func editsFromBeforeNamedFromStillRead() throws {
        let old = #"{"names":{},"merged":[["A","B"]],"split":[]}"#
        #expect(try JSONDecoder().decode(CastEdits.self, from: Data(old.utf8)) == CastEdits(merged: [["A", "B"]]))
    }

    @Test func anOldFileIsNamedFromTheWordsHeard() {
        // No spelling kept per mention. "Anna Lind" is said twice in the book, but only "Anna" was heard so far.
        let old = Person(id: 1, name: "Anna Lind", spellings: ["Anna": 2, "Anna Lind": 2, "Lind": 1], mentions: [0, 10, 20], narrator: false, narrated: [])
        let words = midLineWords()
        #expect(castSoFar(story([old]), listened: listened([0...15]), place: 15, edits: CastEdits(), words: words).map(\.person.name) == ["Anna"])
        // Heard only as "Anna Lind": no single word found, so the first found.
        let late = Person(id: 1, name: "Lind", spellings: ["Anna Lind": 1, "Lind": 3], mentions: [20], narrator: false, narrated: [])
        #expect(castSoFar(story([late]), listened: listened([0...30]), place: 30, edits: CastEdits(), words: words).map(\.person.name) == ["Anna Lind"])
    }

    @Test func anOldFileShowsNobodyBeforeTheirNameIsHeard() {
        // First said in "Then Anna Lind met Bram Holt." at 20; stopped after "Then", before "Anna".
        let old = Person(id: 1, name: "Anna Lind", spellings: ["Anna Lind": 3, "Lind": 2], mentions: [20], narrator: false, narrated: [])
        #expect(castSoFar(story([old]), listened: listened([0...20.7]), place: 20.7, edits: CastEdits(), words: midLineWords()).isEmpty)
        var log = PlayLog()
        let noon = Date(timeIntervalSinceReferenceDate: 800_000_000)
        log.started(at: 15, now: noon, car: false)
        log.reached(20.7, now: noon + 6)
        log.stopped(at: 20.7, now: noon + 6)
        let c = catchUp(story: story([old]), words: midLineWords(), listened: listened([0...20.7]), place: 20.7, log: log,
                        chapters: [], away: 90_000, castOn: true)
        #expect(c.lastPeople.isEmpty && c.changed.isEmpty)
    }
}
