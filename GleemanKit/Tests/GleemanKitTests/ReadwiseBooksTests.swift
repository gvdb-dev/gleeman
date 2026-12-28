import Foundation
import Testing
@testable import GleemanKit

private let start = Date(timeIntervalSince1970: 1_797_000_000)
private func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

/// A log of stretches, each given as minutes on the clock and the seconds of the book it covered.
/// The same stretch of the same book always has the same id, as it has in the app.
private func log(_ stretches: [(Double, Double, Double, Double)], of book: UUID = UUID()) -> PlayLog {
    struct Kept: Encodable { var visits: [Visit] }
    let visits = stretches.map { began, ended, from, to in
        let tail = String(format: "%012d", Int(began * 10))
        return Visit(id: UUID(uuidString: book.uuidString.prefix(24) + tail)!, kind: .played, from: from, to: to, began: at(began), ended: at(ended))
    }
    return try! JSONDecoder().decode(PlayLog.self, from: JSONEncoder().encode(Kept(visits: visits)))
}

@Suite struct ListeningSessionTests {
    private func sessions(_ log: PlayLog, now: Double, seen: Set<UUID> = [], since: Double = -1) -> [ListeningSession] {
        ListeningSession.finished(in: log, seen: seen, since: at(since), now: at(now), zone: "Europe/London").map(\.session).filter(\.isLongEnough)
    }

    @Test func aShortBreakStaysInOneSession() {
        let all = sessions(log([(0, 10, 0, 600), (15, 25, 595, 1195)]), now: 60)
        #expect(all.count == 1)
        #expect(all[0].from == 0 && all[0].to == 1195 && all[0].paused == 300)
        #expect(all[0].began == at(0) && all[0].ended == at(25))
    }

    @Test func aBreakOfTenMinutesStartsAnother() {
        #expect(sessions(log([(0, 10, 0, 600), (20, 30, 600, 1200)]), now: 60).count == 2)
    }

    @Test func aBigJumpStartsAnotherSoWhatWasSkippedNeverCounts() {
        var log = PlayLog()
        log.started(at: 0, now: at(0), car: false)
        log.jumped(from: 300, to: 3000, now: at(5), playing: true, car: false)
        log.stopped(at: 3300, now: at(10))
        let all = sessions(log, now: 60)
        #expect(all.map(\.from) == [0, 3000])
        #expect(all.map(\.to) == [300, 3300])
    }

    @Test func aMoveMadeWhilePausedStartsAnotherToo() {
        #expect(sessions(log([(0, 5, 0, 300), (6, 11, 900, 1200)]), now: 60).count == 2)
    }

    @Test func underAMinuteIsNotSentButIsDealtWith() {
        let all = ListeningSession.finished(in: log([(0, 0.9, 0, 54)]), seen: [], since: at(-1), now: at(60), zone: "UTC")
        #expect(all.count == 1)
        #expect(!all[0].session.isLongEnough)
        #expect(all[0].visits.count == 1)
    }

    @Test func aSessionThatMayStillGoOnWaits() {
        let one = log([(0, 10, 0, 600)])
        #expect(sessions(one, now: 19).isEmpty)
        #expect(sessions(one, now: 20).count == 1)
    }

    @Test func theSessionPlayingNowWaits() {
        var one = log([(0, 10, 0, 600)])
        one.started(at: 600, now: at(12), car: false)
        one.reached(2400, now: at(42))
        #expect(sessions(one, now: 42).isEmpty)
    }

    @Test func whatWasSeenOrCameBeforeTheSwitchIsLeftOut() {
        let one = log([(0, 10, 0, 600), (30, 40, 600, 1200)])
        #expect(sessions(one, now: 90, seen: [one.visits[0].id]).map(\.from) == [600])
        #expect(sessions(one, now: 90, since: 20).map(\.from) == [600])
    }
}

