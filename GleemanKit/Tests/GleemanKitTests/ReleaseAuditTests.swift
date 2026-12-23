import Foundation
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
}
