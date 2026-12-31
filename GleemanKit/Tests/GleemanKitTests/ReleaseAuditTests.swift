import Foundation
import os
import Testing
@testable import GleemanKit

/// What the checks before 1.2 found, each as it should be.
@Suite struct ReleaseAuditTests {
    private func book(_ title: String, number: Double? = nil, file: String = "p") -> Book {
        Book(title: title, author: "", narrator: "", series: number == nil ? nil : "S", seriesNumber: number,
             files: [BookFile(name: "\(file).mp3", duration: 100, fingerprint: file)], chapters: [Chapter(title: title, start: 0)], hasCover: false)
    }

    // MARK: - Numbers from a server

    @Test(arguments: ["1e300", "-1e300", "\"inf\"", "\"nan\"", "1e18"]) func aNumberNoBookHasIsNone(_ wild: String) throws {
        let one = try #require(try Shelf.books(inList: Data(#"{"results":[{"id":"a","media":{"numTracks":1,"duration":\#(wild),"size":\#(wild),"metadata":{"title":"x","series":[{"name":"S","sequence":\#(wild)}]}}}]}"#.utf8)).first)
        #expect(one.size == nil && one.seriesNumber == nil && one.duration == 0 && one.series == "S")
        let named = try Shelf.books(inList: Data(#"{"results":[{"id":"a","media":{"numTracks":1,"metadata":{"title":"x","seriesName":"S #1e300"}}}]}"#.utf8))
        #expect(named.first?.seriesNumber == nil)
        let item = Data(#"{"id":"a","userMediaProgress":{"currentTime":\#(wild),"lastUpdate":\#(wild)},"media":{"metadata":{"title":"x"},"tracks":[{"contentUrl":"/f","duration":\#(wild)}],"chapters":[{"title":"c","start":\#(wild)}]}}"#.utf8)
        let whole = try Shelf.book(inItem: item)
        #expect(whole.place == nil && whole.chapters.isEmpty && whole.files.first?.duration == 0)
    }

    @Test func theNumbersBooksHaveStay() throws {
        let one = try #require(try Shelf.books(inList: Data(#"{"results":[{"id":"a","media":{"numTracks":1,"duration":147600.5,"size":2147483648,"metadata":{"title":"x","series":[{"name":"S","sequence":"2.5"}]}}}]}"#.utf8)).first)
        #expect(one.size == 2_147_483_648 && one.seriesNumber == 2.5 && one.duration == 147_600.5)
    }

    /// One may have been kept by a Gleeman that took any number.
    @Test func aWildSeriesNumberInTheLibraryCanBeSaid() {
        #expect(numberWords(3) == "3" && numberWords(2.5) == "2.5")
        for wild in [1e300, -1e300, .infinity, .nan] { #expect(!numberWords(wild).isEmpty) }
        let far = [book("a", number: 1), book("b", number: 1e300, file: "q")]
        #expect(Series(name: "S", books: far).missing(after: far[0]).isEmpty)
        let gap = [book("a", number: 1), book("b", number: 9_999_999, file: "q")]
        #expect(Series(name: "S", books: gap).missing(after: gap[0]).isEmpty, "no series has millions of books")
        let near = [book("a", number: 1), book("b", number: 4, file: "q")]
        #expect(Series(name: "S", books: near).missing(after: near[0]) == [2, 3])
    }

    @Test func aWildPlaceOrDateCanBeSaid() throws {
        #expect(!Step.detail(RemotePlace(seconds: 1e300, at: Date(timeIntervalSince1970: -1e300), finished: false), chapters: [], now: .now).isEmpty)
        #expect(try !Step.body(seconds: 1, duration: 10, finished: true, at: Date(timeIntervalSince1970: 1e300)).isEmpty)
        #expect(try !Step.body(seconds: .infinity, duration: .nan, finished: true, at: .now).isEmpty)
        #expect(Step.settle(base: Listening(), mine: Listening(), theirs: Listening(speed: 1e300)).value.speed == 3.5)
        #expect(Step.settle(base: Listening(), mine: Listening(), theirs: Listening(speed: 1.3)).value.speed == 1.3)
    }

    // MARK: - Where a sign-in goes

    private actor Seen {
        var asked: [URLRequest] = []
        func note(_ request: URLRequest) { asked.append(request) }
    }

    /// Signed in over https, neither the pass nor its renewal goes out where anyone can read it.
    @MainActor @Test func aSignInMadeOverHTTPSStaysOnIt() async throws {
        let id = UUID(), seen = Seen()
        var pass = ShelfPass(access: "a", renewal: "long", secure: true)
        let signIns = SignIns(read: { _ in pass }, write: { new, _ in pass = new }, send: { request in
            await seen.note(request)
            return request.url?.path() == "/auth/refresh" ? (Data(#"{"user":{"accessToken":"b","refreshToken":"s"}}"#.utf8), 200)
                : (Data(), request.value(forHTTPHeaderField: "Authorization") == "b" ? 200 : 401)
        })
        func ask(_ base: String) async throws -> Int? {
            let base = URL(string: base)!
            return try await signIns.ask(id, at: base) { access in
                var request = URLRequest(url: base.appending(path: "api"))
                request.setValue(access, forHTTPHeaderField: "Authorization")
                return request
            }?.status
        }
        #expect(try await ask("http://192.168.1.5:13378") == nil)
        await #expect(throws: StepTrouble.unreachable) { try await signIns.renew(id, after: "a", at: URL(string: "http://192.168.1.5:13378")!) }
        #expect(await seen.asked.isEmpty)
        #expect(try await ask("https://shelf.test") == 200)
        #expect(pass == ShelfPass(access: "b", renewal: "s", secure: true), "a renewed one stays on https too")
        #expect(ShelfPass(kept: pass.kept) == pass)
        #expect(ShelfPass(kept: Data(#"{"access":"a","renewal":"r"}"#.utf8)) == ShelfPass(access: "a", renewal: "r"), "one kept before goes on as it did")
    }

    // MARK: - A map someone sent

    @Test func ideasThatShareANameDoNotGrow() throws {
        let sent = (0..<12).map { #"{"id":"idea:\#($0)","what":"idea","at":1,"value":{"name":"Loss"}}"# } + [#"{"id":"note:0","what":"note","at":1,"value":{"of":"0","text":"hi"}}"#]
        var edits = CastEdits()
        edits.keepIdea("Loss", at: 1)
        edits.stamp(.now, at: 1)
        edits.lay(try JSONDecoder().decode([JSONValue].self, from: Data("[\(sent.joined(separator: ","))]".utf8)))
        #expect(try JSONEncoder().encode(edits).count < 5_000)
        #expect(edits.ideas.count == 1)
    }

    /// An idea of theirs with the name of one here is the one here, with its note, its link and its moments.
    @Test func whatIsOnTheirIdeaComesToMine() throws {
        let theirs = UUID().uuidString, other = UUID().uuidString
        var edits = CastEdits()
        edits.keepIdea("Loss", at: 1)
        edits.stamp(.now, at: 1)
        let mine = try #require(edits.ideas.first).id.uuidString, link = ["idea:" + theirs, "Marta"].sorted().joined(separator: "|")
        let sent = """
        [{"id":"idea:\(theirs)","what":"idea","at":1,"value":{"name":"loss"}}, {"id":"idea:\(other)","what":"idea","at":1,"value":{"name":"Debt"}},
         {"id":"note:idea:\(theirs)","what":"note","at":1,"value":{"of":"idea:\(theirs)","text":"hi"}},
         {"id":"link:\(link)","what":"link","at":1,"value":{"a":"idea:\(theirs)","b":"Marta","word":"haunts"}},
         {"id":"moment:\(theirs):7.00","what":"moment","at":7,"value":{"idea":"\(theirs)","at":7}}]
        """
        edits.lay(try JSONDecoder().decode([JSONValue].self, from: Data(sent.utf8)))
        #expect(edits.notes["idea:" + mine] == "hi")
        #expect(edits.ties.contains { Set([$0.a, $0.b]) == ["idea:" + mine, "Marta"] })
        #expect(edits.ideas.first { $0.id.uuidString == mine }?.moments.contains { $0.at == 7 } == true)
        #expect(edits.ideas.count == 2)
    }

    @Test func aSceneFullOfPeopleStaysSmall() throws {
        let people = (0..<2_000).map { #"{"kind":"person","names":[{"name":"P\#($0)","type":"name","from":10,"said":[10,110]}]}"# }.joined(separator: ",")
        let scenes = (0..<200).map { _ in #"{"from":0,"to":100},{"from":101,"to":200}"# }.joined(separator: ",")
        let base = MapDoorTests()
        let door = try base.door(#"{"format":"book-map","version":1,"book":{"seconds":36000,"files":[{"fingerprint":"one"}]},"made":{"things":[\#(people)],"scenes":[\#(scenes)]}}"#)
        let clock = ContinuousClock.now, story = try #require(door.story(listened: base.heard(36_000), place: 36_000, words: nil))
        #expect(story.people.count == 2_000)
        #expect(story.links.reduce(0) { $0 + $1.scenes.count } <= Story.mostShared)
        #expect(story.scenes.allSatisfy { $0.people.count <= Story.mostInScene })
        #expect(ContinuousClock.now - clock < .seconds(20))
    }

    @Test func aMapHasNoMoreInItThanABookCouldHave() throws {
        func many(_ n: Int, _ one: String) -> String { Array(repeating: one, count: n).joined(separator: ",") }
        let json = #"{"format":"book-map","version":1,"book":{"files":[{"fingerprint":"one"}]},"made":{"things":[\#(many(9_000, #"{"kind":"person","names":[{"name":"A","from":1e300,"said":[1,1e300]}]}"#))],"scenes":[\#(many(30_000, #"{"from":0,"to":1}"#)),{"from":0,"to":1e300}]}}"#
        let map = try JSONDecoder().decode(MadeMap.self, from: Data(json.utf8))
        #expect(map.things.count == MadeMap.mostThings && map.scenes.count == MadeMap.mostScenes)
        #expect(map.things[0].names[0].told.from == nil && map.things[0].names[0].said == [1], "nor times no book has")
    }

    @Test func fewPeopleAreLinkedAsBefore() {
        let scenes = [Scene(start: 0, end: 1, people: [1, 2, 3], lastLine: "", lastLineStart: -1), Scene(start: 5, end: 6, people: [1, 3], lastLine: "", lastLineStart: -1)]
        #expect(Story.links(scenes) == [Link(a: 1, b: 3, scenes: [0, 5])])
    }

    // MARK: - Opening books

    /// Two asked for at once: the first is let go of, and what it does never runs beside the second.
    @MainActor @Test func theLastBookAskedForIsTheOneOpened() async {
        let openings = Openings(), a = UUID(), b = UUID(), c = UUID()
        var said: [String] = [], inside = 0
        func open(_ id: UUID, _ name: String) async {
            await openings.run(id) {
                inside += 1
                #expect(inside == 1, "never two at once")
                said.append("begin " + name)
                for _ in 0..<20 { await Task.yield() }
                if openings.isWanted(id) { said.append("play " + name) }
                inside -= 1
            }
        }
        let first = Task { await open(a, "a") }
        while said.isEmpty { await Task.yield() }
        let second = Task { await open(b, "b") }
        await Task.yield()
        let third = Task { await open(c, "c") }
        for one in [first, second, third] { await one.value }
        #expect(said == ["begin a", "begin c", "play c"], "one asked for in between is never begun")
        await open(c, "c")
        #expect(said.count == 5, "the same one can be asked for again")
    }

    /// Closing waits for an opening under way, and is done whatever is asked for next.
    @MainActor @Test func closingIsNeverPassedOver() async {
        let openings = Openings(), a = UUID(), b = UUID()
        var said: [String] = []
        let opening = Task { await openings.run(a) { said.append("a"); for _ in 0..<20 { await Task.yield() }; said.append(openings.isWanted(a) ? "a stays" : "a goes") } }
        while said.isEmpty { await Task.yield() }
        let closing = Task { await openings.close { said.append("closed") } }
        await Task.yield()
        let next = Task { await openings.run(b) { said.append("b") } }
        for one in [opening, closing, next] { await one.value }
        #expect(said == ["a", "a goes", "closed", "b"])
    }

    // MARK: - After a restore from a backup, which has no audio in it

    private func added(_ library: Library, files: Int = 1) async throws -> (book: Book, urls: [URL]) {
        let from = try emptyFolder(), reader = FakeReader(found: Found(duration: 600, cover: Data("cover".utf8)))
        let urls = try (1...files).map { n in
            let url = from.appending(path: "0\(n).mp3")
            try Data("audio \(n)".utf8).write(to: url)
            return url
        }
        let importer = Importer(library: library, reader: reader)
        let book = files == 1 ? try await importer.add(urls[0], move: false) : try await importer.add(together: urls, move: false)
        try await library.update(book.id) { $0.speed = 1.5; $0.title = "Mine" }
        return (try #require(await library.book(book.id)), urls)
    }

    private func importer(_ library: Library) -> Importer { Importer(library: library, reader: FakeReader(found: Found(duration: 600, cover: Data("cover".utf8)))) }

    @Test func aBookWithoutItsAudioTakesItsFileBack() async throws {
        let library = try Library(folder: try emptyFolder()), (book, urls) = try await added(library), folder = library.folder(for: book.id)
        try FileManager.default.removeItem(at: folder)
        // Half a file, from a time the app was stopped while it copied one.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("half".utf8).write(to: folder.appending(path: "coming-1"))
        // Under another name, as from another place.
        let again = urls[0].deletingLastPathComponent().appending(path: "copy.mp3")
        try FileManager.default.moveItem(at: urls[0], to: again)
        let back = await importer(library).giveBack([again], move: true)
        #expect(back.books == [book] && back.left.isEmpty, "with all that was known of it")
        #expect(library.hasAudio(book) && !FileManager.default.fileExists(atPath: again.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["01.mp3", "cover.jpg"])
        #expect(await library.books() == [book])
        try Data("audio 1".utf8).write(to: again)
        #expect(await importer(library).giveBack([again], move: true).left == [again], "nothing is missing now")
        #expect(FileManager.default.fileExists(atPath: again.path))
    }

    @Test func aBookOfManyFilesTakesThemBackTogetherOrOneByOne() async throws {
        let library = try Library(folder: try emptyFolder()), (book, urls) = try await added(library, files: 3)
        try FileManager.default.removeItem(at: library.folder(for: book.id))
        #expect(await importer(library).giveBack([urls[1]], move: false).left.isEmpty)
        #expect(!library.hasAudio(book))
        #expect(await importer(library).giveBack(urls, move: true).left.isEmpty)
        #expect(library.hasAudio(book) && urls.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        #expect(await library.books() == [book])
        #expect(try Data(contentsOf: library.folder(for: book.id).appending(path: "03.mp3")) == Data("audio 3".utf8))
    }

    /// The files of a book that was split, given back together with one nobody has: each goes to its own, and the last is left to be added.
    @Test func eachFileGoesToItsOwnBook() async throws {
        let library = try Library(folder: try emptyFolder()), from = try emptyFolder()
        var books: [Book] = [], urls: [URL] = []
        for n in 1...3 {
            let url = from.appending(path: "0\(n).mp3")
            try Data("part \(n)".utf8).write(to: url)
            urls.append(url)
            if n < 3 { books.append(try await importer(library).add(url, move: false)) }
        }
        for book in books { try FileManager.default.removeItem(at: library.folder(for: book.id)) }
        let back = await importer(library).giveBack(urls, move: true)
        #expect(back.books == books && back.left == [urls[2]])
        #expect(books.allSatisfy(library.hasAudio) && FileManager.default.fileExists(atPath: urls[2].path))
    }

    /// Only a file that is whole in the library is a copy too many.
    @Test func onlyCopiesAreTakenAway() async throws {
        let library = try Library(folder: try emptyFolder()), (book, urls) = try await added(library), other = urls[0].deletingLastPathComponent().appending(path: "other.mp3")
        try Data("other".utf8).write(to: other)
        await importer(library).clearCopies([urls[0], other])
        #expect(!FileManager.default.fileExists(atPath: urls[0].path) && FileManager.default.fileExists(atPath: other.path))
        try Data("audio 1".utf8).write(to: urls[0])
        try FileManager.default.removeItem(at: library.folder(for: book.id))
        await importer(library).clearCopies([urls[0]])
        #expect(FileManager.default.fileExists(atPath: urls[0].path))
    }

    /// Two files of one size with the same first and last mebibyte, and another middle: as a download that stopped half way, and the whole one.
    private func twoAlike(in folder: URL) throws -> (one: URL, other: URL) {
        let end = Data(repeating: 1, count: 1 << 20), one = folder.appending(path: "one.mp3"), other = folder.appending(path: "other.mp3")
        try (end + Data(repeating: 0, count: 1000) + end).write(to: one)
        try (end + Data(repeating: 7, count: 1000) + end).write(to: other)
        #expect(try fingerprint(of: one) == fingerprint(of: other))
        return (one, other)
    }

    @Test func aFileThatOnlyLooksLikeACopyIsKept() async throws {
        let library = try Library(folder: try emptyFolder()), (one, other) = try twoAlike(in: try emptyFolder())
        _ = try await importer(library).add(one, move: false)
        #expect(await importer(library).clearCopies([one, other]) == [other], "and it is said which")
        #expect(!FileManager.default.fileExists(atPath: one.path) && FileManager.default.fileExists(atPath: other.path))
    }

    /// One part of the book is here, and what is given back only looks like it.
    @Test func aFileThatOnlyLooksLikeThePartThatIsHereIsNotTakenForIt() async throws {
        let library = try Library(folder: try emptyFolder()), (one, other) = try twoAlike(in: try emptyFolder())
        let last = one.deletingLastPathComponent().appending(path: "last.mp3")
        try Data("last".utf8).write(to: last)
        let book = try await importer(library).add(together: [one, last], move: false), home = library.folder(for: book.id)
        try FileManager.default.removeItem(at: home.appending(path: "last.mp3"))
        let before = try Data(contentsOf: home.appending(path: "one.mp3"))
        let back = await importer(library).giveBack([other], move: true)
        #expect(back.left == [other] && back.books.isEmpty && back.failed.isEmpty)
        #expect(FileManager.default.fileExists(atPath: other.path))
        #expect(try Data(contentsOf: home.appending(path: "one.mp3")) == before)
    }

    /// A book that is only being opened is let go of too; one that is about to make way for another is waited for, and the other stays.
    @MainActor @Test func aBookBeingOpenedCanBeLetGoOf() async {
        let openings = Openings(), a = UUID(), b = UUID()
        var said: [String] = []
        func opening(_ id: UUID, _ name: String) -> Task<Void, Never> {
            Task { await openings.run(id) { said.append(name); for _ in 0..<20 { await Task.yield() }; if openings.isWanted(id) { said.append(name + " open") } } }
        }
        let first = opening(a, "a")
        while said.isEmpty { await Task.yield() }
        #expect(await openings.close(a) { said.append("closed") })
        await first.value
        #expect(said == ["a", "closed"])
        said = []
        let second = opening(b, "b")
        while said.isEmpty { await Task.yield() }
        #expect(await !openings.close(a) { said.append("closed") })
        await second.value
        #expect(said == ["b", "b open"])
    }

    // MARK: - Chapters found, and what is kept by their numbers

    private let words = (0..<24).map { TimedWord(text: "w\($0)", start: Double($0), end: Double($0) + 0.5) }

    /// Three files of eight seconds with two chapters each, the third heard and lined up.
    private func threeParts(_ library: Library) async throws -> (id: UUID, heard: URL, lined: URL) {
        let book = Book(title: "a", author: "", narrator: "", files: (1...3).map { BookFile(name: "0\($0).mp3", duration: 8, fingerprint: "\($0)") },
                        chapters: (0..<3).map { Chapter(title: "P\($0)", start: Double($0) * 8) }, hasCover: false)
        try await library.add(book)
        let folder = library.folder(for: book.id)
        for i in 1...3 { try makeChapteredMP3(["a", "b"], in: folder, name: "0\(i).mp3") }
        try HeardWords(words: words.filter { $0.start >= 16 }, done: [2]).write(to: folder.appending(path: HeardWords.fileName))
        try await ReadAlongStore { library.folder(for: $0) }.keep(TextMap(), chapter: 2, of: book.id)
        return (book.id, folder.appending(path: HeardWords.fileName), folder.appending(path: "read-along.json"))
    }
    private func finder(_ library: Library) -> ChapterFinder { ChapterFinder(library: library) { try await AVBookReader().chapters(of: $0) } }
    private func done(_ lined: URL) throws -> [Int] {
        (try #require((try JSONSerialization.jsonObject(with: Data(contentsOf: lined)) as? [String: Any])?["done"] as? [Int])).sorted()
    }

    /// The numbers could not be written: they are put right the next time, however often it is tried.
    @Test func numbersLeftBehindAreMovedLater() async throws {
        let root = try emptyFolder(), library = try Library(folder: root), (id, heard, lined) = try await threeParts(library), folder = library.folder(for: id)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        _ = await finder(library).run()
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        #expect(await library.book(id)?.chapters.count == 6)
        for _ in 0..<3 {
            _ = await finder(try Library(folder: root)).run()
            #expect(HeardWords.read(heard)?.done == [4, 5])
            #expect(try done(lined) == [4, 5])
        }
    }

    /// Stopped after one of the two was written, and before the library knew: it is not moved a second time.
    @Test func numbersMovedOnceAreNotMovedAgain() async throws {
        let root = try emptyFolder(), library = try Library(folder: root), (id, heard, lined) = try await threeParts(library), before = try Data(contentsOf: lined)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: lined.path)
        let old = try #require(await library.book(id))
        _ = try await library.note(chapters: [id: ChapterFinder.Answer(had: old.chapters, chapters: (0..<6).map { Chapter(title: "\($0)", start: Double($0) * 4) })])
        #expect(HeardWords.read(heard)?.done == [2], "nothing is moved while everything else waits for the library")
        let kept = try Data(contentsOf: root.appending(path: "library.json"))
        #expect(await finder(library).fill(old).chapters.count == 6)
        #expect(HeardWords.read(heard)?.done == [4, 5])
        // As if the app had stopped before that was noted, with only the words written.
        try kept.write(to: root.appending(path: "library.json"))
        try? FileManager.default.removeItem(at: lined)
        try before.write(to: lined)
        _ = await finder(try Library(folder: root)).run()
        #expect(HeardWords.read(heard)?.done == [4, 5])
        #expect(try done(lined) == [4, 5])
        #expect(await (try Library(folder: root)).chapterMoves().isEmpty)
    }

    /// The first launch goes through many long books, and one is opened meanwhile.
    @Test func theLibraryAnswersWhileNumbersAreMoved() async throws {
        let root = try emptyFolder(), library = try Library(folder: root), many = (0..<390_000).map { TimedWord(text: "word", start: Double($0) / 3, end: Double($0) / 3 + 0.2) }
        let starts = (0..<50).map { Chapter(title: "P\($0)", start: Double($0) * 3_000) }, finer = (0..<100).map { Chapter(title: "C\($0)", start: Double($0) * 1_500) }
        var answers: [UUID: ChapterFinder.Answer] = [:]
        for n in 0..<3 {
            let book = Book(title: "b\(n)", author: "", narrator: "", files: [BookFile(name: "a.mp3", duration: 150_000, fingerprint: "\(n)")], chapters: starts, hasCover: false)
            try await library.add(book)
            try FileManager.default.createDirectory(at: library.folder(for: book.id), withIntermediateDirectories: true)
            try HeardWords(words: many, done: Set(0..<44)).write(to: library.folder(for: book.id).appending(path: HeardWords.fileName))
            answers[book.id] = ChapterFinder.Answer(had: starts, chapters: finer)
        }
        let clock = ContinuousClock.now
        let changed = try await library.note(chapters: answers)
        #expect(changed.count == 3 && ContinuousClock.now - clock < .seconds(0.5))
        let moving = Task { await ChapterFinder(library: library) { _ in [] }.run() }
        var longest = Duration.zero, asked = 0
        while await !library.chapterMoves().isEmpty, asked < 5_000 {
            let began = ContinuousClock.now
            _ = await library.books()
            longest = max(longest, ContinuousClock.now - began)
            asked += 1
            try await Task.sleep(for: .milliseconds(5))
        }
        _ = await moving.value
        #expect(longest < .seconds(0.5))
        #expect(HeardWords.read(library.folder(for: try #require(changed.first)).appending(path: HeardWords.fileName))?.done == Set(0..<88))
    }

    // MARK: - In step

    /// Disconnecting parts the marks from books that are not on the phone. Connecting again without it keeps them.
    @Test func aMacThatForgotThisPhoneIsConnectedAgainWithoutDisconnecting() {
        let said = Step.trouble(mac: true, problem: .refused)
        #expect(said == "VoxCarrel no longer knows this iPhone. Add it there again, then connect with the new code. Do not disconnect first: books that are not on this iPhone would lose their marks.")
    }

    @Test func descriptionsAreTidiedOnlyWhenTheyAreNew() async throws {
        let folder = try emptyFolder(), text = String(repeating: "<p>A fine book &amp; a long one, told well.</p> ", count: 32)
        let items = (0..<5_000).map { #"{"id":"\#($0)","media":{"numTracks":1,"duration":10,"metadata":{"title":"x","description":"\#(text) \#($0)"}}}"# }.joined(separator: ",")
        let data = Data("{\"results\":[\(items)]}".utf8), listed = try await Shelf.listed(data)
        #expect(listed == (try Shelf.books(inList: data)))
        let all = listed.prefix(300).map { (folder: folder.appending(path: $0.id), said: $0.descriptions) }
        let tidied = OSAllocatedUnfairLock(initialState: 0)
        #expect(await BookAbout.$tidied.withValue(tidied) { await BookAbout.note(all) } == 300)
        #expect(tidied.withLock { $0 } == 300)
        #expect(await BookAbout.$tidied.withValue(tidied) { await BookAbout.note(all) } == 0)
        #expect(tidied.withLock { $0 } == 300, "the same words again are not looked at")
        #expect(BookAbout.read(all[7].folder) == .text(try #require(listed[7].about)))
        try FileManager.default.removeItem(at: all[7].folder)
        #expect(await BookAbout.note([all[7], (all[8].folder, ["<b>New</b>"])]) == 2, "unless they went, or are others")
        #expect(BookAbout.read(all[8].folder) == .text("New"))
    }

    @Test func listingFiveThousandBooksTidiesNothing() throws {
        let text = String(repeating: "<p>A fine book &amp; a long one, told well.</p> ", count: 32)
        let items = (0..<5_000).map { #"{"id":"\#($0)","media":{"numTracks":1,"duration":10,"metadata":{"title":"x","description":"\#(text)"}}}"# }.joined(separator: ",")
        let data = Data("{\"results\":[\(items)]}".utf8), before = ContinuousClock.now
        _ = try Shelf.books(inList: data)
        #expect(ContinuousClock.now - before < .seconds(2))
    }

    // MARK: - Found when the fixes were reviewed

    /// A sound another computer says is kept with the book, which is opened at launch: nothing in it may stop the app.
    @Test(arguments: ["[-14,0,0,0,0,0]", "[1e300,0,0,0,0,0]", "[1,2]", "[0,0,0,0,0,0,0,0,0,900]", "[]"])
    func aWildSoundCanBePlayed(_ bands: String) throws {
        let sound = try JSONDecoder().decode(Sound.self, from: Data(#"{"preset":"custom","from":"warmer","bands":\#(bands)}"#.utf8))
        #expect(sound.bands.count == soundBands.count && sound.bands.allSatisfy { abs($0) <= soundReach })
        var kept = Sound(.custom)
        kept.bands = [-14, 1e300, .nan, 0, 0, 0, 7, 8, 9]
        let state = SoundState(sound: kept, evens: true)
        #expect(SoundState(packed: state.packed).evens && !SoundState(packed: state.packed).louder)
    }

    @Test func aSoundAListenerMadeStays() throws {
        var sound = Sound(.custom)
        for (band, gain) in [-12, 3.5, 0, 12, -0.5, 1].enumerated() { sound.set(band: band, to: gain) }
        #expect(try JSONDecoder().decode(Sound.self, from: JSONEncoder().encode(sound)) == sound)
        #expect(SoundState(packed: SoundState(sound: sound, evens: false).packed).gains == sound.bands)
    }

    @Test func oneNameTooManyIsNotCounted() throws {
        let names = (0..<20_000).map { #"{"name":"N\#($0)","said":[\#($0)]}"# }.joined(separator: ",")
        let map = try JSONDecoder().decode(MadeMap.self, from: Data(#"{"format":"book-map","version":1,"book":{"files":[{"fingerprint":"one"}]},"made":{"things":[{"kind":"person","names":[\#(names)]}],"scenes":[]}}"#.utf8))
        #expect(map.things[0].names.count == MadeMap.mostNames)
    }

    /// A long book of music: the same fifty people in each of 300 chapters.
    @Test func theLastChaptersOfALongBookAreLinkedToo() {
        let scenes = (0..<300).map { n in Scene(start: Double(n) * 100, end: Double(n) * 100 + 90, people: Array(1...50), lastLine: "", lastLineStart: -1) }
        #expect(Story.links(scenes).allSatisfy { $0.scenes.count == 300 } && Story.links(scenes).count == 1_225)
    }

    /// Signed in again over https while an older pass was being renewed over http.
    @MainActor @Test func aNewSecurePassIsNotSentWhereTheOldOneWas() async throws {
        let id = UUID(), sent = Sent()
        var pass: ShelfPass? = ShelfPass(access: "a", renewal: "r")
        let signIns = SignIns(read: { _ in pass }, write: { new, _ in pass = new }, send: { request in
            await sent.add(request.value(forHTTPHeaderField: "Authorization") ?? "")
            if request.url?.path == "/auth/refresh" { await MainActor.run { pass = ShelfPass(access: "safe", renewal: "s", secure: true) }; return (Data(), 401) }
            return (Data(), 401)
        })
        let answer = try await signIns.ask(id, at: URL(string: "http://192.168.1.5:13378")!) { access in
            var request = URLRequest(url: URL(string: "http://192.168.1.5:13378/api/me")!)
            request.setValue(access, forHTTPHeaderField: "Authorization")
            return request
        }
        #expect(answer == nil)
        #expect(await !sent.all.contains("safe"))
    }
    private actor Sent { var all: [String] = []; func add(_ one: String) { all.append(one) } }

    /// The same jingle twice in one book.
    @Test func twoFilesThatAreTheSameBothComeBack() async throws {
        let library = try Library(folder: try emptyFolder()), from = try emptyFolder()
        let urls = try ["01.mp3", "02.mp3", "03.mp3"].map { name in
            let url = from.appending(path: name)
            try Data((name == "02.mp3" ? "voice" : "jingle").utf8).write(to: url)
            return url
        }
        let book = try await importer(library).add(together: urls, move: false)
        try FileManager.default.removeItem(at: library.folder(for: book.id))
        #expect(await importer(library).giveBack(urls, move: true).left.isEmpty)
        #expect(library.hasAudio(book))
    }

    /// The numbers could not be moved, and more is heard meanwhile: what is read goes by the chapters there are now, and says so.
    @Test func wordsHeardWhileAMoveWaitsAreCountedRight() async throws {
        let root = try emptyFolder(), library = try Library(folder: root), (id, heard, _) = try await threeParts(library), folder = library.folder(for: id)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        _ = await finder(library).run()
        #expect(await !library.chapterMoves().isEmpty)
        var words = try #require(await library.heardWords(id))
        #expect(words.done == [4, 5])
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        let book = try #require(await library.book(id))
        words.add([], from: 0, to: 4)
        words.close(chapters: book.chapters, duration: book.duration)
        try words.write(to: heard)
        _ = await finder(try Library(folder: root)).run()
        #expect(HeardWords.read(heard)?.done == [0, 4, 5])
    }

    /// Words read before the book got its chapters, and written after: they still say which chapters they go by.
    @Test func wordsHeldThroughAMoveSayWhatTheyGoBy() async throws {
        let root = try emptyFolder(), library = try Library(folder: root), (id, heard, _) = try await threeParts(library)
        let held = try #require(await library.heardWords(id))
        _ = await finder(library).run()
        try held.write(to: heard)
        #expect(await library.heardWords(id)?.done == [4, 5])
    }

    /// The chapters change again while the numbers are moved for the change before.
    @Test func aMoveThatWasOvertakenStillWaits() async throws {
        let library = try Library(folder: try emptyFolder()), (id, heard, _) = try await threeParts(library), old = try #require(await library.book(id)).chapters
        func give(_ n: Int, had: [Chapter]) async throws -> [Chapter] {
            let new = (0..<n).map { Chapter(title: "\($0)", start: Double($0) * 24 / Double(n)) }
            try await library.refill(id) { $0.chapters = new }
            return new
        }
        let six = try await give(6, had: old), move = await ChapterMoves.shared.finish([id], in: library)
        _ = try await give(12, had: six)
        try await library.moved(move)
        #expect(await library.chapterMoves() == [id])
        await library.finishMoves(of: [id])
        #expect(HeardWords.read(heard)?.done == Set(8...11))
        #expect(await library.chapterMoves().isEmpty)
    }

    /// A book opened by the listener is left for later, also when the run had begun.
    @Test func aBookTakenUpDuringTheRunIsLeft() async throws {
        let library = try Library(folder: try emptyFolder()), (id, heard, _) = try await threeParts(library), asked = Sent()
        _ = await finder(library).run { ids in
            await asked.add("")
            return await asked.all.count > 1 ? ids : []
        }
        #expect(HeardWords.read(heard)?.done == [2])
        #expect(await library.chapterMoves() == [id])
    }

    /// A press of play waits for the book it was meant for.
    @Test func playWaitsForItsOwnBook() {
        let a = UUID(), b = UUID(), now = Date.now
        var wish = PlayWish()
        func plays(_ id: UUID) -> Bool { wish.taken(id) }
        wish.ask(b, now: now)
        wish.begins(b, now: now + 60)
        #expect(plays(b), "however long it took")
        #expect(!plays(b), "once")
        wish.ask(a, now: now)
        wish.chosen(a)
        #expect(plays(a), "looking at the same book takes nothing back")
        wish.ask(a, now: now)
        wish.begins(b, now: now)
        #expect(!plays(b), "another opened only to be looked at does not start")
        wish.ask(nil, now: now)
        wish.begins(a, now: now + 10)
        #expect(plays(a), "the headphones, before any book was open")
        wish.ask(nil, now: now)
        wish.begins(a, now: now + 16)
        #expect(!plays(a), "but not long after")
        wish.ask(b, now: now)
        wish.clear()
        wish.begins(b, now: now)
        #expect(!plays(b), "paused while it waited its turn")
    }

    /// No room, or a folder that cannot be written: it is said, and the file is not taken for one that is here already.
    @Test func aFileThatCannotBeGivenBackSaysWhy() async throws {
        let library = try Library(folder: try emptyFolder()), (book, urls) = try await added(library), folder = library.folder(for: book.id)
        try FileManager.default.removeItem(at: folder.appending(path: "01.mp3"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        let back = await importer(library).giveBack(urls, move: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        #expect(back.books.isEmpty && back.left.isEmpty && back.failed.map(\.url) == urls)
        #expect(FileManager.default.fileExists(atPath: urls[0].path))
    }

    @Test func aNewFileAmongKnownOnesIsFound() async throws {
        let library = try Library(folder: try emptyFolder()), (_, urls) = try await added(library, files: 3), other = urls[0].deletingLastPathComponent().appending(path: "04.mp3")
        try Data("audio 4".utf8).write(to: other)
        #expect(await importer(library).new(urls + [other]) == [other])
        #expect(await importer(library).new(urls).isEmpty)
    }
}
