import Foundation

/// One sitting with a book: from play until it was stopped, with the short breaks left in.
public struct ListeningSession: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    /// Book seconds.
    public var from: Double
    public var to: Double
    public var began: Date
    public var ended: Date
    /// Seconds it stood still between.
    public var paused: Double
    /// Where the listener was, as a time zone's name.
    public var zone: String
    /// It was asked to be sent, and no answer came: it may be there already.
    var tried = false
    /// What Readwise calls it, once it is there.
    var there: Int?

    /// A break this long ends a session.
    public static let longestBreak = 600.0
    public static let shortest = 60.0

    public var isLongEnough: Bool { to - from >= Self.shortest }

    /// The sessions in a log that are over: nothing played for ten minutes after. Each comes with the entries it was made of,
    /// also one too short to send, so that those are dealt with once. A move of more than a minute ends one and starts the next.
    public static func finished(in log: PlayLog, seen: Set<UUID>, since: Date, now: Date, zone: String) -> [(session: ListeningSession, visits: [UUID])] {
        var all: [(session: ListeningSession, visits: [UUID])] = []
        let played = (log.visits + (log.open.map { [$0] } ?? [])).filter { $0.kind == .played && $0.began >= since && !seen.contains($0.id) }.sorted { $0.began < $1.began }
        for visit in played {
            if let last = all.last?.session, visit.began.timeIntervalSince(last.ended) < longestBreak, abs(visit.from - last.to) <= Jumps.big {
                let end = all.count - 1
                all[end].session.paused += max(0, visit.began.timeIntervalSince(last.ended))
                all[end].session.to = visit.to
                all[end].session.ended = max(last.ended, visit.ended)
                all[end].visits.append(visit.id)
            } else {
                all.append((ListeningSession(id: visit.id, from: visit.from, to: visit.to, began: visit.began, ended: visit.ended, paused: 0, zone: zone), [visit.id]))
            }
        }
        let playing = log.open?.id
        return all.filter { item in !item.visits.contains { $0 == playing } && now.timeIntervalSince(item.session.ended) >= longestBreak }
    }
}

/// A book as Readwise Books has it.
public struct ReadwiseBook: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var title: String
    public var author: String?
    /// "want_to_read", "currently_reading", "finished" and so on.
    public var shelf: String
    public var cover: URL?
    public var finished: Date?

    public init(id: Int, title: String, author: String?, shelf: String, cover: URL? = nil, finished: Date? = nil) {
        self.id = id
        self.title = title
        self.author = author
        self.shelf = shelf
        self.cover = cover
        self.finished = finished
    }

    /// "Currently Reading", "Finished in 2024".
    public func shelfWords(calendar: Calendar = .current) -> String {
        let name = switch shelf {
        case "interested": "Interested"
        case "want_to_read": "Want to Read"
        case "currently_reading": "Currently Reading"
        case "paused": "Paused"
        case "finished": "Finished"
        case "did_not_finish": "Did Not Finish"
        case "deleted": "Removed"
        default: "No shelf"
        }
        return finished.map { shelf == "finished" ? "\(name) in \(calendar.component(.year, from: $0))" : name } ?? name
    }

    public enum Match: Equatable, Sendable {
        case none, one(ReadwiseBook)
        /// Only the listener can say which, or that it is none of them.
        case some([ReadwiseBook])
    }

    /// Finds a book of Gleeman's among the listener's own there. Anything short of one clear answer is asked.
    public static func match(title: String, author: String, in all: [ReadwiseBook]) -> Match {
        let writers = surnames(author), name = plain(title), short = plain(main(title))
        guard !name.isEmpty else { return .some([]) }
        let near = all.filter { book in
            guard book.shelf != "deleted", plain(main(book.title)) == short else { return false }
            let theirs = surnames(book.author ?? "")
            return writers.isEmpty || theirs.isEmpty || !writers.isDisjoint(with: theirs)
        }
        if writers.isEmpty { return .some(near) }
        let exact = near.filter { plain($0.title) == name }
        if exact.count == 1, !surnames(exact[0].author ?? "").isEmpty { return .one(exact[0]) }
        return near.isEmpty ? .none : .some(near)
    }

    /// Without what comes after a colon: "Walden; or, Life in the Woods" is Walden.
    private static func main(_ title: String) -> String {
        let cut = title.split(maxSplits: 1, whereSeparator: { ":;".contains($0) }).first.map(String.init) ?? title
        return plain(cut).isEmpty ? title : cut
    }

    /// Small letters and digits, with nothing in brackets.
    private static func plain(_ text: String) -> String {
        text.replacing(/[(\[][^)\]]*[)\]]/, with: " ").folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    /// The last name of each author, from "Jane Austen" or "Austen, Jane" or two joined by "and".
    private static func surnames(_ author: String) -> Set<String> {
        var names: Set<String> = []
        for part in author.replacing(/\s+(and|&)\s+/, with: ";").split(whereSeparator: { ";&/".contains($0) }) {
            let pieces = part.split(separator: ",").map { plain(String($0)) }.filter { !$0.isEmpty }
            // "Austen, Jane" has one word before the comma; "Jane Austen, Anna Lee" has more.
            if pieces.count == 2, !pieces[0].contains(" ") { names.insert(pieces[0]); continue }
            for piece in pieces { if let last = piece.split(separator: " ").last { names.insert(String(last)) } }
        }
        return names
    }
}

