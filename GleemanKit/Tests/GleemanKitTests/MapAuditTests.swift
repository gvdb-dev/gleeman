import CoreGraphics
import Foundation
import Testing
@testable import GleemanKit

/// What the check of the book map before 1.2 found: things that said something untrue, or lost what was kept. Made-up names only.
struct MapAuditTests {
    func words(_ text: String, from: Double = 0) -> [TimedWord] {
        text.split(separator: " ").enumerated().map { TimedWord(text: String($1), start: from + Double($0), end: from + Double($0) + 0.9) }
    }
    func person(_ id: Int, _ said: [(Double, String)]) -> Person {
        var sp: [String: Int] = [:]
        for s in said { sp[s.1, default: 0] += 1 }
        return Person(id: id, name: displayName(sp), spellings: sp, mentions: said.map(\.0), narrator: false, narrated: [], mentionSpellings: said.map(\.1))
    }
    func heard(_ to: Double) -> Listened { var l = Listened(); l.add(from: 0, to: to); return l }
    func story(_ people: [Person], _ scenes: [(Double, Double)] = []) -> Story {
        Story(people: people, scenes: scenes.map { Scene(start: $0.0, end: $0.1, people: Story.named(people, from: $0.0, to: $0.1), lastLine: "", lastLineStart: $0.0) },
              links: [], kind: .on, madeFrom: 0, music: false)
    }
    func map(_ s: Story, _ e: CastEdits, _ w: [TimedWord]? = nil, at place: Double) -> [CastEntry] {
        bookMap(s, listened: heard(5000), place: place, edits: e, words: w)
    }

    // MARK: True

    @Test func aPlaceKeptByANameSomeoneHasIsAPlaceBesideThem() {
        let s = story([person(1, [(1, "Hale"), (2, "Hale"), (3, "Hale"), (4, "Paris Hale"), (5, "Paris")])])
        var e = CastEdits(); e.keep("Paris", at: 50, as: .place, common: false)
        let all = map(s, e, at: 100)
        #expect(all.first { $0.person.kind == .person }?.count == 4)
        #expect(all.first { $0.person.kind == .place }?.person.name == "Paris")
    }

    @Test func aThingStaysAThingWhenItsOtherNameIsSaidMore() {
        var e = CastEdits(); e.setKind(person(1, [(1, "Avery"), (2, "Avery")]), to: .thing)
        let all = map(story([person(1, [(1, "Avery"), (2, "Avery"), (3, "Avery Star"), (4, "Avery Star"), (5, "Avery Star")])]), e, at: 100)
        #expect(all.map(\.person.kind) == [.thing] && all.first?.count == 5)
    }

    @Test(arguments: ["Mr. Vale", "Dr. Vale", "St. Vale", "J. Vale"]) func aTypedNameWithAFullStopIsFound(_ name: String) {
        let t = name.split(separator: " ")[0]
        let w = words("Then \(t) Vale left. Nobody saw \(t) Vale go. Later \(t) Vale came back.")
        var e = CastEdits(); e.keep(name, at: 3.5, as: .person)
        #expect(map(story([]), e, w, at: 100).first?.count == 3)
    }

    @Test(arguments: ["\u{1F525}", "李", "Zoë", "K", "!!"]) func everyTypedNameIsKept(_ name: String) {
        var e = CastEdits(); e.keep(name, at: 3, as: .person)
        #expect(map(story([]), e, words("One two three four."), at: 100).count == 1)
    }