/// What the line under Send my listening has to say.
@Suite struct ComingSessionTests {
    private func heard(_ log: PlayLog, id: UUID = UUID(), sample: Bool = false) -> HeardBook {
        HeardBook(id: id, title: "Walden", author: "Henry David Thoreau", seconds: 40_000, finished: nil, sample: sample, log: log)
    }
    private func listening(since: Date? = at(-1)) async -> ReadwiseListening {
        let one = ReadwiseListening(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)) { _ in throw ReadwiseListening.Problem.offline }
        if let since { await one.turnOn(since: since) }
        return one
    }

    @Test func oneJustStoppedGoesTenMinutesAfterItsEnd() async {
        #expect(await listening().coming([heard(log([(0, 5, 0, 300)]))], now: at(6)) == .after(at(15)))
    }
    @Test func aShortPauseIsCountedFromTheLastStop() async {
        #expect(await listening().coming([heard(log([(0, 0.8, 0, 51), (2, 2.5, 48, 78)]))], now: at(3)) == .after(at(12.5)))
    }
    @Test func onceTenMinutesAreOverNothingIsComing() async {
        #expect(await listening().coming([heard(log([(0, 5, 0, 300)]))], now: at(15)) == nil)
    }
    @Test func theOnePlayingComesFirst() async {
        var one = log([(0, 5, 0, 300)])
        one.started(at: 300, now: at(6), car: false)
        #expect(await listening().coming([heard(one), heard(log([(0, 5, 0, 300)]))], now: at(6.1)) == .playing)
    }
    @Test func underAMinuteIsTooShort() async {
        #expect(await listening().coming([heard(log([(0, 0.5, 0, 30)]))], now: at(1)) == .tooShort)
    }
    @Test func aLongOneCountsBeforeAShortOne() async {
        #expect(await listening().coming([heard(log([(0, 5, 0, 300), (6, 6.5, 2000, 2030)]))], now: at(7)) == .after(at(15)))
    }
    @Test func aBookKeptToOneselfAndTheSampleAreNotMentioned() async {
        let id = UUID(), one = await listening(), mine = heard(log([(0, 5, 0, 300)]), id: id)
        await one.know(mine)
        await one.keepToMyself(id)
        #expect(await one.coming([mine, heard(log([(0, 5, 0, 300)]), sample: true)], now: at(6)) == nil)
    }
    @Test func nothingIsComingWhileItIsOffOrFromBeforeItWasTurnedOn() async {
        let book = heard(log([(0, 5, 0, 300)]))
        #expect(await listening(since: nil).coming([book], now: at(6)) == nil)
        #expect(await listening(since: at(5.5)).coming([book], now: at(6)) == nil)
    }
}

@Suite struct ReadwiseMatchTests {
    private func book(_ id: Int, _ title: String, _ author: String?, shelf: String = "want_to_read") -> ReadwiseBook {
        ReadwiseBook(id: id, title: title, author: author, shelf: shelf)
    }

    @Test func oneBookWithTheNameAndAuthorIsIt() {
        let all = [book(1, "Middlemarch", "George Eliot"), book(2, "Walden", "Henry David Thoreau")]
        #expect(ReadwiseBook.match(title: "middlemarch (Unabridged)", author: "Eliot, George", in: all) == .one(all[0]))
    }
    @Test func twoThatFitAreAsked() {
        let all = [book(1, "Emma", "Jane Austen"), book(2, "Emma (Annotated)", "Jane Austen")]
        #expect(ReadwiseBook.match(title: "Emma", author: "Jane Austen", in: all) == .some(all))
    }
    @Test func aLongerNameIsOnlyASuggestion() {
        let all = [book(1, "Dune: Messiah", "Frank Herbert")]
        #expect(ReadwiseBook.match(title: "Dune", author: "Frank Herbert", in: all) == .some(all))
        let both = all + [book(2, "Dune", "Frank Herbert")]
        #expect(ReadwiseBook.match(title: "Dune", author: "Frank Herbert", in: both) == .one(both[1]))
    }
    @Test func anotherAuthorOrTheDeletedShelfIsNotIt() {
        #expect(ReadwiseBook.match(title: "Emma", author: "Jane Austen", in: [book(1, "Emma", "Alexander McCall Smith"), book(2, "Emma", "Jane Austen", shelf: "deleted")]) == .none)
    }
    @Test func aBookWithNoAuthorIsAlwaysAsked() {
        #expect(ReadwiseBook.match(title: "Emma", author: "", in: []) == .some([]))
    }
}

@Suite struct ReadwiseNumberTests {
    private let emma = BookNumbers(isbn: "978-0-14-143958-7", asin: nil)
    private func book(_ id: Int, _ title: String, isbn: String? = nil, asin: String? = nil, shelf: String = "want_to_read") -> ReadwiseBook {
        ReadwiseBook(id: id, title: title, author: "Jane Austen", shelf: shelf, numbers: BookNumbers(isbn: isbn, asin: asin))
    }