/// A book of Gleeman's, with what has been heard of it.
public struct HeardBook: Sendable {
    public var id: UUID
    public var title: String
    public var author: String
    public var seconds: Double
    /// When it was finished, if it is.
    public var finished: Date?
    public var sample: Bool
    public var log: PlayLog

    public init(id: UUID, title: String, author: String, seconds: Double, finished: Date?, sample: Bool, log: PlayLog) {
        self.id = id
        self.title = title
        self.author = author
        self.seconds = seconds
        self.finished = finished
        self.sample = sample
        self.log = log
    }
}

/// Sends listening to Readwise Books: which sessions wait, which went, and which book there is which book here.
/// Readwise does not notice a session sent twice, so this keeps its own record and asks before it tries one again.
public actor ReadwiseListening {
    public struct Answer: Sendable {
        public var status: Int
        public var data: Data
        public init(status: Int, data: Data) { self.status = status; self.data = data }
    }
    public enum Problem: Error, Equatable { case offline, signedOut, noBooks, busy }
    public typealias Asking = @Sendable (@Sendable (ReadwiseKey) throws -> URLRequest) async throws -> Answer

    public struct Entry: Codable, Equatable, Sendable {
        public var title: String
        public var author: String
        public var seconds: Double
        /// The book there.
        public var match: ReadwiseBook?
        /// Set while only the listener can say which book it is: the ones that fit, or none.
        public var choices: [ReadwiseBook]?
        /// Its listening is never sent.
        public var kept = false
        /// The listener took the book off their shelves in Readwise.
        public var removedThere = false
        public var waiting: [ListeningSession] = []
        public var sent: [ListeningSession] = []
        /// Sessions Readwise would not take. They are not tried again.
        public var refused = 0
        /// Sessions there that now belong to another book.
        var takeBack: [Int] = []
        /// Chosen by hand, so it may be put back on a shelf.
        var bringBack = false
        /// The finish still to be told, and the last one that was.
        var finish: Date?
        var finishTold: Date?

        public var needsChoice: Bool { !kept && !waiting.isEmpty && (choices != nil || removedThere) }
    }

    public struct State: Codable, Equatable, Sendable {
        /// Listening from here on is sent. Nil while it is not.
        public var since: Date?
        /// The question was answered, either way.
        public var asked = false
        public var shelf = true
        public var feed = false
        public var lastSent: Date?
        public var books: [UUID: Entry] = [:]
        /// Log entries dealt with, and when they ended. Kept across books, as joining files moves entries from one to another.
        var seen: [UUID: Date] = [:]

        public var isOn: Bool { since != nil }
        public var waiting: Int { books.values.reduce(0) { $0 + ($1.kept ? 0 : $1.waiting.count) } }
        public var needsChoice: Int { books.values.count { $0.needsChoice } }
        public init() {}
    }

    public private(set) var state: State
    private let file: URL
    private let ask: Asking
    private var sending: Task<Void, Error>?
    /// The longest book Readwise takes: 100 hours.
    private static let longest = 360_000
    private static let open: Set<String> = ["unsorted", "interested", "want_to_read"]

    public init(folder: URL, ask: @escaping Asking) {
        file = folder.appending(path: "readwise-books.json")
        self.ask = ask
        state = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(state).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // MARK: What the listener decides

    public func turnOn(since: Date) { state.since = since; state.asked = true; save() }

    /// What waited is let go of: turning it on again starts from then.
    public func turnOff() {
        state.since = nil
        state.asked = true
        for id in state.books.keys { state.books[id]!.waiting = []; state.books[id]!.finish = nil }
        save()
    }

    public func keepShelf(_ on: Bool) { state.shelf = on; save() }
    public func post(_ on: Bool) { state.feed = on; save() }

    /// This is the book there, or, with nil, Gleeman finds it again. What was sent to another one moves along.
    public func choose(_ book: ReadwiseBook?, for id: UUID) {
        guard var entry = state.books[id] else { return }
        if entry.match?.id != book?.id, entry.match != nil, book != nil {
            entry.takeBack += entry.sent.compactMap(\.there)
            entry.waiting = (entry.sent.map { var one = $0; one.there = nil; return one } + entry.waiting).sorted { $0.began < $1.began }
            entry.sent = []
            entry.finishTold = nil
        }
        if let book { entry.match = book }
        entry.choices = nil
        entry.kept = false
        entry.removedThere = false
        entry.bringBack = book != nil
        state.books[id] = entry
        save()
    }

    public func keepToMyself(_ id: UUID) {
        state.books[id]?.kept = true
        state.books[id]?.waiting = []
        state.books[id]?.finish = nil
        state.books[id]?.choices = nil
        save()
    }

    // MARK: Taking in what was heard

    public func last30Days(_ books: [HeardBook], now: Date) -> (sessions: Int, books: Int) {
        let counts = books.filter { !$0.sample }.map { book in
            ListeningSession.finished(in: book.log, seen: Set(state.seen.keys), since: now.addingTimeInterval(-PlayLog.keepFor), now: now, zone: "").count { $0.session.isLongEnough }
        }
        return (counts.reduce(0, +), counts.count { $0 > 0 })
    }

    /// Notes the sessions that are over, so they are kept here until they are sent, however long that takes.
    public func take(_ books: [HeardBook], now: Date, zone: String) {
        guard let since = state.since else { return }
        let before = state
        // Anything older was in reach of an earlier look, and its entry may be forgotten below.
        let from = max(since, now.addingTimeInterval(-PlayLog.keepFor * 1.5))
        for book in books where !book.sample {
            for (session, visits) in ListeningSession.finished(in: book.log, seen: Set(state.seen.keys), since: from, now: now, zone: zone) {
                for visit in visits { state.seen[visit] = session.ended }
                guard session.isLongEnough, session.from >= 0, session.to <= Double(Self.longest) else { continue }
                var entry = state.books[book.id] ?? Entry(title: book.title, author: book.author, seconds: book.seconds)
                if !entry.kept { entry.waiting.append(session) }
                state.books[book.id] = entry
            }
            guard var entry = state.books[book.id] else { continue }
            entry.title = book.title
            entry.author = book.author
            entry.seconds = book.seconds
            if let finished = book.finished, finished >= since, finished != entry.finishTold, !entry.kept, !(entry.sent.isEmpty && entry.waiting.isEmpty) { entry.finish = finished } else { entry.finish = nil }
            state.books[book.id] = entry
        }
        state.seen = state.seen.filter { now.timeIntervalSince($0.value) < PlayLog.keepFor * 2 }
        if state != before { save() }
    }

    // MARK: Sending

    /// Sends what waits. One round at a time: a second call waits for the first and then looks again.
    public func send(now: Date) async throws {
        while let running = sending { _ = try? await running.value }
        guard state.isOn else { return }
        let task = Task { try await round(now: now) }
        sending = task
        defer { sending = nil }
        try await task.value
    }

    private func round(now: Date) async throws {
        var library: [ReadwiseBook]?
        for id in state.books.keys.sorted(by: { (state.books[$0]?.waiting.first?.began ?? .distantFuture) < (state.books[$1]?.waiting.first?.began ?? .distantFuture) }) {
            guard let entry = state.books[id] else { continue }
            if !entry.takeBack.isEmpty { try await takeBack(id) }
            guard !entry.kept, entry.choices == nil, !entry.removedThere, !entry.waiting.isEmpty || (entry.finish != nil && state.shelf) else { continue }
            try await send(id, library: &library, now: now)
        }
    }

    private func takeBack(_ id: UUID) async throws {
        while let some = state.books[id].map({ Array($0.takeBack.prefix(100)) }), !some.isEmpty {
            _ = try await results("DELETE", "sessions", ["ids": some.map(String.init).joined(separator: ",")])
            state.books[id]?.takeBack.removeAll { some.contains($0) }
            save()
        }
    }

    private func send(_ id: UUID, library: inout [ReadwiseBook]?, now: Date) async throws {
        // Twice, as a book no longer there is looked for once more.
        for _ in 0..<2 {
            guard let entry = state.books[id], !entry.kept else { return }
            guard let match = entry.match else {
                if library == nil { library = try await self.library() }
                try await find(id, in: library!)
                continue
            }
            guard let raw = try await results("GET", "books", ["ids": String(match.id)]).first, let found = Self.book(raw) else {
                if state.books[id]?.match?.id == match.id { state.books[id]?.match = nil; save() }
                continue
            }
            guard state.books[id]?.match?.id == match.id else { return }
            state.books[id]?.match = found
            if found.shelf == "deleted", !entry.bringBack { state.books[id]?.removedThere = true; save(); return }
            guard try await prepare(id, found, raw) else { return }
            try await sessions(id, to: match.id, now: now)
            try await finish(id, match.id)
            return
        }
        // Still not found after two looks: the one just added or matched is sent to now.
        guard let match = state.books[id]?.match, state.books[id]?.kept == false else { return }
        guard let raw = try await results("GET", "books", ["ids": String(match.id)]).first, let found = Self.book(raw), try await prepare(id, found, raw) else { return }
        try await sessions(id, to: match.id, now: now)
        try await finish(id, match.id)
    }

    private func find(_ id: UUID, in library: [ReadwiseBook]) async throws {
        guard let entry = state.books[id] else { return }
        switch ReadwiseBook.match(title: entry.title, author: entry.author, in: library) {
        case .one(let book): state.books[id]?.match = book
        case .some(let books): state.books[id]?.choices = books
        case .none:
            var item: [String: Any] = ["product": ["title": String(entry.title.prefix(511)), "author": String(entry.author.prefix(511))], "manual_total_seconds": Self.total(entry)]
            if state.shelf {
                item["status"] = "currently_reading"
                if let date = Self.start(entry) { item["started_reading_at"] = Self.stamp(date) }
            }
            guard let made = try await results("POST", "books", items: [item]).first?["book_id"] as? Int else { state.books[id]?.choices = []; break }
            guard state.books[id]?.match == nil, state.books[id]?.kept == false else { return }
            let shelf = state.shelf ? "currently_reading" : "want_to_read"
            state.books[id]?.match = ReadwiseBook(id: made, title: entry.title, author: entry.author, shelf: shelf)
        }
        save()
    }

    /// Sees that the book there has its length, without which it shows no progress, and is on the right shelf.
    private func prepare(_ id: UUID, _ book: ReadwiseBook, _ raw: [String: Any]) async throws -> Bool {
        guard let entry = state.books[id] else { return false }
        let total = Self.total(entry)
        if (raw["manual_total_seconds"] as? Int ?? 0) < total {
            // Refused while a reading session is open there: the sessions wait for the next time.
            guard try await results("PATCH", "books", items: [["id": book.id, "manual_total_seconds": total]]).first?["status"] as? String == "updated" else { return false }
        }
        guard state.shelf || entry.bringBack && book.shelf == "deleted" else { return true }
        guard Self.open.contains(book.shelf) || entry.bringBack && book.shelf == "deleted" else { return true }
        var item: [String: Any] = ["id": book.id, "status": "currently_reading"]
        if raw["started_reading_at"] as? String == nil, let date = Self.start(entry) { item["started_reading_at"] = Self.stamp(date) }
        if try await results("PATCH", "books", items: [item]).first?["status"] as? String == "updated", state.books[id]?.match?.id == book.id {
            state.books[id]?.match?.shelf = "currently_reading"
            state.books[id]?.bringBack = false
            save()
        }
        return true
    }

    private func sessions(_ id: UUID, to book: Int, now: Date) async throws {
        if let entry = state.books[id], entry.waiting.contains(where: \.tried) { try await findTried(id, entry, in: book) }
        while true {
            guard let entry = state.books[id], !entry.kept, entry.match?.id == book else { return }
            let some = Array(entry.waiting.prefix(10))
            if some.isEmpty { return }
            for index in some.indices { state.books[id]!.waiting[index].tried = true }
            save()
            let items: [[String: Any]] = some.map { one in
                ["book_id": book, "started_at": Self.stamp(one.began), "ended_at": Self.stamp(one.ended), "paused_seconds": Int(one.paused), "format": "audiobook",
                 "seconds_at_start": Int(one.from), "seconds_at_end": min(Int(one.to), Self.total(entry)), "timezone": one.zone, "publish_to_feed": state.feed]
            }
            let answers = try await results("POST", "sessions", items: items)
            var gone = false
            for (one, answer) in zip(some, answers) {
                let there = answer["session_id"] as? Int
                // The listener may have chosen another book, or kept this one to themselves, while it was on its way.
                guard let still = state.books[id], !still.kept, still.match?.id == book else {
                    if let there { state.books[id]?.takeBack.append(there) }
                    if let index = state.books[id]?.waiting.firstIndex(where: { $0.id == one.id }) { state.books[id]!.waiting[index].tried = false }
                    continue
                }
                guard let index = still.waiting.firstIndex(where: { $0.id == one.id }) else { if let there { state.books[id]?.takeBack.append(there) }; continue }
                if let there {
                    var done = state.books[id]!.waiting.remove(at: index)
                    done.there = there
                    done.tried = false
                    state.books[id]!.sent.append(done)
                    state.lastSent = now
                } else if (answer["error"] as? [String: Any])?["code"] as? String == "not_found" {
                    state.books[id]!.waiting[index].tried = false
                    gone = true
                } else {
                    state.books[id]!.waiting.remove(at: index)
                    state.books[id]!.refused += 1
                }
            }
            if gone { state.books[id]?.match = nil }
            save()
            if gone || answers.count < some.count { return }
        }
    }

    /// Looks for sessions that were asked for and never answered, so none is made twice.
    private func findTried(_ id: UUID, _ entry: Entry, in book: Int) async throws {
        let tried = entry.waiting.filter(\.tried), first = tried.map(\.began).min()!, last = tried.map(\.began).max()!
        let there = try await all("sessions", ["book_ids": String(book), "started_after": Self.stamp(first.addingTimeInterval(-5)), "started_before": Self.stamp(last.addingTimeInterval(5))])
        for one in tried {
            guard let index = state.books[id]?.waiting.firstIndex(where: { $0.id == one.id }) else { continue }
            let same = there.first { raw in
                guard let began = Self.date(raw["started_at"]), raw["seconds_at_start"] as? Int == Int(one.from) else { return false }
                return abs(began.timeIntervalSince(one.began)) < 2
            }
            if let number = same?["id"] as? Int {
                var done = state.books[id]!.waiting.remove(at: index)
                done.there = number
                done.tried = false
                state.books[id]!.sent.append(done)
            } else {
                state.books[id]!.waiting[index].tried = false
            }
        }
        save()
    }

    private func finish(_ id: UUID, _ book: Int) async throws {
        guard state.shelf, let entry = state.books[id], !entry.kept, let date = entry.finish, let match = entry.match, match.id == book else { return }
        if Self.open.contains(match.shelf) || match.shelf == "currently_reading" {
            guard try await results("PATCH", "books", items: [["id": book, "status": "finished", "finished_reading_at": Self.stamp(date)]]).first?["status"] as? String == "updated" else { return }
            guard state.books[id]?.match?.id == book else { return }
            state.books[id]?.match?.shelf = "finished"
            state.books[id]?.match?.finished = date
        }
        state.books[id]?.finish = nil
        state.books[id]?.finishTold = date
        save()
    }

    // MARK: Asking

    /// Every book the listener has there.
    public func library() async throws -> [ReadwiseBook] { try await all("books", [:]).compactMap(Self.book) }

    /// The book with this ISBN, added to the listener's books there when it is not among them.
    public func book(isbn: String) async throws -> ReadwiseBook? {
        guard let id = try await results("POST", "books", items: [["product": ["isbn": isbn]]]).first?["book_id"] as? Int else { return nil }
        return try await results("GET", "books", ["ids": String(id)]).first.flatMap(Self.book)
    }

    private func all(_ what: String, _ query: [String: String]) async throws -> [[String: Any]] {
        var found: [[String: Any]] = [], cursor: String?
        repeat {
            var query = query
            query["limit"] = "1000"
            query["cursor"] = cursor
            let page = try await reply("GET", what, query, nil)
            found += page["results"] as? [[String: Any]] ?? []
            // "next" is a whole address; only its cursor is used, so nothing else can be asked for by it.
            let next = (page["next"] as? String).flatMap { URLComponents(string: $0)?.queryItems?.first { $0.name == "cursor" }?.value }
            cursor = next == cursor ? nil : next
        } while cursor != nil
        return found
    }

    private func results(_ method: String, _ what: String, _ query: [String: String] = [:], items: [[String: Any]]? = nil) async throws -> [[String: Any]] {
        let body = try items.map { try JSONSerialization.data(withJSONObject: ["items": $0]) }
        return try await reply(method, what, query, body)["results"] as? [[String: Any]] ?? []
    }

    private func reply(_ method: String, _ what: String, _ query: [String: String], _ body: Data?) async throws -> [String: Any] {
        let answer: Answer
        do {
            answer = try await ask { key in
                var address = URLComponents(string: "https://readwise.io/books/api/v1/\(what)")!
                if !query.isEmpty { address.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
                // A plus in a date would be read as a space.
                address.percentEncodedQuery = address.percentEncodedQuery?.replacing("+", with: "%2B")
                var request = URLRequest(url: address.url!)
                request.httpMethod = method
                request.setValue(key.header, forHTTPHeaderField: "Authorization")
                if let body {
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.httpBody = body
                }
                return request
            }
        } catch { throw Problem.offline }
        switch answer.status {
        case 200..<300: break
        case 401: throw Problem.signedOut
        case 403: throw Problem.noBooks
        default: throw Problem.busy
        }
        guard let reply = try? JSONSerialization.jsonObject(with: answer.data) as? [String: Any] else { throw Problem.busy }
        return reply
    }

    private static func total(_ entry: Entry) -> Int { min(longest, max(1, Int(entry.seconds.rounded(.up)))) }

    /// When the book was started, if Gleeman heard its beginning. A book picked up part way was started somewhere else.
    private static func start(_ entry: Entry) -> Date? {
        guard let first = (entry.sent + entry.waiting).min(by: { $0.began < $1.began }), first.from <= max(600, entry.seconds * 0.05) else { return nil }
        return first.began
    }

    private static func stamp(_ date: Date) -> String { date.ISO8601Format() }

    private static func date(_ raw: Any?) -> Date? {
        guard let text = raw as? String else { return nil }
        return (try? Date(text, strategy: .iso8601)) ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }

    private static func book(_ raw: [String: Any]) -> ReadwiseBook? {
        guard let id = raw["id"] as? Int else { return nil }
        let product = raw["product"] as? [String: Any], cover = (product?["cover_thumbnail_url"] ?? product?["cover_url"]) as? String
        return ReadwiseBook(id: id, title: raw["title"] as? String ?? "No title", author: raw["author"] as? String, shelf: raw["status"] as? String ?? "unsorted",
                            cover: cover.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }, finished: date(raw["finished_reading_at"]))
    }
}
