import CoreGraphics
import Foundation
import Testing
@testable import GleemanKit

/// What the review of the second check's fixes found, each as it should be.
@Suite struct FixReviewTests {
    private let base = MapDoorTests()
    private func person(_ id: Int, _ spellings: [String], _ times: [Double] = [10]) -> Person {
        Person(id: id, name: spellings[0], spellings: Dictionary(uniqueKeysWithValues: spellings.map { ($0, 1) }), mentions: times, narrator: false, narrated: [], mentionSpellings: times.map { _ in spellings[0] })
    }
    private func quick(_ most: Duration, _ what: Comment, _ body: () throws -> Void) rethrows {
        let clock = ContinuousClock.now
        try body()
        #expect(ContinuousClock.now - clock < most, what)
    }
    /// Many people, each with a few names, said again and again.
    private func town(_ people: Int, names: Int, said: Int) throws -> Story {
        let things = (0..<people).map { p in
            let all = (0..<names).map { n in #"{"name":"P\#(p) N\#(n)","type":"name","from":0,"said":[\#((0..<said).map { String($0 * 97 % 36_000) }.joined(separator: ","))]}"# }
            return #"{"kind":"person","names":[\#(all.joined(separator: ","))]}"#
        }
        let door = try base.door(#"{"format":"book-map","version":1,"book":{"seconds":36000,"files":[{"fingerprint":"one"}]},"made":{"things":[\#(things.joined(separator: ","))],"links":[],"scenes":[{"from":0,"to":100}]}}"#)
        return try #require(door.story(listened: base.heard(36_000), place: 36_000, words: nil))
    }

    // MARK: - A map someone sent

    @Test func oneLinkBetweenManyOfOneNameHasAnEnd() throws {
        let all = (0..<1_500).map { person($0, ["Same"]) }
        var edits = CastEdits()
        edits.ties = (0..<5).map { CastTie(a: "Same", b: "Same", kind: nil, word: "w\($0)") }
        #expect(edits.ties(among: all).count <= Story.mostPairs)
        var story = Story(people: all, scenes: [], links: [], kind: .on, madeFrom: 0, music: false)
        story.madeTies = [MadeTie(a: "Same", b: "Same", word: "w")]
        #expect(story.madeTies(among: all).count <= Story.mostPairs)
    }

    @Test func manyNamesOfTheSameWordAreLookedForOnce() {
        let words = (0..<100_000).map { TimedWord(text: $0 % 5 == 0 ? "harbour" : "word", start: Double($0) / 3, end: Double($0) / 3 + 0.2) }
        var edits = CastEdits()
        edits.known = (0..<1_000).map { "Harbour" + String(repeating: "!", count: $0) }
        for name in edits.known { edits.kinds[name] = .place }
        quick(.seconds(8), "one look for all") {
            let found = edits.uses(in: words, people: [])
            #expect(found["Harbour"]?.count == 20_000)
            #expect(found.values.reduce(0) { $0 + $1.count } <= CastEdits.mostUses)
        }
    }

    /// The same as looking for each by itself.
    @Test func namesThatBeginAlikeAreEachFound() {
        let text = "The old harbour lay by Vale. Harbours, two harbours, and Mr. Vale Hart saw Jean-Paul's harbour wall; Vale Hart left"
        let words = text.split(separator: " ").enumerated().map { TimedWord(text: String($1), start: Double($0), end: Double($0) + 0.5) }
        var edits = CastEdits()
        edits.known = ["harbour", "harbour wall", "Vale", "Vale Hart", "Paul", "Jean-Paul", "Mr. Vale"]
        for name in ["harbour", "harbour wall"] { edits.kinds[name] = .place }
        let together = edits.uses(in: words, people: [])
        for name in edits.known {
            var one = edits
            one.known = [name]
            #expect(one.uses(in: words, people: [])[name] == together[name], "\(name)")
        }
        #expect(together["harbour"]?.count == 4 && together["Vale Hart"]?.count == 2 && together["harbour wall"]?.count == 1)
    }

    @Test func manyIdeasOfOneWordStaySmall() {
        let words = (0..<100_000).map { n -> TimedWord in
            let text = n % 5 == 0 ? "time" : n % 7 == 0 ? "end." : "word", at = Double(n) / 3
            return TimedWord(text: text, start: at, end: at + 0.2)
        }
        let book = CastBook(words: words, listened: base.heard(36_000), place: 36_000)
        quick(.seconds(10), "one look for all") {
            let ideas: [(name: String, lines: [CastPassage])] = (0..<300).map { n in (name: "time" + String(repeating: " ", count: n), lines: []) }
            let said = linesSaying(ideas, words: words, book: book)
            #expect(said.first??.lines.isEmpty == false)
            #expect(said.reduce(0) { $0 + ($1?.lines.count ?? 0) } <= 100_000)
        }
    }

    @Test func someoneOfThousandsOfNamesIsNamedQuickly() {
        let many = Dictionary(uniqueKeysWithValues: (0..<3_000).map { ($0 % 2 == 0 ? "Name\($0)abc" : "Ann Name\($0)abd", 1 + $0 % 5) })
        quick(.seconds(1), "only the commonest are weighed") { #expect(!displayName(many).isEmpty) }
        #expect(displayName(["Jack Ryan": 4, "Ryan": 20, "Jack": 9]) == "Jack Ryan")
    }

    /// A few of hundreds of names each, told to be one.
    @Test func manyMadeOneHaveNoMoreNamesThanAPersonCould() throws {
        let things = (0..<10).map { p in #"{"kind":"person","names":[\#((0..<400).map { #"{"name":"P\#(p) N\#($0)","type":"name","from":0,"said":[5]}"# }.joined(separator: ","))]}"# }
        let same = (1..<10).map { #"{"a":"P0 N0","b":"P\#($0) N0","from":1}"# }
        let door = try base.door(#"{"format":"book-map","version":1,"book":{"seconds":36000,"files":[{"fingerprint":"one"}]},"made":{"things":[\#(things.joined(separator: ","))],"links":[],"same":[\#(same.joined(separator: ","))],"scenes":[]}}"#)
        let story = try #require(door.story(listened: base.heard(36_000), place: 36_000, words: nil))
        #expect(story.people.allSatisfy { $0.spellings.count <= 500 } && story.people.reduce(0) { $0 + $1.spellings.count } == 4_000)
    }

    @Test func aSenderWroteNoMoreThanAPersonCould() throws {
        let joins = (0..<5_000).map { #"{"id":"join:\#($0)","what":"join","at":1,"value":{"names":["A\#($0)","B\#($0)"]}}"# }
        let long = (0..<200).map { n in #"{"id":"line:\#(n)","what":"line","at":1,"value":{"times":[\#((0..<900).map { String($0) }.joined(separator: ","))],"said":[],"kept":[]}}"# }
        let head = try JSONDecoder().decode(BookmapHead.self, from: Data(#"{"format":"book-map","version":1,"book":{},"made":{},"yours":[\#((joins + long + [#"{"id":"note:x","what":"note","at":1,"value":{"of":"x","text":"kept"}}"#]).joined(separator: ","))]}"#.utf8))
        #expect(head.entries.count { $0["what"]?.text == "join" } <= 500)
        #expect(head.entries.count { $0["what"]?.text == "line" } < 40)
        #expect(head.entries.last?["what"]?.text == "note", "what comes after is still read")
    }

    @Test func manyLinesPutRightStayQuick() throws {
        let story = try town(2, names: 1, said: 30_000)
        var edits = CastEdits()
        edits.lines = (0..<200).map { n in CastLineFix(times: (0..<20).map { Double((n * 20 + $0) * 3) }, said: Array(repeating: "P0 N0", count: 20), to: "P1 N0", kept: []) }
        quick(.seconds(6), "each is found where it is") {
            let made = edits.apply(to: story.people)
            #expect(made.reduce(0) { $0 + $1.mentions.count } == story.people.reduce(0) { $0 + $1.mentions.count })
            #expect(made.allSatisfy { $0.mentions == $0.mentions.sorted() && $0.mentions.count == $0.mentionSpellings.count })
        }
    }

    @Test func whatMadeSomeoneOfManyJoinsIsToldQuickly() throws {
        let story = try town(80, names: 3, said: 10), first = "P0 N0"
        var edits = CastEdits()
        edits.merged = (1..<80).map { [first, "P\($0) N0"] }
        let who = try #require(edits.apply(to: story.people).first { $0.spellings[first] != nil })
        quick(.seconds(15), "some of them, not the map again for each") {
            #expect(!castFixes(who, story: story, listened: base.heard(36_000), place: 36_000, edits: edits, words: nil).isEmpty)
        }
    }

    @Test func comingBackToACrowdIsQuick() {
        let times = stride(from: 5.0, to: 36_000, by: 9).map { $0 }, all = (0..<30).map { person($0, ["P\($0)"], times) }
        let scenes = (0..<1_500).map { Scene(start: Double($0) * 24, end: Double($0) * 24 + 23.9, people: all.map(\.id), lastLine: "", lastLineStart: Double($0) * 24) }
        let story = Story(people: all, scenes: scenes, links: Story.links(scenes), kind: .on, madeFrom: 0, music: false)
        var log = PlayLog()
        let noon = Date(timeIntervalSinceReferenceDate: 800_000_000)
        log.started(at: 30_000, now: noon, car: false)
        log.reached(36_000, now: noon + 6_000)
        log.stopped(at: 36_000, now: noon + 6_000)
        quick(.seconds(12), "each scene is found, not looked for") {
            #expect(!catchUp(story: story, words: [], listened: base.heard(36_000), place: 36_000, log: log, chapters: [], away: 90_000, castOn: true).lastPeople.isEmpty)
        }
    }

    @Test func theWholeMapDrawsNoMoreThanFits() throws {
        let things = (0..<900).map { #"{"kind":"place","names":[{"name":"P\#($0)","type":"name","from":0,"said":[\#((0...($0 % 7)).map { String($0 * 10 + 5) }.joined(separator: ","))]}]}"# }.joined(separator: ",")
        let door = try base.door(#"{"format":"book-map","version":1,"book":{"seconds":36000,"files":[{"fingerprint":"one"}]},"made":{"things":[\#(things)],"links":[],"scenes":[]}}"#)
        let story = try #require(door.story(listened: base.heard(36_000), place: 36_000, words: nil))
        let map = WholeMap(bookMap(story, listened: base.heard(36_000), place: 36_000, edits: CastEdits(), words: nil), kind: nil, everyone: true)
        #expect(map.nodes.count == WholeMap.most && map.total == 900)
        let spot = (from: CGPoint(x: 0, y: 0), to: CGPoint(x: 300, y: 300), width: 60.0)
        quick(.seconds(3), "words for some, the rest without") { #expect(mapWordSpots(Array(repeating: spot, count: 20_000), clear: []).count <= 200) }
    }

    // MARK: - What a file or a server says of a book

    @Test func aBookHasNoMoreChaptersThanABookCould() async throws {
        let root = try emptyFolder()
        let chapters = (0..<20_000).map { Chapter(title: String(repeating: "x", count: $0 == 0 ? 9_000 : 5), start: Double($0)) }
        var book = Book(title: "T", author: "", narrator: "", files: [BookFile(name: "a.mp3", duration: 90_000, fingerprint: "one")],
                        chapters: chapters, hasCover: false)
        book.speed = 900
        let library = try Library(folder: root)
        try await library.add(book)
        func check(_ kept: Book?) { #expect(kept?.chapters.count == Book.mostChapters && kept?.chapters.first?.title.count == 500 && kept?.speed == 3.5) }
        check(await library.book(book.id))
        try await library.update(book.id) { $0.chapters = chapters; $0.speed = 900 }
        check(await library.book(book.id))
        // One kept so before.
        let file = root.appending(path: "library.json")
        try Data(String(contentsOf: file, encoding: .utf8).replacing(#""speed" : 3.5"#, with: #""speed" : 900"#).utf8).write(to: file)
        #expect(await (try Library(folder: root)).book(book.id)?.speed == 3.5)
    }

    @Test func aBookOfNoLengthIsNotAtItsEnd() {
        var book = Book(title: "T", author: "", narrator: "", files: [BookFile(name: "a.mp3", duration: 0, fingerprint: "one")], chapters: [], hasCover: false)
        #expect(!book.isAtEnd(5_000) && book.opening(at: 5_000) == 5_000)
        book.files[0].duration = 600
        #expect(book.isAtEnd(599) && !book.isAtEnd(598))
    }

    @Test func aServersOtherSoundFilesKeepTheirNames() throws {
        let book = try Shelf.book(inItem: Data(#"{"id":"7","media":{"metadata":{"title":"x"},"tracks":[{"contentUrl":"/a","metadata":{"filename":"One.mpeg"}},{"contentUrl":"/b","metadata":{"filename":"Two.mpg"}}]}}"#.utf8))
        #expect(book.files.map(\.name) == ["One.mpeg", "Two.mpg"])
    }

    // MARK: - Which Mac it is

    @Test func twoMacsWithSomeOfTheSameBooksAreTwo() {
        func listed(_ all: [String]) -> [ShelfBook] { all.enumerated().map { ShelfBook(id: String($0 + 1), title: $1, author: "", narrator: "", duration: 600 + Double($1.utf8.reduce(0) { $0 + Int($1) }) * 10) } }
        func mine(_ all: [String]) -> [Book] { listed(all).map { Shelf.book(for: $0, connection: UUID(), id: UUID()) } }
        #expect(!Connecting.isSame(listed(["Emma", "Walden"]), as: mine(["Emma", "Dracula"])))
        #expect(!Connecting.isSame(listed(["Emma"]), as: mine(["Emma", "Dracula", "Walden"])), "most of them are not there to compare")
        #expect(Connecting.isSame(listed(["Emma", "Dracula", "Walden"]), as: mine(["Emma", "Dracula"])))
        let many = (0..<40).map { "Book \($0)" }
        #expect(Connecting.isSame(listed(many), as: mine(many.enumerated().map { $0 == 3 ? "Renamed" : $1 })), "one was renamed since")
    }

    /// Fetched books keep the titles in their files, and a title can be put right on the Mac: the length still tells.
    @Test func aMacWhoseTitlesChangedIsStillTheSame() {
        func listed(_ all: [(String, Double)]) -> [ShelfBook] { all.enumerated().map { ShelfBook(id: String($0 + 1), title: $1.0, author: "", narrator: "", duration: $1.1) } }
        let mine = listed([("Emma", 30_000), ("dracula_64kb", 41_234), ("Walden", 0)]).map { Shelf.book(for: $0, connection: UUID(), id: UUID()) }
        #expect(Connecting.isSame(listed([("Emma", 30_000), ("Dracula", 41_234.6), ("Walden", 0)]), as: mine))
        #expect(!Connecting.isSame(listed([("Emma", 30_000), ("Dracula", 41_234), ("Ulysses", 0)]), as: mine), "no length says nothing")
    }

    // MARK: - After a restore

    private func put(_ text: String, _ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }
    private func kept(_ title: String, _ names: [String]) -> Book {
        Book(title: title, author: "", narrator: "", files: names.enumerated().map { BookFile(name: $1, duration: 600, fingerprint: "shelf:\(title)/\($0)") }, chapters: [Chapter(title: title, start: 0)], hasCover: false)
    }

    @Test func aFileThatMayBeOfTwoBooksIsGivenToNeither() async throws {
        let library = try Library(folder: try emptyFolder()), from = try emptyFolder(), a = kept("A", ["01.mp3"]), c = kept("C", ["01.mp3"])
        try await library.add(a)
        try await library.add(c)
        let url = try put("audio", from.appending(path: "01.mp3")), back = await Importer(library: library, reader: FakeReader()).giveBack([url], move: true)
        #expect(back.left == [url] && back.books.isEmpty && !library.hasAudio(a) && !library.hasAudio(c))
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func aStrangersFileOfTheSameNameIsNotTaken() async throws {
        let library = try Library(folder: try emptyFolder()), from = try emptyFolder(), book = kept("A", ["01.mp3", "02.mp3"]), importer = Importer(library: library, reader: FakeReader())
        try await library.add(book)
        let alone = try put("a stranger", from.appending(path: "x/01.mp3"))
        #expect(await importer.giveBack([alone], move: true).left == [alone], "one of its files says too little")
        let all = [try put("one", from.appending(path: "y/01.mp3")), try put("two", from.appending(path: "y/02.mp3"))]
        let back = await importer.giveBack(all, move: true)
        #expect(back.books == [book] && back.left.isEmpty && library.hasAudio(book))
    }

    /// The right file, found by what was noted of it, takes the place of a wrong one, and is never thrown away for it.
    @Test func theRightFileTakesTheWrongOnesPlace() async throws {
        let library = try Library(folder: try emptyFolder()), from = try emptyFolder(), right = try put("right", from.appending(path: "01.mp3"))
        let book = Book(title: "A", author: "", narrator: "", files: [BookFile(name: "01.mp3", duration: 600, fingerprint: try fingerprint(of: right)), BookFile(name: "02.mp3", duration: 600, fingerprint: "other")], chapters: [], hasCover: false)
        try await library.add(book)
        let home = try put("wrong", library.folder(for: book.id).appending(path: "01.mp3"))
        _ = await Importer(library: library, reader: FakeReader()).giveBack([right], move: true)
        #expect(try String(contentsOf: home, encoding: .utf8) == "right")
    }

    /// Files that landed and were never read, as when the app was ended during a fetch.
    @Test func partsNobodyReadAreFreed() async throws {
        let library = try Library(folder: try emptyFolder())
        var book = kept("A", ["01.mp3"]), kept = kept("B", ["01.mp3"])
        for i in [0] { book.files[i].duration = 0; kept.files[i].duration = 0 }
        book.link = BookLink(folder: UUID(), path: "1")
        kept.link = BookLink(folder: UUID(), path: "2")
        kept.keep = true
        for one in [book, kept] {
            try await library.add(one)
            _ = try put("audio", library.folder(for: one.id).appending(path: "01.mp3"))
        }
        await library.freeParts()
        func there(_ one: Book) -> Bool { FileManager.default.fileExists(atPath: library.folder(for: one.id).appending(path: "01.mp3").path) }
        #expect(!there(book) && there(kept), "one that is to be fetched is put in their place")
    }
}