    @Test func anISBNIsKeptInOneForm() {
        #expect(emma?.isbn == "9780141439587")
        #expect(BookNumbers(isbn: "0-14-143958-0", asin: nil)?.isbn == "9780141439587")
        #expect(BookNumbers(isbn: "urn:isbn:9780141439587", asin: " b002ri9176 ") == BookNumbers(isbn: "9780141439587", asin: "B002RI9176"))
    }
    @Test func aWrongNumberIsNone() {
        #expect(BookNumbers(isbn: "9780141439588", asin: nil) == nil)
        #expect(BookNumbers(isbn: "unknown", asin: "n/a") == nil)
        #expect(BookNumbers(isbn: "0000000000", asin: "") == nil)
    }
    @Test func theSameNumberIsTheBookWhateverItsTitle() {
        let all = [book(1, "Emma: A Novel in Three Volumes", isbn: "9780141439587"), book(2, "Persuasion")]
        #expect(ReadwiseBook.match(title: "Austen - Emma", author: "", numbers: emma, in: all) == .one(all[0]))
        let kindle = [book(3, "Emma (Penguin Classics)", asin: "B002RI9176")]
        #expect(ReadwiseBook.match(title: "Emma 1815", author: "Jane Austen", numbers: BookNumbers(isbn: nil, asin: "B002RI9176"), in: kindle) == .one(kindle[0]))
    }
    @Test func theNumberSettlesTwoThatFit() {
        let all = [book(1, "Emma"), book(2, "Emma (Annotated)", isbn: "9780141439587")]
        #expect(ReadwiseBook.match(title: "Emma (Annotated)", author: "Jane Austen", numbers: emma, in: [book(1, "Emma (Annotated)"), all[1]]) == .one(all[1]))
    }
    @Test func aNumberAgainstAClearTitleIsAsked() {
        let all = [book(1, "Emma"), book(2, "Persuasion", isbn: "9780141439587")]
        #expect(ReadwiseBook.match(title: "Emma", author: "Jane Austen", numbers: emma, in: all) == .some([all[1], all[0]]))
    }
    @Test func onePartOfABookIsStillAsked() {
        let all = [book(1, "Emma", isbn: "9780141439587")]
        #expect(ReadwiseBook.match(title: "Emma (Part 1 of 3)", author: "Jane Austen", numbers: emma, in: all) == .some(all))
    }
    @Test func theDeletedShelfIsLeftOut() {
        #expect(ReadwiseBook.match(title: "Emma", author: "Jane Austen", numbers: emma, in: [book(1, "Emma", isbn: "9780141439587", shelf: "deleted")]) == .none)
    }
}

/// Stands in for Readwise Books: keeps books and sessions, and answers as its pages say it does.
private actor Pretend {
    var books: [Int: [String: Any]] = [:]
    var sessions: [Int: [String: Any]] = [:]
    var calls: [String] = []
    var status: Int?
    /// Does what it is asked, then the answer is lost on the way back.
    var loseAnswerTo: String?
    /// Runs while an answer is on its way, for what the listener does meanwhile.
    var meanwhile: (call: String, what: @Sendable () async -> Void)?
    private var next = 100
    /// What adding a book there finds under another name.
    var alias: Int?

    func add(_ id: Int, _ title: String, _ author: String, shelf: String, total: Int? = nil) {
        books[id] = ["id": id, "title": title, "author": author, "status": shelf]
        if let total { books[id]!["manual_total_seconds"] = total }
    }
    /// A book no call about goes well, and what is answered.
    var sore: (book: Int, status: Int)?
    /// Says no to a new length, as while a reading session is open there.
    var keepsLength = false
    func hurt(_ book: Int, _ status: Int) { sore = (book, status) }
    func keepLength() { keepsLength = true }
    func fail(_ status: Int?) { self.status = status }
    func lose(_ call: String?) { loseAnswerTo = call }
    func during(_ call: String, _ what: @escaping @Sendable () async -> Void) { meanwhile = (call, what) }
    func know(_ id: Int) { alias = id }
    /// The book there that a number of any edition leads to.
    private var editions: [String: Int] = [:]
    private(set) var products: [[String: String]] = []
    func edition(_ number: String, is id: Int) { editions[number] = id }
    func count() -> Int { books.count }
    func forget(_ id: Int) { books[id] = nil }
    func clearCalls() { calls = [] }
    func shelf(_ id: Int) -> String? { books[id]?["status"] as? String }
    func value(_ key: String, of id: Int) -> String? { books[id]?[key].map { "\($0)" } }
    func spans() -> [String] { sessions.values.map { "\($0["book_id"]!):\($0["seconds_at_start"]!)-\($0["seconds_at_end"]!)" }.sorted() }
    func posted(_ key: String) -> [String] { sessions.values.map { "\($0[key]!)" } }

    func answer(_ request: URLRequest) async throws -> (Int, Data) {
        let call = "\(request.httpMethod!) \(request.url!.lastPathComponent)"
        if let now = meanwhile, now.call == call {
            meanwhile = nil
            // Done there first, then something happens here before the answer arrives.
            let answer = try reply(request)
            await now.what()
            return answer
        }
        return try reply(request)
    }

    private func reply(_ request: URLRequest) throws -> (Int, Data) {
        let parts = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!, name = parts.path.split(separator: "/").last!
        let call = "\(request.httpMethod!) \(name)"
        calls.append(call)
        if let status { return (status, Data(#"{"error":{"code":"x","message":"x","details":[]}}"#.utf8)) }
        let query = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value!) }) { $1 }
        let items = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["items"] as? [[String: Any]] ?? []
        if let sore, items.contains(where: { ($0["book_id"] ?? $0["id"]) as? Int == sore.book }) { return (sore.status, Data("{}".utf8)) }
        var results: [[String: Any]] = []
        switch call {
        case "GET books":
            let ids = query["ids"].map { Set($0.split(separator: ",").compactMap { Int($0) }) }
            results = books.values.filter { ids?.contains($0["id"] as! Int) ?? true }.sorted { $0["id"] as! Int > $1["id"] as! Int }
        case "POST books":
            for item in items {
                if let alias {
                    if let status = item["status"] { books[alias]!["status"] = status }
                    results.append(["status": "existing", "book_id": alias])
                    continue
                }
                var book = item
                let product = book.removeValue(forKey: "product") as! [String: Any]
                products.append(product as! [String: String])
                if let id = ["isbn", "asin"].compactMap({ product[$0] as? String }).compactMap({ editions[$0] }).first {
                    if books[id]!["status"] as? String == "deleted" { books[id]!["status"] = "want_to_read" }
                    results.append(["status": "existing", "book_id": id])
                    continue
                }
                next += 1
                book["id"] = next; book["title"] = product["title"] ?? "By ISBN"; book["author"] = product["author"] ?? "Someone"
                book["status"] = item["status"] ?? "want_to_read"
                books[next] = book
                results.append(["status": "created", "book_id": next])
            }
        case "PATCH books":
            for item in items {
                let id = item["id"] as! Int
                if keepsLength, item["manual_total_seconds"] != nil { results.append(["id": id, "status": "error", "error": ["code": "invalid_value"]]); continue }
                guard books[id] != nil else { results.append(["id": id, "status": "error", "error": ["code": "not_found"]]); continue }
                books[id]!.merge(item) { $1 }
                results.append(["id": id, "status": "updated"])
            }
        case "DELETE books":
            for id in query["ids"]!.split(separator: ",").compactMap({ Int($0) }) { books[id]!["status"] = "deleted"; results.append(["id": id, "status": "deleted"]) }
        case "GET sessions":
            let id = query["book_ids"].map { Int($0)! }, after = query["started_after"] ?? "", before = query["started_before"] ?? "9"
            results = sessions.values.filter { (id == nil || $0["book_id"] as! Int == id) && ($0["started_at"] as! String) > after && ($0["started_at"] as! String) < before }
        case "POST sessions":
            precondition(items.count <= 10)
            for item in items {
                guard let book = books[item["book_id"] as! Int] else { results.append(["status": "error", "error": ["code": "not_found"]]); continue }
                guard let total = book["manual_total_seconds"] as? Int, (item["seconds_at_end"] as! Int) <= total else { results.append(["status": "error", "error": ["code": "invalid_value"]]); continue }
                next += 1
                sessions[next] = item.merging(["id": next]) { $1 }
                results.append(["status": "created", "session_id": next])
            }
        case "DELETE sessions":
            for id in query["ids"]!.split(separator: ",").compactMap({ Int($0) }) { sessions[id] = nil; results.append(["id": id, "status": "deleted"]) }
        default: return (404, Data())
        }
        if loseAnswerTo == call { loseAnswerTo = nil; throw URLError(.networkConnectionLost) }
        return (200, try JSONSerialization.data(withJSONObject: ["results": results, "next": NSNull()]))
    }
}

