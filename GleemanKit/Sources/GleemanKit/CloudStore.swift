import Foundation

/// Why iCloud could not be read or written.
public enum CloudTrouble: Error, Equatable, Sendable {
    case signedOut, full, away
    /// What was there is gone: taken away here, on another device, or in Settings. It is never made again by itself.
    case removed
    /// The encrypted data was reset with the account, so nobody can read what is there.
    case reset
    /// The list of changes has to be read from its beginning.
    case oldToken
    case wait(TimeInterval)
    /// A later version of the app made what is there, and this one would not understand it.
    case newer
    /// Signed in with another account than the one this was turned on for.
    case otherAccount
    case other(Int)
}

/// A mark as iCloud has it, with the version it has there.
public struct CloudHeld: Codable, Equatable, Sendable {
    public var mark: CloudMark, tag: Data
    public init(mark: CloudMark, tag: Data) { (self.mark, self.tag) = (mark, tag) }
}

public struct CloudSend: Sendable {
    public var mark: CloudMark
    /// The version it is to take the place of. Nil for one iCloud has not had.
    public var tag: Data?
    public init(mark: CloudMark, tag: Data?) { (self.mark, self.tag) = (mark, tag) }
}

public struct CloudNews: Sendable {
    public var books: [CloudBook] = [], marks: [CloudHeld] = []
    /// Records that were not whole.
    public var passed = 0
    /// Which making of the place in iCloud this is, when that is among the news. One that was removed and made again is another.
    public var zone: String?
    public var token: Data
    public init(token: Data) { self.token = token }
}

public struct CloudSaved: Sendable {
    public var books: Set<String> = [], marks: [CloudHeld] = []
    /// What iCloud has in place of those another device was first with.
    public var refused: [CloudHeld] = []
    /// Marks sent with a version iCloud no longer knows.
    public var gone: Set<UUID> = []
    /// The names of records iCloud will not take as they are, such as one that is too large.
    public var never: Set<String> = []
    public var full = false
    /// How long to leave iCloud alone, when it took only a part.
    public var wait: TimeInterval?
    public init() {}
}

/// Where devices leave word for each other. Only `make` ever makes the place itself.
public protocol CloudStore: Sendable {
    /// Whose iCloud this is. Not a name.
    func account() async throws(CloudTrouble) -> String
    func exists() async throws(CloudTrouble) -> Bool
    /// Makes the place, or finds it made, and says which making it is. `again` is the one to make again after a reset.
    func make(_ again: String?) async throws(CloudTrouble) -> String
    func news(since: Data?) async throws(CloudTrouble) -> CloudNews
    func save(_ books: [CloudBook], _ marks: [CloudSend]) async throws(CloudTrouble) -> CloudSaved
    /// All of it, for every device.
    func remove() async throws(CloudTrouble)
}

/// Which records this version understands. A later one that changes what they mean writes a higher number where the place was made, and
/// those that know no better leave everything alone until they are brought up to date. It has to be asked from the first version on.
let cloudVersion = 1

extension CloudMark { var record: String { "mark-\(id.uuidString)" } }