    /// Two names heard apart, joined only by a line after the place: that they are one person is not for now.
    func marcus(_ late: String = "Marcus Corvane") -> (Story, [TimedWord]) {
        var text: [TimedWord] = [], said: [(Double, String)] = []
        for i in 0..<6 { text += words("Then Marcus said nothing to them .", from: Double(i) * 40); said.append((Double(i) * 40, "Marcus")) }
        for i in 0..<8 { text += words("Then Corvane said nothing to them .", from: 300 + Double(i) * 40); said.append((300 + Double(i) * 40, "Corvane")) }
        for i in 0..<5 { text += words("Then Marcus Corvane said it was him .", from: 3000 + Double(i) * 40); said.append((3000 + Double(i) * 40, late)) }
        return (story([person(1, said), person(2, [(10, "Anna"), (310, "Anna")])], [(0, 290), (290, 900), (2990, 3300)]), text)
    }
    // The full name as the story has it, and as only the words do.
    @Test(arguments: ["Marcus Corvane", "Marcus"]) func aLaterLineDoesNotJoinTwoHeardNames(_ late: String) {
        let (s, w) = marcus(late)
        let then = s.asHeard(heard(5000), place: 1000, words: w)
        #expect(Set(map(then, CastEdits(), w, at: 1000).map(\.person.name)) == ["Marcus", "Corvane", "Anna"])
        #expect(Set(then.people.map(\.id)).count == 3)
        #expect(then.scenes[0].people.count == 2 && then.scenes[1].people.count == 2)
        #expect(s.asHeard(heard(5000), place: 3300, words: w) == s)
    }
    @Test func namesJoinedByWhatWasHeardStayJoined() {
        // Nothing says why Bill is William: no line to come does either.
        let s = story([person(1, [(1, "Bill"), (2, "William"), (900, "Bill")]), person(2, [(1, "Hale"), (5, "Colonel Hale"), (9, "Haile")])])
        #expect(s.asHeard(heard(100), place: 100, words: nil) == s)
    }

    /// The EPUB is lined up later: the story's spelling changes while the heard words stay.
    @Test func editsFollowTheBooksOwnSpelling() {
        let before = story([person(1, [(1, "Gerasimof"), (4, "Gerasimof")]), person(2, [(7, "Anna")])])
        let after = story([person(1, [(1, "Gerasimov"), (4, "Gerasimov")]), person(2, [(7, "Anna")])])
        var e = CastEdits()
        e.keep("Gerasimof", at: 4.5); e.setNote("The colonel", for: before.people[0]); e.tie(before.people[0], to: before.people[1], .married)
        let hits = [NameHit(name: "Gerasimof", at: 1, kind: .person), NameHit(name: "Anna", at: 7, kind: .person)]
        var fixed = hits; fixed[0].name = "Gerasimov"
        let new = e.following(respellings(hits, fixed), people: after.people)
        let now = map(after, new, at: 100)
        #expect(now.count == 2 && now.first { $0.person.name == "Gerasimov" }?.note == "The colonel")
        // Still someone's, it is left alone.
        #expect(e.following(respellings(hits, fixed), people: before.people) == e)
    }

    // MARK: Kept

    @Test func joiningTheSameBooksAgainDoublesNothing() {
        var a = CastEdits(), b = CastEdits()
        a.keepIdea("Debt", at: 5); b.keepIdea("Debt", at: 7); b.keep("Anna", at: 3); b.setNote("Kind", for: person(1, [(1, "Anna")]))
        let once = CastEdits.joined([(a, 0), (b, 100)]), twice = CastEdits.joined([(once, 0), (b, 100)])
        #expect(once.ideas[0].moments.count == 2)
        #expect(twice.ideas[0].moments == once.ideas[0].moments && twice.kept == once.kept && twice.notes == once.notes)
    }

    @Test func oneBadEntryDoesNotHideTheRest() throws {
        let text = """
        {"names":{"Anna":"Ann","Bad":7},"kept":[{"at":5,"spelling":"Anna"},{"at":"soon","spelling":"Bert"}],"notes":{"Anna":"Kind"},"ideas":[{"name":3}],"hidden":"none"}
        """
        let e = try JSONDecoder().decode(CastEdits.self, from: Data(text.utf8))
        #expect(e.names == ["Anna": "Ann"] && e.kept == [CastKept(at: 5, spelling: "Anna")] && e.notes == ["Anna": "Kind"])
        #expect(e.dropped == 4)
        #expect(try JSONDecoder().decode(CastEdits.self, from: JSONEncoder().encode(e)).dropped == 0)
    }

    @Test func damagedTimesAndNumbersDoNotCrash() {
        var e = CastEdits(); e.keepIdea("Debt", at: -50); e.keep("Anna", at: -50)
        _ = map(story([]), e, words("One two."), at: 100)
        let twins = story([person(1, [(1, "Anna")]), person(1, [(2, "Bert")])])
        let m = WholeMap(map(twins, CastEdits(), at: 100), kind: nil, everyone: true)
        _ = m.spots(in: CGSize(width: 390, height: 520))
    }

