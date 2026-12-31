import Foundation

/// What the listener wants kept in step.
public struct CloudChoice: Codable, Equatable, Sendable {
    public var places: Bool, marks: Bool
    public init(places: Bool = true, marks: Bool = true) { (self.places, self.marks) = (places, marks) }
}

/// What a device remembers of iCloud. The list of changes it has read up to and what those brought are always written together.
struct CloudMemory: Codable, Equatable, Sendable {
    struct Known: Codable, Equatable, Sendable {
        /// How the mark last was in both places.
        var base: CloudBase?
        var tag: Data?
        /// What was sent since without hearing back. Any of them can have arrived.
        var tried: [CloudBase] = []
        /// The state iCloud would not take. Not sent again until it changes, or a day has gone by.
        var never: String?
        var book: UUID?
    }
    var account: String?
    /// Which making of the place in iCloud this device knows.
    var zone: String?
    var token: Data?
    var books: [String: CloudBook] = [:]
    var marks: [UUID: Known] = [:]
    /// Marks that were read and are not in a book here yet.
    var pending: [UUID: CloudHeld] = [:]
    var offers = CloudOffers()
    /// When each book's marks were last written, for those where all of it was dealt with.
    var stamps: [UUID: Date] = [:]
    /// Marks of a book the listener had forgotten, and when. They stay in iCloud and do not come here, unless the book is added again.
    var forgotten: [UUID: Date] = [:]
    /// When something could not be read, or was refused. The whole is asked for again a day later.
    var unread: Date?
}

/// What moved since the whole memory was written: a few lines, where the whole of a large library is megabytes.
struct CloudChanges: Codable {
    struct Part<Key: Hashable & Codable & Sendable, Value: Codable & Equatable & Sendable>: Codable {
        var moved: [Key: Value] = [:], gone: [Key] = []
        init(_ old: [Key: Value], _ new: [Key: Value]) {
            guard old != new else { return }
            moved = new.filter { old[$0.key] != $0.value }
            gone = old.keys.filter { new[$0] == nil }
        }
        var count: Int { moved.count + gone.count }
        func apply(_ all: inout [Key: Value]) {
            all.merge(moved) { $1 }
            for key in gone { all[key] = nil }
        }
    }
    var whole: UUID
    /// All that is small, with nothing in the large ones.
    var rest: CloudMemory
    var books: Part<String, CloudBook>, marks: Part<UUID, CloudMemory.Known>, pending: Part<UUID, CloudHeld>, offers: Part<UUID, CloudOffers.Known>, stamps: Part<UUID, Date>

    init(_ whole: UUID, _ old: CloudMemory, _ new: CloudMemory) {
        (self.whole, rest) = (whole, new)
        (rest.books, rest.marks, rest.pending, rest.offers, rest.stamps) = ([:], [:], [:], CloudOffers(), [:])
        books = Part(old.books, new.books)
        marks = Part(old.marks, new.marks)
        pending = Part(old.pending, new.pending)
        offers = Part(old.offers.books, new.offers.books)
        stamps = Part(old.stamps, new.stamps)
    }
    var count: Int { books.count + marks.count + pending.count + offers.count + stamps.count }

    func applied(to old: CloudMemory) -> CloudMemory {
        var new = rest
        (new.books, new.marks, new.pending, new.offers, new.stamps) = (old.books, old.marks, old.pending, old.offers, old.stamps)
        books.apply(&new.books)
        marks.apply(&new.marks)
        pending.apply(&new.pending)
        offers.apply(&new.offers.books)
        stamps.apply(&new.stamps)
        return new
    }
}

/// The files. That it was on is kept apart, so a lost memory is never taken for a first time.
struct CloudFiles {
    enum Why: String, Codable, Sendable { case removed, otherAccount, damaged }
    struct On: Codable, Equatable, Sendable {
        var active = false, choice = CloudChoice(), why: Why?
        /// When everything was last in step, and when iCloud was last read.
        var last: Date?, read: Date?
    }
    enum Read<Value> { case kept(Value), missing, damaged, unreadable }

    private struct Whole: Codable { var id: UUID, memory: CloudMemory }
    /// More than this moved: the whole is written again.
    private static let few = 300

    let folder: URL
    private var whole: (id: UUID, memory: CloudMemory)?
    init(folder: URL) { self.folder = folder }

    private var on: URL { folder.appending(path: "in-step-cloud.on") }
    /// Each is there twice.
    private func urls(_ name: String) -> [URL] { [folder.appending(path: "in-step-cloud.\(name).json"), folder.appending(path: "in-step-cloud.\(name).last.json")] }

    static func isUsed(in folder: URL) -> Bool { FileManager.default.fileExists(atPath: CloudFiles(folder: folder).on.path) }

    func readOn() -> Read<On> { read(on) }
    func write(_ value: On) { try? JSONEncoder().encode(value).write(to: on, options: .atomic) }

    mutating func readMemory() -> Read<CloudMemory> {
        let all: Read<Whole> = first(urls("whole"))
        switch all {
        case .missing: return .missing
        case .damaged: return .damaged
        case .unreadable: return .unreadable
        case .kept(let all):
            whole = (all.id, all.memory)
            let changes: Read<CloudChanges> = first(urls("changes"))
            switch changes {
            case .unreadable: whole = nil; return .unreadable
            // Those of an earlier whole were in it when it was written. Without any, what is remembered is a little older: iCloud tells the rest again.
            case .kept(let changes) where changes.whole == all.id: return .kept(changes.applied(to: all.memory))
            default: return .kept(all.memory)
            }
        }
    }

    /// The whole first, then what moved since: ended in between, the whole has it all.
    mutating func write(_ new: CloudMemory) -> Bool {
        var changes = whole.map { CloudChanges($0.id, $0.memory, new) }
        if changes == nil || changes!.count > Self.few {
            let id = UUID()
            guard put(Whole(id: id, memory: new), in: urls("whole")) else { return false }
            whole = (id, new)
            changes = CloudChanges(id, new, new)
        }
        return put(changes!, in: urls("changes"))
    }

    private func put(_ value: some Encodable, in urls: [URL]) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        do {
            for url in urls { try data.write(to: url, options: .atomic) }
            return true
        } catch { return false }
    }

    private func first<Value: Decodable>(_ urls: [URL]) -> Read<Value> {
        let first: Read<Value> = read(urls[0])
        switch first {
        case .kept, .unreadable: return first
        case .missing, .damaged:
            let second: Read<Value> = read(urls[1])
            if case .missing = second { return first }
            return second
        }
    }

    private func read<Value: Decodable>(_ url: URL) -> Read<Value> {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        switch SavedFile.read(Value.self, from: url) {
        case .kept(let value): return .kept(value)
        // It was there and is moved aside now.
        case .missing: return .damaged
        case .unreadable: return .unreadable
        }
    }
}

public enum CloudDevice {
    /// This installation's own name in iCloud, made once. Nil when it cannot be kept: with a new one each time every start would be another device.
    /// The app keeps it in the keychain for this device only, so a phone restored from a backup gets its own.
    public static func id(read: () -> String?, write: (String) -> Bool) -> String? {
        if let kept = read(), !kept.isEmpty { return kept }
        let new = UUID().uuidString
        return write(new) ? new : nil
    }
}
