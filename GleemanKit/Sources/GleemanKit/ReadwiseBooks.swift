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
    /// The book there it was sent to when no answer came: it may be there already.
    var tried: Int?
    /// What Readwise calls it, once it is there.
    var there: Int?
    /// The one it takes the place of, in the book that was chosen before. That one goes only once this one is there.
    var old: Int?

    /// A break this long ends a session.
    public static let longestBreak = 600.0
    public static let shortest = 60.0

    public var isLongEnough: Bool { to - from >= Self.shortest }

    /// The sessions in a log that are over: nothing played for ten minutes after. Each comes with the entries it was made of,
    /// also one too short to send, so that those are dealt with once. A move of more than a minute ends one and starts the next.
    public static func finished(in log: PlayLog, seen: Set<UUID>, since: Date, now: Date, zone: String) -> [(session: ListeningSession, visits: [UUID])] {
        let playing = log.open?.id
        return all(in: log, seen: seen, since: since, zone: zone).filter { item in !item.visits.contains { $0 == playing } && now.timeIntervalSince(item.session.ended) >= longestBreak }
    }

    /// Every session in a log, also one that may still go on.
    static func all(in log: PlayLog, seen: Set<UUID>, since: Date, zone: String) -> [(session: ListeningSession, visits: [UUID])] {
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
        return all
    }
}

/// What is next to go to Readwise Books, before its session is over.
public enum ComingSession: Equatable, Sendable {
    /// One is being listened to now.
    case playing
    /// The last one goes once this has passed.
    case after(Date)
    /// The last one is under a minute so far.
    case tooShort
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
    public var numbers: BookNumbers?