    @Test func theMapOutlivesTheBook() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(folder: root), id = UUID()
        try await library.add(Book(id: id, title: "T", author: "", narrator: "", files: [BookFile(name: "a.m4b", duration: 10, fingerprint: "f")], chapters: [], hasCover: false))
        var e = CastEdits(); e.keepIdea("Debt", at: 5)
        try e.write(to: library.map(for: id))
        try await library.remove(id)
        #expect(CastEdits.read(library.map(for: id)) == e)
        #expect(await library.id(forFingerprint: "f") == id)
        // And the phone's backup has it, as it has the marks.
        #expect(!library.map(for: id).path.contains("/Books/"))
    }

    @Test func whatWasHeardGoesWithTheParts() {
        let one = [Chapter(title: "1", start: 0)], two = [Chapter(title: "1", start: 0), Chapter(title: "2", start: 100)]
        let a = heard(60), b = heard(30)
        let all = Listened.joined([(a, 0), (b, 100)])
        #expect(all.stretches == [0...60, 100...130])
        #expect(all.part(100..<200).stretches == [0...30] && all.part(0..<100).stretches == [0...60])
        // Opening a part must not count everything before its place as heard.
        var later = all.part(100..<200); later.firstOpen(at: 90)
        #expect(later.stretches == [0...30])

        var x = HeardWords(); x.add(words("Anna left"), from: 0, to: 100)
        var y = HeardWords(); y.add(words("Bert stayed"), from: 0, to: 50)
        let whole = HeardWords.joined([(x, one, 100), (nil, one, 100), (y, one, 100)], chapters: one + [Chapter(title: "2", start: 100), Chapter(title: "3", start: 200)], duration: 300)
        #expect(whole?.words.map(\.start) == [0, 1, 200, 201] && whole?.done == [0])
        #expect(whole?.made(chapters: one + [Chapter(title: "2", start: 100), Chapter(title: "3", start: 200)], duration: 300) == [0...100, 200...250])
        #expect(HeardWords.joined([(nil, one, 100)], chapters: one, duration: 100) == nil)

        var z = HeardWords(); z.add(words("Anna left"), from: 0, to: 100); z.add(words("Bert stayed", from: 100), from: 100, to: 150); z.done = [0]
        let part = z.part(100..<200, of: two, duration: 200, chapters: one)
        #expect(part?.words.map(\.start) == [0, 1] && part?.done == [] && part?.made(chapters: one, duration: 100) == [0...50])
        #expect(z.part(0..<100, of: two, duration: 200, chapters: one)?.done == [0])
    }

    // MARK: Fast, and the same

    @Test func theQuickReadingOfAWordIsTheSame() {
        for w in ["Anna", "Anna's,", "\u{201C}Jean-Paul\u{2019}s\u{201D}", "'s", "--", "", "x's's", "O'Brien.", "a b-c", "\r\n-x-", "Zoë's", "St.", "(1984)", "e\u{301}-x", "'S"] {
            let letters = w.replacingOccurrences(of: "\u{2019}", with: "'").drop { !$0.isLetter && !$0.isNumber }
            var t = letters
            while let c = t.last, !c.isLetter, !c.isNumber { t.removeLast() }
            if t.hasSuffix("'s") { t.removeLast(2) }
            #expect(Spelling.bare(w) == t.split { $0 == "-" || $0.isWhitespace }.joined(separator: " "), "\(w)")
        }
    }

    @Test func usesAreLookedForOnceForTheSameNames() {
        var e = CastEdits(); e.keep("Vale", at: 1); e.keep("harbour", at: 2, as: .place)
        let w = words("The Harbour and Vale's harbours, Jean-Vale."), memo = CastUses()
        let first = e.uses(in: w, people: [], memo: memo)
        #expect(first == e.uses(in: w, people: []) && first["harbour"]?.count == 2 && first["Vale"]?.count == 2)
        #expect(e.uses(in: [], people: [], memo: memo) == first)
        e.keep("Bert", at: 3)
        #expect(e.uses(in: w, people: [], memo: memo)["Bert"] == nil && memo.made == 2)
    }
}