@Suite struct ReadwiseListeningTests {
    private let emma = UUID(), folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private let server = Pretend()

    private func make() -> ReadwiseListening {
        ReadwiseListening(folder: folder) { [server] make in let (status, data) = try await server.answer(make(.token("t"))); return .init(status: status, data: data) }
    }
    private func heard(_ stretches: [(Double, Double, Double, Double)], title: String = "Emma", author: String = "Jane Austen", finished: Date? = nil, id: UUID? = nil, sample: Bool = false, numbers: BookNumbers? = nil) -> HeardBook {
        HeardBook(id: id ?? emma, title: title, author: author, seconds: 6000.4, finished: finished, sample: sample, log: log(stretches, of: id ?? emma), numbers: numbers)
    }
    private let one = [(0.0, 10.0, 0.0, 600.0)]
    private let two = [(0.0, 10.0, 0.0, 600.0), (30.0, 40.0, 600.0, 1200.0)]

    /// At launch the app looks twice at once. The second waited in a way that never let the first end, so nothing went again.
    @Test(.timeLimit(.minutes(1))) func twoSendsAtOnceBothEnd() async throws {
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        await withTaskGroup(of: Void.self) { group in for _ in 0..<5 { group.addTask { try? await it.send(now: at(60)) } } }
        #expect(await it.current().isOn)
    }

    @Test func nothingIsTakenUntilTheListenerSaysSo() async throws {
        let it = make()
        await it.take([heard(one)], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.calls.isEmpty)
    }