    public init(id: Int, title: String, author: String?, shelf: String, cover: URL? = nil, finished: Date? = nil, numbers: BookNumbers? = nil) {
        self.numbers = numbers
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

    /// Finds a book of Gleeman's among the listener's own there, by its numbers first and then by its name. Anything short of one
    /// clear answer is asked, also when the number says one book and the name another.
    public static func match(title: String, author: String, numbers: BookNumbers? = nil, in all: [ReadwiseBook]) -> Match {
        let same = numbers.map { mine in all.filter { $0.shelf != "deleted" && $0.numbers?.shares(with: mine) == true } } ?? []
        func asked(_ others: [ReadwiseBook]) -> Match { .some(same + others.filter { !same.contains($0) }) }
        let writers = surnames(author), name = plain(title), short = plain(main(title))
        guard !name.isEmpty else { return same.count == 1 ? .one(same[0]) : asked([]) }
        let near = all.filter { book in
            guard book.shelf != "deleted", plain(main(book.title)) == short else { return false }
            let theirs = surnames(book.author ?? "")
            return writers.isEmpty || theirs.isEmpty || !writers.isDisjoint(with: theirs)
        }
        // One file of a book in several parts has places of its own, and its end is not the end of the book.
        if title.contains(/(?i)[(\[]\s*(?:(?:part|pt|disc|disk|cd|teil)\.?\s*\d+|\d+\s*(?:of|\/)\s*\d+)/) { return asked(near) }
        if writers.isEmpty { return same.count == 1 ? .one(same[0]) : asked(near) }
        let exact = near.filter { plain($0.title) == name }
        if exact.count == 1, !surnames(exact[0].author ?? "").isEmpty { return same.isEmpty || same.contains(exact[0]) ? .one(exact[0]) : asked(exact) }
        if !same.isEmpty { return same.count == 1 ? .one(same[0]) : asked(near) }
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
    public var numbers: BookNumbers?

    public init(id: UUID, title: String, author: String, seconds: Double, finished: Date?, sample: Bool, log: PlayLog, numbers: BookNumbers? = nil) {
        self.numbers = numbers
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
    public enum Problem: Error, Equatable { case offline, signedOut, noBooks, busy
        /// Readwise would not take something about one book. The others went.
        case refused(Int)
    }
    public typealias Asking = @Sendable (@Sendable (ReadwiseKey) throws -> URLRequest) async throws -> Answer

    public struct Entry: Codable, Equatable, Sendable {
        public var title: String
        public var author: String
        public var seconds: Double
        public var numbers: BookNumbers?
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

        public init(title: String, author: String, seconds: Double, numbers: BookNumbers? = nil) {
            self.numbers = numbers
            self.title = title
            self.author = author
            self.seconds = seconds
        }

        public var needsChoice: Bool { !kept && !waiting.isEmpty && (choices != nil || removedThere) }

        /// Whatever is missing takes its usual value, so a field added later does not make an older record unreadable.
        public init(from decoder: any Decoder) throws {
            let from = try decoder.container(keyedBy: CodingKeys.self)
            title = try from.decodeIfPresent(String.self, forKey: .title) ?? ""
            author = try from.decodeIfPresent(String.self, forKey: .author) ?? ""
            seconds = try from.decodeIfPresent(Double.self, forKey: .seconds) ?? 0
            numbers = try from.decodeIfPresent(BookNumbers.self, forKey: .numbers)
            match = try from.decodeIfPresent(ReadwiseBook.self, forKey: .match)
            choices = try from.decodeIfPresent([ReadwiseBook].self, forKey: .choices)
            kept = try from.decodeIfPresent(Bool.self, forKey: .kept) ?? false
            removedThere = try from.decodeIfPresent(Bool.self, forKey: .removedThere) ?? false
            waiting = try from.decodeIfPresent([ListeningSession].self, forKey: .waiting) ?? []
            sent = try from.decodeIfPresent([ListeningSession].self, forKey: .sent) ?? []
            refused = try from.decodeIfPresent(Int.self, forKey: .refused) ?? 0
            takeBack = try from.decodeIfPresent([Int].self, forKey: .takeBack) ?? []
            bringBack = try from.decodeIfPresent(Bool.self, forKey: .bringBack) ?? false
            finish = try from.decodeIfPresent(Date.self, forKey: .finish)
            finishTold = try from.decodeIfPresent(Date.self, forKey: .finishTold)
        }

        /// Lets go of what waits. What waited to move to another book stays where it is.
        mutating func letGo() {
            sent += waiting.compactMap { one in one.old.map { var back = one; back.there = $0; back.old = nil; back.tried = nil; return back } }
            waiting = []
            finish = nil
        }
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
        /// Nothing heard before this is sent: the record of what went was lost then.
        var floor: Date?
        /// Log entries dealt with, and when they ended. Kept across books, as joining files moves entries from one to another.
        var seen: [UUID: Date] = [:]

        public var isOn: Bool { since != nil }
        public var waiting: Int { books.values.reduce(0) { $0 + ($1.kept ? 0 : $1.waiting.count) } }
        public var needsChoice: Int { books.values.count { $0.needsChoice } }
        public init() {}

        public init(from decoder: any Decoder) throws {
            let from = try decoder.container(keyedBy: CodingKeys.self)
            since = try from.decodeIfPresent(Date.self, forKey: .since)
            asked = try from.decodeIfPresent(Bool.self, forKey: .asked) ?? false
            shelf = try from.decodeIfPresent(Bool.self, forKey: .shelf) ?? true
            feed = try from.decodeIfPresent(Bool.self, forKey: .feed) ?? false
            lastSent = try from.decodeIfPresent(Date.self, forKey: .lastSent)
            books = try from.decodeIfPresent([UUID: Entry].self, forKey: .books) ?? [:]
            floor = try from.decodeIfPresent(Date.self, forKey: .floor)
            seen = try from.decodeIfPresent([UUID: Date].self, forKey: .seen) ?? [:]
        }
    }

    public private(set) var state: State
    private let file: URL
    private let ask: Asking
    private var sending: Task<Void, Error>?
    /// The longest book Readwise takes: 100 hours.
    private static let longest = 360_000
    private static let open: Set<String> = ["unsorted", "interested", "want_to_read"]

    /// False while the record is there but cannot be read, as before the phone is first unlocked. Nothing is sent or written then.
    private var loaded = false

    public init(folder: URL, ask: @escaping Asking) {
        file = folder.appending(path: "readwise-books.json")
        self.ask = ask
        (state, loaded) = Self.load(file)
    }

    /// The state as it is kept, read again if it could not be before.
    public func current() -> State {
        if !loaded { (state, loaded) = Self.load(file) }
        return state
    }

    private static func load(_ file: URL) -> (State, Bool) {
        guard FileManager.default.fileExists(atPath: file.path) else { return (State(), true) }
        guard let data = try? Data(contentsOf: file) else { return (State(), false) }
        if let state = try? JSONDecoder().decode(State.self, from: data) { return (state, true) }
        // Broken beyond reading. What was sent is not known any more, so nothing from before now is.
        try? FileManager.default.removeItem(at: file.appendingPathExtension("broken"))
        try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("broken"))
        var fresh = State()
        fresh.floor = .now
        return (fresh, true)
    }

    @discardableResult private func save() -> Bool {
        guard loaded else { return false }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch { return false }
    }

    // MARK: What the listener decides

    public func turnOn(since: Date) { _ = current(); state.since = since; state.asked = true; save() }

    /// What waited is let go of: turning it on again starts from then, or with the last 30 days if the listener says so.
    /// One that was tried may be there already, so it is not offered again.
    public func turnOff() {
        state.since = nil
        state.asked = true
        let free = Set(state.books.values.flatMap(\.waiting).filter { $0.tried == nil && $0.old == nil }.map(\.ended))
        state.seen = state.seen.filter { !free.contains($0.value) }
        for id in state.books.keys { state.books[id]!.letGo() }
        save()
    }

    /// Readwise was disconnected. The next connection is asked afresh; what was sent is still remembered, so it never goes twice.
    /// The next account may be another one: its feed, and what was asked about this one's books, start over.
    public func disconnected() {
        turnOff()
        state.asked = false
        state.feed = false
        state.shelf = true
        for id in state.books.keys { state.books[id]!.choices = nil; state.books[id]!.removedThere = false }
        save()
    }

    /// Lets a book be chosen for, or kept to oneself, before any of it has been sent.
    public func know(_ book: HeardBook) {
        guard !book.sample, state.books[book.id] == nil else { return }
        state.books[book.id] = Entry(title: book.title, author: book.author, seconds: book.seconds, numbers: book.numbers)
        save()
    }

    public func keepShelf(_ on: Bool) { state.shelf = on; save() }
    public func post(_ on: Bool) { state.feed = on; save() }

    /// This is the book there, or, with nil, Gleeman finds it again. What was sent to another one moves along.
    public func choose(_ book: ReadwiseBook?, for id: UUID) {
        guard var entry = state.books[id] else { return }
        if entry.match?.id != book?.id, entry.match != nil, book != nil {
            entry.waiting = (entry.sent.map { var one = $0; one.old = one.there; one.there = nil; return one } + entry.waiting).sorted { $0.began < $1.began }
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

    /// Files were joined into one book, or one split: what was kept to oneself stays so.
    public func carry(from: [UUID], to: [HeardBook]) {
        guard from.contains(where: { state.books[$0]?.kept == true }) else { return }
        for book in to { know(book); if state.books[book.id] != nil { keepToMyself(book.id) } }
    }

    public func keepToMyself(_ id: UUID) {
        state.books[id]?.kept = true
        state.books[id]?.letGo()
        state.books[id]?.choices = nil
        save()
    }

    // MARK: Taking in what was heard

    public func last30Days(_ books: [HeardBook], now: Date) -> (sessions: Int, books: Int) {
        let counts = books.filter { !$0.sample }.map { book in
            ListeningSession.finished(in: book.log, seen: Set(state.seen.keys), since: max(now.addingTimeInterval(-PlayLog.keepFor), state.floor ?? .distantPast), now: now, zone: "").count { $0.session.isLongEnough }
        }
        return (counts.reduce(0, +), counts.count { $0 > 0 })
    }

    /// Notes the sessions that are over, so they are kept here until they are sent, however long that takes.
    public func take(_ books: [HeardBook], now: Date, zone: String) {
        guard let since = current().since.map({ max($0, state.floor ?? .distantPast) }), loaded else { return }
        let before = state
        // Anything older was in reach of an earlier look, and its entry may be forgotten below.
        let from = max(since, now.addingTimeInterval(-PlayLog.keepFor * 1.5))
        for book in books where !book.sample {
            for (found, visits) in ListeningSession.finished(in: book.log, seen: Set(state.seen.keys), since: from, now: now, zone: zone) {
                for visit in visits { state.seen[visit] = found.ended }
                // A file replaced by a shorter one leaves places past its end, which Readwise would refuse.
                var session = found
                session.to = min(session.to, book.seconds)
                guard session.isLongEnough, session.from >= 0, session.to <= Double(Self.longest) else { continue }
                var entry = state.books[book.id] ?? Entry(title: book.title, author: book.author, seconds: book.seconds)
                if !entry.kept { entry.waiting.append(session) }
                state.books[book.id] = entry
            }
            guard var entry = state.books[book.id] else { continue }
            entry.title = book.title
            entry.author = book.author
            entry.seconds = book.seconds
            entry.numbers = book.numbers ?? entry.numbers
            if let finished = book.finished, finished >= since, finished != entry.finishTold, !entry.kept, !(entry.sent.isEmpty && entry.waiting.isEmpty) { entry.finish = finished } else { entry.finish = nil }
            state.books[book.id] = entry
        }
        state.seen = state.seen.filter { now.timeIntervalSince($0.value) < PlayLog.keepFor * 2 }
        if state != before { save() }
    }

    /// The session that is not over yet, if any. Nothing is said of a book kept to oneself or of the sample.
    public func coming(_ books: [HeardBook], now: Date) -> ComingSession? {
        guard let since = current().since.map({ max($0, state.floor ?? .distantPast) }) else { return nil }
        var last: Date?, short = false
        for book in books where !book.sample && state.books[book.id]?.kept != true {
            for (session, visits) in ListeningSession.all(in: book.log, seen: Set(state.seen.keys), since: since, zone: "") {
                if let open = book.log.open?.id, visits.contains(open) { return .playing }
                guard now.timeIntervalSince(session.ended) < ListeningSession.longestBreak else { continue }
                if session.isLongEnough { last = max(last ?? .distantPast, session.ended) } else { short = true }
            }
        }
        return last.map { .after($0.addingTimeInterval(ListeningSession.longestBreak)) } ?? (short ? .tooShort : nil)
    }

    // MARK: Sending

    /// Sends what waits. One round at a time: a second call waits for the first and then looks again.
    public func send(now: Date) async throws {
        while let running = sending { _ = try? await running.value }
        guard current().isOn, loaded else { return }
        // Cleared by the round itself, before anyone who waits for it is told. Cleared by the caller, a second one could look first: it
        // would find the ended round, wait for it without ever letting go, and look again for ever.
        let task = Task {
            defer { sending = nil }
            try await round(now: now)
        }
        sending = task
        try await task.value
    }

    private func round(now: Date) async throws {
        var library: [ReadwiseBook]?
        let order = state.books.keys.sorted { (state.books[$0]?.waiting.first?.began ?? .distantFuture) < (state.books[$1]?.waiting.first?.began ?? .distantFuture) }
        // What Readwise will not take of one book does not hold up the others.
        var refused: Problem?
        for id in order where state.books[id]?.takeBack.isEmpty == false {
            do { try await takeBack(id) } catch Problem.refused(let status) { refused = .refused(status) }
        }
        // The books already known are looked up together, as Readwise answers only so many questions a minute.
        let known = Set(order.compactMap { wanted($0)?.match?.id }).sorted()
        var found: [Int: [String: Any]] = [:]
        for start in stride(from: 0, to: known.count, by: 100) {
            let some = known[start..<min(start + 100, known.count)]
            for raw in try await results("GET", "books", ["ids": some.map(String.init).joined(separator: ","), "limit": "100"]) { if let id = raw["id"] as? Int { found[id] = raw } }
        }
        // One that has waited long may have gone from another phone, or from this one before it was restored from a backup.
        let long = order.compactMap(wanted).flatMap(\.waiting).filter { $0.tried == nil && now.timeIntervalSince($0.ended) > 3600 }
        var there: [[String: Any]] = []
        if !long.isEmpty { there = try await sessions(around: long) }
        for id in order {
            do {
                try await send(id, library: &library, found: found, there: there, now: now)
                if state.books[id]?.takeBack.isEmpty == false { try await takeBack(id) }
            } catch Problem.refused(let status) { refused = .refused(status) }
        }
        if let refused { throw refused }
    }

    /// A book with something to send, if it may be. Asked again after every wait: the listener may have changed their mind.
    private func wanted(_ id: UUID) -> Entry? {
        guard state.isOn, let entry = state.books[id], !entry.kept, entry.choices == nil, !entry.removedThere else { return nil }
        return entry.waiting.isEmpty && (entry.finish == nil || !state.shelf) ? nil : entry
    }

    private func stillWanted(_ id: UUID, _ book: Int) -> Entry? { wanted(id).flatMap { $0.match?.id == book ? $0 : nil } }

    private func takeBack(_ id: UUID) async throws {
        while let some = state.books[id].map({ Array($0.takeBack.prefix(100)) }), !some.isEmpty {
            _ = try await results("DELETE", "sessions", ["ids": some.map(String.init).joined(separator: ",")])
            state.books[id]?.takeBack.removeAll { some.contains($0) }
            save()
        }
    }

    private func send(_ id: UUID, library: inout [ReadwiseBook]?, found: [Int: [String: Any]], there: [[String: Any]], now: Date) async throws {
        // Three looks at most: one that finds the book gone, one that finds it again, one that sends.
        for look in 0..<3 {
            guard let entry = wanted(id) else { return }
            guard let match = entry.match else {
                if library == nil { library = try await self.library() }
                try await find(id, in: library!)
                continue
            }
            var raw = look == 0 ? found[match.id] : nil
            if raw == nil { raw = try await results("GET", "books", ["ids": String(match.id)]).first }
            guard let entry = stillWanted(id, match.id) else { return }
            guard let raw, let book = Self.book(raw) else { state.books[id]?.match = nil; save(); continue }
            state.books[id]?.match = book
            if book.shelf != "deleted" {
                state.books[id]?.bringBack = false
            } else if !entry.bringBack {
                state.books[id]?.removedThere = true
                save()
                return
            }
            guard try await prepare(id, book, raw) else { return }
            for one in state.books[id]?.waiting ?? [] where one.tried == nil {
                if let number = Self.find(one, in: book.id, among: there) { settle(one, of: id, in: book.id, as: number) }
            }
            try await sessions(id, to: book.id, now: now)
            try await finish(id, book.id)
            return
        }
    }

    private func find(_ id: UUID, in library: [ReadwiseBook]) async throws {
        guard let entry = wanted(id), entry.match == nil else { return }
        switch ReadwiseBook.match(title: entry.title, author: entry.author, numbers: entry.numbers, in: library) {
        case .one(let book): state.books[id]?.match = book
        case .some(let books): state.books[id]?.choices = books
        case .none:
            // Adding it would bring back a book the listener took off their shelves, so that is asked.
            let gone = library.filter { $0.shelf == "deleted" }.map { var one = $0; one.shelf = ""; return one }
            let old: ReadwiseBook? = switch ReadwiseBook.match(title: entry.title, author: entry.author, numbers: entry.numbers, in: gone) {
            case .one(let book): book
            case .some(let books): books.first
            case .none: nil
            }
            if var old {
                old.shelf = "deleted"
                state.books[id]?.match = old
                state.books[id]?.removedThere = true
                break
            }
            // No shelf is sent: Readwise may know the book by another name, on a shelf that is not to change. It is read back next.
            // The numbers go first: one of any edition leads to the book that is there already.
            var product = ["title": String(entry.title.prefix(511)), "author": String(entry.author.prefix(511))]
            product["isbn"] = entry.numbers?.isbn
            product["asin"] = entry.numbers?.asin
            let made = try await results("POST", "books", items: [["product": product]]).first?["book_id"] as? Int
            // It led to a book the listener took off their shelves, and put it back. It is taken off again, and asked about.
            if let made, let old = library.first(where: { $0.id == made && $0.shelf == "deleted" }) {
                state.books[id]?.match = old
                state.books[id]?.removedThere = true
                save()
                _ = try await results("DELETE", "books", ["ids": String(made)])
                return
            }
            guard let now = wanted(id), now.match == nil else { return }
            if let made { state.books[id]?.match = ReadwiseBook(id: made, title: entry.title, author: entry.author, shelf: "want_to_read") } else { state.books[id]?.choices = [] }
        }
        save()
    }

    /// Sees that the book there has its length, without which it shows no progress, and is on the right shelf.
    private func prepare(_ id: UUID, _ book: ReadwiseBook, _ raw: [String: Any]) async throws -> Bool {
        guard let entry = stillWanted(id, book.id) else { return false }
        let total = Self.total(entry), deleted = book.shelf == "deleted"
        if (raw["manual_total_seconds"] as? Int ?? 0) < total {
            // Refused while a reading session is open there: the sessions wait for the next time.
            guard try await results("PATCH", "books", items: [["id": book.id, "manual_total_seconds": total]]).first?["status"] as? String == "updated" else { throw Problem.refused(200) }
        }
        guard let entry = stillWanted(id, book.id) else { return false }
        // Only a book chosen by hand gets this far from the deleted shelf.
        guard deleted || state.shelf && Self.open.contains(book.shelf) else { return true }
        var item: [String: Any] = ["id": book.id, "status": "currently_reading"]
        if raw["started_reading_at"] as? String == nil, let date = Self.start(entry) { item["started_reading_at"] = Self.stamp(date) }
        if try await results("PATCH", "books", items: [item]).first?["status"] as? String == "updated", state.books[id]?.match?.id == book.id {
            state.books[id]?.match?.shelf = "currently_reading"
            state.books[id]?.bringBack = false
            save()
        }
        return stillWanted(id, book.id) != nil
    }

    private func sessions(_ id: UUID, to book: Int, now: Date) async throws {
        try await findTried(id)
        while true {
            guard let entry = stillWanted(id, book) else { return }
            let some = Array(entry.waiting.prefix(10))
            if some.isEmpty { return }
            for index in some.indices { state.books[id]!.waiting[index].tried = book }
            // Without a note that they were tried, a lost answer would send them twice. No room to write one: they wait.
            guard save() else { throw Problem.busy }
            let items: [[String: Any]] = some.map { one in
                ["book_id": book, "started_at": Self.stamp(one.began), "ended_at": Self.stamp(one.ended), "paused_seconds": Int(one.paused), "format": "audiobook",
                 "seconds_at_start": Int(one.from), "seconds_at_end": Int(one.to), "timezone": one.zone, "publish_to_feed": state.feed]
            }
            let answers = try await results("POST", "sessions", items: items)
            var gone = false
            for (one, answer) in zip(some, answers) {
                if let there = answer["session_id"] as? Int {
                    settle(one, of: id, in: book, as: there)
                    state.lastSent = now
                    continue
                }
                guard let index = state.books[id]?.waiting.firstIndex(where: { $0.id == one.id }) else { continue }
                if (answer["error"] as? [String: Any])?["code"] as? String == "not_found" {
                    state.books[id]!.waiting[index].tried = nil
                    gone = true
                } else {
                    var back = state.books[id]!.waiting.remove(at: index)
                    state.books[id]!.refused += 1
                    // It could not move, so it stays where it was.
                    if let old = back.old { back.there = old; back.old = nil; back.tried = nil; state.books[id]!.sent.append(back) }
                }
            }
            if gone, state.books[id]?.match?.id == book { state.books[id]?.match = nil }
            save()
            if gone || answers.count < some.count { return }
        }
    }

    /// A session is in Readwise. The listener may meanwhile have chosen another book or kept this one to themselves: then it is
    /// taken back, and still waits if it is for another book. If they only turned sending off, what went stays.
    private func settle(_ one: ListeningSession, of id: UUID, in book: Int, as there: Int) {
        guard var entry = state.books[id] else { return }
        let index = entry.waiting.firstIndex { $0.id == one.id }
        if entry.kept || entry.match.map({ $0.id != book }) == true {
            entry.takeBack.append(there)
            if let index { entry.waiting[index].tried = nil }
        } else {
            if let index { entry.waiting.remove(at: index) }
            var done = one
            done.there = there
            done.tried = nil
            if let old = one.old {
                done.old = nil
                entry.sent.removeAll { $0.there == old }
                entry.takeBack.append(old)
            }
            entry.sent.append(done)
        }
        state.books[id] = entry
    }

    /// Looks for sessions that were sent and never answered, in the book they were sent to, so none is made twice.
    private func findTried(_ id: UUID) async throws {
        let tried = Dictionary(grouping: state.books[id]?.waiting.filter { $0.tried != nil } ?? []) { $0.tried! }
        for (book, some) in tried.sorted(by: { $0.key < $1.key }) {
            let there = try await sessions(around: some, in: book)
            for one in some {
                if let number = Self.find(one, in: book, among: there) { settle(one, of: id, in: book, as: number) }
                else if let index = state.books[id]?.waiting.firstIndex(where: { $0.id == one.id && $0.tried == book }) { state.books[id]!.waiting[index].tried = nil }
            }
            save()
        }
    }

    /// What Readwise has from the days of these sessions.
    private func sessions(around some: [ListeningSession], in book: Int? = nil) async throws -> [[String: Any]] {
        var query = ["started_after": Self.stamp(some.map(\.began).min()!.addingTimeInterval(-5)), "started_before": Self.stamp(some.map(\.began).max()!.addingTimeInterval(5))]
        query["book_ids"] = book.map(String.init)
        return try await all("sessions", query)
    }

    /// The same session there, by when it began and from where.
    private static func find(_ one: ListeningSession, in book: Int, among there: [[String: Any]]) -> Int? {
        there.first { raw in
            guard raw["book_id"] as? Int == book, let began = date(raw["started_at"]), raw["seconds_at_start"] as? Int == Int(one.from) else { return false }
            return abs(began.timeIntervalSince(one.began)) < 2
        }?["id"] as? Int
    }

    private func finish(_ id: UUID, _ book: Int) async throws {
        guard state.shelf, let entry = stillWanted(id, book), let date = entry.finish, let match = entry.match else { return }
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
        // It is added now, so it can be used even if it cannot be read back yet.
        return (try? await results("GET", "books", ["ids": String(id)]))?.first.flatMap(Self.book) ?? ReadwiseBook(id: id, title: "ISBN \(isbn)", author: nil, shelf: "want_to_read")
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
        case 408, 429: throw Problem.busy
        case 400..<500: throw Problem.refused(answer.status)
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
                            cover: cover.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }, finished: date(raw["finished_reading_at"]),
                            numbers: BookNumbers(isbn: product?["isbn"] as? String, asin: product?["asin"] as? String))
    }
}