/// Stands in for iCloud in tests. Every device has a `MemoryCloudStore` of its own on it.
public actor MemoryCloud {
    struct Token: Codable { var making: String, count: Int }
    private var books: [String: (book: CloudBook, at: Int)] = [:], marks: [UUID: (mark: CloudMark, at: Int)] = [:]
    private var making: (name: String, at: Int)?
    private var count = 0
    private var version = cloudVersion
    /// How many records fit.
    public var limit = Int.max
    /// The marks it will not take.
    public var refuses: Set<UUID> = []
    /// Every record saved until now.
    public private(set) var saves = 0
    public init() {}

    public func set(_ change: @Sendable (isolated MemoryCloud) -> Void) { change(self) }
    public var all: (books: [CloudBook], marks: [CloudMark]) { (books.values.map(\.book), marks.values.map(\.mark)) }

    /// As a later version of the app would leave it.
    public func needs(_ version: Int) { count += 1; self.version = version; making?.at = count }

    var isMade: Bool { making != nil }
    func make(_ again: String?) throws(CloudTrouble) -> String {
        if version > cloudVersion { throw .newer }
        if let making { return making.name }
        count += 1
        making = (again ?? UUID().uuidString, count)
        return making!.name
    }
    /// Taken away. With `keeps` false for a version that is known, as after a reset.
    public func remove() { (books, marks, making) = ([:], [:], nil) }

    func news(since: Data?) throws(CloudTrouble) -> CloudNews {
        guard let making else { throw .removed }
        let token = since.flatMap { try? JSONDecoder().decode(Token.self, from: $0) }
        if let token, token.making != making.name { throw .oldToken }
        let from = token?.count ?? 0
        var news = CloudNews(token: (try? JSONEncoder().encode(Token(making: making.name, count: count))) ?? Data())
        news.books = books.values.filter { $0.at > from }.sorted { $0.at < $1.at }.map(\.book)
        news.marks = marks.values.filter { $0.at > from }.sorted { $0.at < $1.at }.map { CloudHeld(mark: $0.mark, tag: Self.tag($0.at)) }
        news.zone = making.at > from ? making.name : nil
        if news.zone != nil, version > cloudVersion { throw .newer }
        return news
    }

    func save(_ new: [CloudBook], _ sent: [CloudSend]) throws(CloudTrouble) -> CloudSaved {
        guard making != nil else { throw .removed }
        var out = CloudSaved()
        func fits(_ known: Bool) -> Bool {
            if known || books.count + marks.count < limit { return true }
            out.full = true
            return false
        }
        for book in new where fits(books[book.id] != nil) {
            count += 1
            saves += 1
            books[book.id] = (book, count)
            out.books.insert(book.id)
        }
        for one in sent {
            let id = one.mark.id
            if refuses.contains(id) { out.never.insert(one.mark.record); continue }
            if let there = marks[id], one.tag != Self.tag(there.at) { out.refused.append(CloudHeld(mark: there.mark, tag: Self.tag(there.at))); continue }
            if marks[id] == nil, one.tag != nil { out.gone.insert(id); continue }
            guard fits(marks[id] != nil) else { continue }
            count += 1
            saves += 1
            marks[id] = (one.mark, count)
            out.marks.append(CloudHeld(mark: one.mark, tag: Self.tag(count)))
        }
        return out
    }

    /// Puts a record there as another app might, without asking anything of it.
    public func put(_ mark: CloudMark) { count += 1; marks[mark.id] = (mark, count) }
    public func put(_ book: CloudBook) { count += 1; books[book.id] = (book, count) }

    private static func tag(_ at: Int) -> Data { Data(String(at).utf8) }
}

/// One device's way to a `MemoryCloud`, with trouble of its own.
public actor MemoryCloudStore: CloudStore {
    private let cloud: MemoryCloud
    public var trouble: CloudTrouble?
    /// The next save gets there, but nobody hears of it.
    public var losesNextAnswer = false
    public var user = "one"
    /// Done once, just before the next marks are saved: what another device does in that moment.
    public var beforeSaving: (@Sendable () async -> Void)?
    public private(set) var asked = 0
    /// After so many more saves the network is gone.
    public var savesLeft: Int?
    /// Marks this device cannot read yet.
    public var cannotRead: Set<UUID> = []

    public init(_ cloud: MemoryCloud) { self.cloud = cloud }
    public func set(_ change: @Sendable (isolated MemoryCloudStore) -> Void) { change(self) }

    private func ask() throws(CloudTrouble) {
        asked += 1
        if let trouble { throw trouble }
    }
    public func account() async throws(CloudTrouble) -> String { try ask(); return user }
    public func exists() async throws(CloudTrouble) -> Bool { try ask(); return await cloud.isMade }
    public func make(_ again: String?) async throws(CloudTrouble) -> String {
        // Making it again is what ends a reset.
        if trouble == .reset { trouble = nil }
        try ask()
        return try await cloud.make(again)
    }
    public func news(since: Data?) async throws(CloudTrouble) -> CloudNews {
        try ask()
        var news = try await cloud.news(since: since)
        let all = news.marks.count
        news.marks.removeAll { cannotRead.contains($0.mark.id) }
        news.passed = all - news.marks.count
        return news
    }
    public func save(_ books: [CloudBook], _ marks: [CloudSend]) async throws(CloudTrouble) -> CloudSaved {
        try ask()
        if let left = savesLeft { guard left > 0 else { throw .away }; savesLeft = left - 1 }
        if !marks.isEmpty, let first = beforeSaving { beforeSaving = nil; await first() }
        let saved = try await cloud.save(books, marks)
        if losesNextAnswer { losesNextAnswer = false; throw .away }
        return saved
    }
    public func remove() async throws(CloudTrouble) {
        if trouble != .reset { try ask() }
        await cloud.remove()
    }
}