    @Test func aNewBookIsAddedWithItsLengthShelfAndStart() async throws {
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "Europe/London")
        try await it.send(now: at(60))
        #expect(await server.spans() == ["101:0-600"])
        #expect(await server.shelf(101) == "currently_reading")
        #expect(await server.value("manual_total_seconds", of: 101) == "6001")
        #expect(await server.value("started_reading_at", of: 101) == at(0).ISO8601Format())
        #expect(await server.posted("publish_to_feed") == ["0"])
        #expect(await server.posted("timezone") == ["Europe/London"])
        #expect(await it.state.books[emma]?.sent.count == 1)
    }

    @Test func aBookNotThereIsAddedByItsNumbersAndItsName() async throws {
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one, numbers: BookNumbers(isbn: "9780141439587", asin: "B002RI9176"))], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.products == [["isbn": "9780141439587", "asin": "B002RI9176", "title": "Emma", "author": "Jane Austen"]])
        #expect(await server.spans() == ["101:0-600"])
    }

    @Test func anotherEditionUnderAnotherNameIsUsedAndNotAddedAgain() async throws {
        let it = make()
        await server.add(7, "Emma: A Novel in Three Volumes", "Austen Jane", shelf: "currently_reading", total: 7000)
        await server.edition("9780141439587", is: 7)
        await it.turnOn(since: at(-1))
        await it.take([heard(one, title: "Highbury", numbers: BookNumbers(isbn: "9780141439587", asin: nil))], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.count() == 1)
        #expect(await server.spans() == ["7:0-600"])
    }

    @Test func aRemovedBookFoundByItsNumberGoesBackAndIsAsked() async throws {
        let it = make()
        await server.add(7, "Emma: A Novel in Three Volumes", "Austen Jane", shelf: "deleted", total: 7000)
        await server.edition("9780141439587", is: 7)
        await it.turnOn(since: at(-1))
        await it.take([heard(one, title: "Highbury", numbers: BookNumbers(isbn: "9780141439587", asin: nil))], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.shelf(7) == "deleted")
        #expect(await server.spans().isEmpty)
        #expect(await it.state.books[emma]?.needsChoice == true)
    }

    @Test func nothingGoesTwiceEvenAfterTheAppStartsAgain() async throws {
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        let again = make()
        await again.take([heard(one)], now: at(70), zone: "UTC")
        try await again.send(now: at(70))
        #expect(await server.spans().count == 1)
    }

    @Test func filesJoinedIntoOneBookDoNotSendTheirListeningAgain() async throws {
        let it = make(), played = log(one)
        await it.turnOn(since: at(-1))
        await it.take([HeardBook(id: emma, title: "Emma", author: "Jane Austen", seconds: 6000, finished: nil, sample: false, log: played)], now: at(60), zone: "UTC")
        await it.take([HeardBook(id: UUID(), title: "Emma", author: "Jane Austen", seconds: 9000, finished: nil, sample: false, log: .joined([(played, 3000)]))], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.spans() == ["101:0-600"])
    }

    @Test func aLostAnswerDoesNotMakeASecondSession() async throws {
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        await server.lose("POST sessions")
        await #expect(throws: ReadwiseListening.Problem.offline) { try await it.send(now: at(60)) }
        #expect(await it.state.waiting == 1)
        let again = make()
        try await again.send(now: at(70))
        #expect(await server.spans().count == 1)
        #expect(await again.state.waiting == 0)
    }

    @Test func offlineAndRefusalsLoseNothing() async throws {
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(two)], now: at(60), zone: "UTC")
        for (status, problem) in [(403, ReadwiseListening.Problem.noBooks), (401, .signedOut), (429, .busy), (500, .busy)] {
            await server.fail(status)
            await #expect(throws: problem) { try await it.send(now: at(60)) }
        }
        await server.fail(nil)
        #expect(await it.state.waiting == 2)
        try await it.send(now: at(61))
        #expect(await server.spans() == ["101:0-600", "101:600-1200"])
    }

    @Test(arguments: ["finished", "paused", "did_not_finish"]) func aSettledShelfIsLeftAlone(shelf: String) async throws {
        await server.add(7, "Emma", "Jane Austen", shelf: shelf)
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one, finished: at(10))], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.shelf(7) == shelf)
        #expect(await server.spans() == ["7:0-600"])
    }

    @Test func finishingMovesItToFinishedWithTheDate() async throws {
        await server.add(7, "Emma", "Jane Austen", shelf: "want_to_read")
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.shelf(7) == "currently_reading")
        await it.take([heard(one, finished: at(90))], now: at(100), zone: "UTC")
        try await it.send(now: at(100))
        #expect(await server.shelf(7) == "finished")
        #expect(await server.value("finished_reading_at", of: 7) == at(90).ISO8601Format())
        await server.clearCalls()
        await it.take([heard(one, finished: at(90))], now: at(110), zone: "UTC")
        try await it.send(now: at(110))
        #expect(await server.calls.isEmpty)
    }

    @Test func withTheShelfSwitchOffOnlySessionsGo() async throws {
        await server.add(7, "Emma", "Jane Austen", shelf: "want_to_read")
        let it = make()
        await it.turnOn(since: at(-1))
        await it.keepShelf(false)
        await it.take([heard(one, finished: at(10))], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.shelf(7) == "want_to_read")
        #expect(await server.spans().count == 1)
    }

    @Test func aBookPickedUpPartWayGetsNoStartDate() async throws {
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard([(0, 10, 3000, 3600)])], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.value("started_reading_at", of: 101) == nil)
        #expect(await server.shelf(101) == "currently_reading")
    }

    @Test func twoMatchesWaitForAChoiceAndOtherBooksStillGo() async throws {
        await server.add(7, "Emma", "Jane Austen", shelf: "want_to_read")
        await server.add(8, "Emma (Annotated)", "Jane Austen", shelf: "finished")
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one), heard(one, title: "Walden", author: "Henry David Thoreau", id: UUID())], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.spans() == ["101:0-600"])
        #expect(await it.state.books[emma]?.choices?.map(\.id) == [8, 7])
        #expect(await it.state.needsChoice == 1)
        await it.choose(ReadwiseBook(id: 7, title: "Emma", author: "Jane Austen", shelf: "want_to_read"), for: emma)
        try await it.send(now: at(61))
        #expect(await server.spans() == ["101:0-600", "7:0-600"])
        #expect(await it.state.needsChoice == 0)
    }

    @Test func choosingADifferentBookMovesWhatWasSent() async throws {
        await server.add(7, "Emma", "Jane Austen", shelf: "want_to_read")
        await server.add(9, "Emma: Penguin Classics", "Jane Austen", shelf: "want_to_read")
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(two)], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.spans() == ["7:0-600", "7:600-1200"])
        await it.choose(ReadwiseBook(id: 9, title: "Emma", author: "Jane Austen", shelf: "want_to_read"), for: emma)
        try await it.send(now: at(61))
        #expect(await server.spans() == ["9:0-600", "9:600-1200"])
    }

    @Test func aBookKeptToMyselfIsNeverSentNotEvenLater() async throws {
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        await it.keepToMyself(emma)
        await it.take([heard(two)], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.calls.isEmpty)
        await it.choose(nil, for: emma)
        await it.take([heard(two)], now: at(61), zone: "UTC")
        try await it.send(now: at(61))
        #expect(await server.spans().isEmpty)
    }

    @Test func whatLiesPastTheEndOfTheBookIsLeftOut() async throws {
        let it = make()
        await it.turnOn(since: at(-1))
        // The file was replaced by a shorter one since: it is 6000.4 seconds now.
        await it.take([heard([(0, 10, 5700, 6300), (30, 40, 7000, 7600)])], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.spans() == ["101:5700-6000"])
    }

    @Test func theSampleIsNeverSent() async throws {
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one, sample: true)], now: at(60), zone: "UTC")
        #expect(await it.state.books.isEmpty)
    }

    @Test func aBookGoneFromReadwiseIsFoundAgain() async throws {
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        await server.forget(101)
        await it.take([heard([(100, 110, 600, 1200)])], now: at(130), zone: "UTC")
        try await it.send(now: at(130))
        #expect(await server.spans().contains { $0.hasSuffix(":600-1200") && !$0.hasPrefix("101") })
    }

    @Test func aBookTheListenerDeletedThereIsNotBroughtBack() async throws {
        await server.add(7, "Emma", "Jane Austen", shelf: "want_to_read")
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        await server.add(7, "Emma", "Jane Austen", shelf: "deleted", total: 6001)
        await it.take([heard([(100, 110, 600, 1200)])], now: at(130), zone: "UTC")
        try await it.send(now: at(130))
        #expect(await server.shelf(7) == "deleted")
        #expect(await server.spans().count == 1)
        #expect(await it.state.books[emma]?.removedThere == true)
        #expect(await it.state.needsChoice == 1)
    }

    @Test func moreThanTenGoInSeveralRounds() async throws {
        let many: [(Double, Double, Double, Double)] = (0..<23).map { index in
            let n = Double(index)
            return (n * 30, n * 30 + 5, n * 200, n * 200 + 150)
        }
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(many)], now: at(2000), zone: "UTC")
        try await it.send(now: at(2000))
        #expect(await server.spans().count == 23)
    }

    @Test func turningItOffStopsItAndForgetsWhatWaited() async throws {
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        await it.turnOff()
        try await it.send(now: at(60))
        #expect(await server.calls.isEmpty)
        #expect(await it.state.waiting == 0)
    }

    @Test func aBookCanBeKeptToMyselfBeforeAnythingWasSent() async throws {
        let it = make()
        await it.know(heard([]))
        await it.keepToMyself(emma)
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.calls.isEmpty)
    }

    @Test func connectingAgainAsksAgainAndSendsNothingTwice() async throws {
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        await it.disconnected()
        let state = await it.state
        #expect(!state.asked && !state.isOn)
        #expect(await it.last30Days([heard(two)], now: at(60)).sessions == 1)
        await it.turnOn(since: at(-1))
        await it.take([heard(two)], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.spans() == ["101:0-600", "101:600-1200"])
    }

    @Test func whatWaitedWhenItWasTurnedOffIsOfferedAgain() async throws {
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        await it.disconnected()
        #expect(await it.last30Days([heard(one)], now: at(60)).sessions == 1)
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.spans().count == 1)
    }

    @Test(arguments: [true, false]) func aMoveNotYetMadeLeavesTheSessionsWhereTheyWere(off: Bool) async throws {
        await server.add(7, "Emma", "Jane Austen", shelf: "want_to_read")
        await server.add(9, "Something else", "Jane Austen", shelf: "want_to_read")
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        await it.choose(walden, for: emma)
        await server.fail(500)
        _ = try? await it.send(now: at(61))
        await server.fail(nil)
        if off { await it.turnOff(); await it.turnOn(since: at(62)) } else { await it.keepToMyself(emma) }
        try await it.send(now: at(63))
        #expect(await server.spans() == ["7:0-600"])
    }

    @Test func aPartOfABookIsNotTakenForTheWholeOfIt() {
        let whole = ReadwiseBook(id: 1, title: "Oathbringer", author: "Brandon Sanderson", shelf: "want_to_read")
        for title in ["Oathbringer (1 of 6)", "Oathbringer [Part 2]", "Oathbringer (Disc 3)", "Oathbringer (2/6)"] {
            #expect(ReadwiseBook.match(title: title, author: "Brandon Sanderson", in: [whole]) == .some([whole]), "\(title)")
            #expect(ReadwiseBook.match(title: title, author: "Brandon Sanderson", in: []) == .some([]), "\(title)")
        }
        for title in ["Oathbringer (Unabridged)", "Oathbringer (Stormlight Archive, Book 3)"] {
            #expect(ReadwiseBook.match(title: title, author: "Brandon Sanderson", in: [whole]) == .one(whole), "\(title)")
        }
    }

    @Test func aRecordFromBeforeAFieldWasAddedIsStillRead() async throws {
        let it = make(), other = UUID()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        await it.know(heard([], title: "Walden", id: other))
        await it.keepToMyself(other)
        let file = folder.appending(path: "readwise-books.json")
        var kept = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        kept["feed"] = nil
        kept["books"] = (kept["books"] as? [Any])?.map { item -> Any in
            guard var entry = item as? [String: Any] else { return item }
            entry["refused"] = nil
            entry["takeBack"] = nil
            return entry
        }
        try JSONSerialization.data(withJSONObject: kept).write(to: file)
        let again = make()
        #expect(await again.state.isOn)
        #expect(await again.state.waiting == 1)
        #expect(await again.state.books[other]?.kept == true)
    }

    @Test func aPhoneRestoredFromAnOlderBackupSendsNothingTwice() async throws {
        let it = make(), file = folder.appending(path: "readwise-books.json")
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        let backup = try Data(contentsOf: file)
        try await it.send(now: at(60))
        try backup.write(to: file)
        let restored = make()
        #expect(await restored.state.waiting == 1)
        try await restored.send(now: at(1500))
        #expect(await server.spans().count == 1)
        #expect(await restored.state.books[emma]?.sent.count == 1)
    }

    @Test func oneBookReadwiseWillNotTakeDoesNotHoldUpTheOthers() async throws {
        await server.add(7, "Emma", "Jane Austen", shelf: "want_to_read")
        await server.add(8, "Walden", "Henry David Thoreau", shelf: "want_to_read")
        await server.hurt(7, 400)
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one), heard(two, title: "Walden", author: "Henry David Thoreau", id: UUID())], now: at(60), zone: "UTC")
        await #expect(throws: (any Error).self) { try await it.send(now: at(60)) }
        #expect(await server.spans() == ["8:0-600", "8:600-1200"])
        #expect(await it.state.waiting == 1)
    }

    @Test func aLengthReadwiseWillNotTakeIsSaid() async throws {
        await server.add(7, "Emma", "Jane Austen", shelf: "currently_reading")
        await server.keepLength()
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        await #expect(throws: (any Error).self) { try await it.send(now: at(60)) }
        #expect(await it.state.waiting == 1)
    }

    private let walden = ReadwiseBook(id: 9, title: "Something else", author: "Jane Austen", shelf: "want_to_read")

    @Test func aChoiceMadeWhileTheLibraryLoadsStands() async throws {
        await server.add(7, "Emma", "Jane Austen", shelf: "want_to_read")
        await server.add(9, "Something else", "Jane Austen", shelf: "want_to_read")
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        await server.during("GET books") { [emma, walden] in await it.choose(walden, for: emma) }
        try await it.send(now: at(60))
        try await it.send(now: at(61))
        #expect(await server.spans() == ["9:0-600"])
        #expect(await server.shelf(7) == "want_to_read")
    }

    @Test func keepingItToMyselfWhileTheLibraryLoadsAddsNothing() async throws {
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        await server.during("GET books") { [emma] in await it.keepToMyself(emma) }
        try await it.send(now: at(60))
        #expect(await server.calls == ["GET books"])
    }

    @Test func aLostAnswerThenAnotherChoiceLeavesOneSession() async throws {
        await server.add(7, "Emma", "Jane Austen", shelf: "want_to_read")
        await server.add(9, "Something else", "Jane Austen", shelf: "want_to_read")
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        await server.lose("POST sessions")
        _ = try? await it.send(now: at(60))
        await it.choose(walden, for: emma)
        try await it.send(now: at(61))
        #expect(await server.spans() == ["9:0-600"])
    }

    @Test func aBookReadwiseKnowsByAnotherNameKeepsItsShelf() async throws {
        await server.add(7, "Emma, a novel in three volumes", "Jane Austen", shelf: "finished")
        await server.know(7)
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.shelf(7) == "finished")
        #expect(await server.spans() == ["7:0-600"])
    }

    @Test func aBookDeletedThereBeforeItWasEverSentIsAskedAbout() async throws {
        await server.add(7, "Emma", "Jane Austen", shelf: "deleted")
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.shelf(7) == "deleted")
        #expect(await it.state.needsChoice == 1)
        await it.choose(ReadwiseBook(id: 7, title: "Emma", author: "Jane Austen", shelf: "deleted"), for: emma)
        try await it.send(now: at(61))
        #expect(await server.shelf(7) == "currently_reading")
        #expect(await server.spans() == ["7:0-600"])
    }

    @Test func aBookChosenByHandAndDeletedLaterStaysDeleted() async throws {
        await server.add(7, "Emma", "Jane Austen", shelf: "currently_reading")
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        await it.choose(ReadwiseBook(id: 7, title: "Emma", author: "Jane Austen", shelf: "currently_reading"), for: emma)
        try await it.send(now: at(60))
        await server.add(7, "Emma", "Jane Austen", shelf: "deleted", total: 6001)
        await it.take([heard([(100, 110, 600, 1200)])], now: at(130), zone: "UTC")
        try await it.send(now: at(130))
        #expect(await server.shelf(7) == "deleted")
    }

    @Test func anotherAccountStartsWithNothingPosted() async {
        let it = make()
        await it.turnOn(since: at(-1))
        await it.post(true)
        await it.disconnected()
        #expect(await !it.state.feed)
    }

    @Test func turningItOffWhileASessionIsOnItsWayKeepsWhatWasSent() async throws {
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        await server.during("POST sessions") { await it.turnOff() }
        try await it.send(now: at(60))
        await it.turnOn(since: at(-1))
        await it.take([heard(two)], now: at(70), zone: "UTC")
        try await it.send(now: at(70))
        #expect(await server.spans() == ["101:0-600", "101:600-1200"])
    }

    @Test func withNowhereToNoteItNothingIsSent() async throws {
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        // A file where the folder was: nothing can be written.
        try FileManager.default.removeItem(at: folder)
        try Data().write(to: folder)
        _ = try? await it.send(now: at(60))
        #expect(await server.spans().isEmpty)
    }

    @Test func aRecordThatCannotBeReadDoesNotSendThePastAgain() async throws {
        let it = make()
        await it.turnOn(since: at(-1))
        await it.take([heard(one)], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        try Data("not a record".utf8).write(to: folder.appending(path: "readwise-books.json"))
        let again = make()
        #expect(await again.last30Days([heard(one)], now: .now).sessions == 0)
        await again.turnOn(since: at(-1))
        await again.take([heard(one)], now: at(70), zone: "UTC")
        try await again.send(now: at(70))
        #expect(await server.spans().count == 1)
    }

    @Test func aKeptBookJoinedWithOthersStaysKept() async throws {
        let it = make(), whole = UUID()
        await it.turnOn(since: at(-1))
        await it.know(heard([]))
        await it.keepToMyself(emma)
        await it.carry(from: [whole, emma], to: [HeardBook(id: whole, title: "Emma", author: "Jane Austen", seconds: 9000, finished: nil, sample: false, log: PlayLog())])
        await it.take([heard(one, id: whole)], now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.calls.isEmpty)
    }

    @Test func manyKnownBooksAreLookedUpTogether() async throws {
        let it = make(), ids = (0..<30).map { _ in UUID() }
        await it.turnOn(since: at(-1))
        await it.take(ids.enumerated().map { heard(one, title: "Book \($0.offset)", id: $0.element) }, now: at(60), zone: "UTC")
        try await it.send(now: at(60))
        #expect(await server.spans().count == 30)
        await it.take(ids.enumerated().map { heard(two, title: "Book \($0.offset)", id: $0.element) }, now: at(70), zone: "UTC")
        await server.clearCalls()
        try await it.send(now: at(70))
        #expect(await server.calls.count { $0.hasPrefix("GET") } == 1)
        #expect(await server.spans().count == 60)
    }

    @Test func theLastThirtyDaysAreCountedBeforeAnythingIsTurnedOn() async throws {
        let it = make()
        let found = await it.last30Days([heard(two), heard(one, title: "Walden", author: "Thoreau", id: UUID()), heard(one, id: UUID(), sample: true)], now: at(60))
        #expect(found.sessions == 3 && found.books == 2)
    }
}
