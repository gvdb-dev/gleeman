import Foundation

extension Mark {
    /// The longest stretch a mark can have, in seconds. They are a minute or two, and all of the sound in one is read for its words.
    public static let longest = 3_600.0
    /// From its start or the press, whichever is first, to its end or the press.
    public var stretch: Double { max(end, pressed) - min(start, pressed) }
}

public enum TextSource: String, Codable, Sendable {
    /// No words yet, or none to be had.
    case none
    /// Transcribed on this phone.
    case phone
    /// The wording of the book itself, from the listener's own copy of it.
    case book
    /// Corrected by the listener.
    case edited
}

/// A passage the listener chose to keep. Times are seconds from the start of the book.
public struct Mark: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var book: UUID
    public var start: Double
    public var end: Double
    /// Where the book was when the button was pressed.
    public var pressed: Double
    public var text: String
    public var textFrom: TextSource
    public var note: String
    public var made: Date
    public var changed: Date
    public var reviewed: Bool
    /// When it was put in the bin, if it was.
    public var binned: Date?
    /// True once the listener has set its ends by hand, so finding its words later does not move them.
    public var trimmed: Bool? = nil

    /// How far back from the press it was asked to go, in seconds: the listener's own mark length, or less near the start of a book.
    public var reach: Double { pressed - start }
}

/// What another device says of one mark. It is only taken when the mark here is still `was`, so a change made here meanwhile stays.
public struct MarkNews: Sendable {
    public var id: UUID
    public var was: Mark?
    /// Nil when it was emptied from the bin there.
    public var now: Mark?
    /// When it was emptied.
    public var at: Date
    public init(id: UUID, was: Mark?, now: Mark?, at: Date) { (self.id, self.was, self.now, self.at) = (id, was, now, at) }
}

public enum MarkError: Error, Equatable { case unreadable }

/// Marks, one file a book, written whole and swapped in. A press returns only once it is on disk.
public actor MarkStore {
    private let folder: URL
    private var lastPress: (book: UUID, at: Date, mark: UUID)?

    private struct Kept: Codable {
        var marks: [Mark] = []
        /// Marks emptied from the bin, and when: what a later sync needs to know.
        var deleted: [UUID: Date] = [:]
    }

    public init(folder: URL) {
        self.folder = folder.appending(path: "Marks")
    }

    public func marks(for book: UUID) throws -> [Mark] {
        try load(book).marks.filter { $0.binned == nil }.sorted { $0.start < $1.start }
    }

    public func binned(for book: UUID) throws -> [Mark] {
        try load(book).marks.filter { $0.binned != nil }.sorted { $0.start < $1.start }
    }

    public func deleted(for book: UUID) throws -> [UUID] { Array(try load(book).deleted.keys) }

    /// Every mark of a book, binned ones too, and those emptied from the bin with when.
    public func all(for book: UUID) throws -> (marks: [Mark], deleted: [UUID: Date]) {
        let kept = try load(book)
        return (kept.marks, kept.deleted)
    }

    /// Takes marks from another device exactly as they are. Gives the ids of those it took.
    public func receive(_ news: [MarkNews], in book: UUID) throws -> Set<UUID> {
        var kept = try load(book), taken: Set<UUID> = []
        for one in news {
            let index = kept.marks.firstIndex { $0.id == one.id }
            guard index.map({ kept.marks[$0] }) == one.was else { continue }
            if let now = one.now {
                if let index { kept.marks[index] = now } else { kept.marks.append(now) }
                kept.deleted[one.id] = nil
            } else {
                if let index { kept.marks.remove(at: index) }
                kept.deleted[one.id] = one.at
            }
            taken.insert(one.id)
        }
        if !taken.isEmpty { try save(kept, book) }
        return taken
    }

    /// When each book's marks were last written, without reading any.
    public func stamps() -> [UUID: Date] { fileStamps(in: folder) }

    /// Makes a mark of the `length` seconds before `place`. A press within five seconds of the last, on the same book, extends that mark.
    public func press(book: UUID, place: Double, at: Date, length: Double = 30) throws -> (mark: Mark, isNew: Bool) {
        var kept = try load(book)
        if let last = lastPress, last.book == book, abs(at.timeIntervalSince(last.at)) <= 5, let index = kept.marks.firstIndex(where: { $0.id == last.mark && $0.binned == nil }),
           // From another part of the book it is a mark of its own, not one with all between them.
           max(kept.marks[index].end, place) - min(kept.marks[index].start, place - length) <= 600 {
            kept.marks[index].start = min(kept.marks[index].start, max(0, place - length))
            kept.marks[index].end = max(kept.marks[index].end, place)
            kept.marks[index].pressed = place
            kept.marks[index].changed = at
            try save(kept, book)
            lastPress = (book, at, last.mark)
            return (kept.marks[index], false)
        }
        let mark = Mark(id: UUID(), book: book, start: max(0, place - length), end: place, pressed: place, text: "", textFrom: .none, note: "",
                        made: at, changed: at, reviewed: false, binned: nil)
        kept.marks.append(mark)
        try save(kept, book)
        lastPress = (book, at, mark.id)
        return (mark, true)
    }

    /// `byListener` is false for what the app does by itself, such as finding the words: that is no newer than a note made on another device.
    public func update(_ id: UUID, in book: UUID, byListener: Bool = true, _ change: @Sendable (inout Mark) -> Void) throws {
        var kept = try load(book)
        guard let index = kept.marks.firstIndex(where: { $0.id == id }) else { return }
        let before = kept.marks[index]
        change(&kept.marks[index])
        if byListener { kept.marks[index].changed = max(Date.now, before.changed.addingTimeInterval(0.001)) }
        try save(kept, book)
    }

    /// It was played: its new dot goes. That is no change to it, so one that is in the bin on another device stays there.
    public func looked(at id: UUID, in book: UUID) throws {
        try update(id, in: book, byListener: false) { $0.reviewed = true }
    }

    public func bin(_ id: UUID, in book: UUID, at: Date) throws {
        // When it was binned says enough.
        try update(id, in: book, byListener: false) { $0.binned = at }
    }

    public func restore(_ id: UUID, in book: UUID) throws {
        try update(id, in: book) { $0.binned = nil }
    }

    /// Deletes marks binned more than `days` ago, in every book, and remembers that they were deleted.
    public func emptyBin(olderThan days: Int = 30, now: Date) throws {
        for book in books() {
            // One that cannot be read is passed over, so the others are still emptied.
            guard var kept = try? load(book) else { continue }
            let old = kept.marks.filter { $0.binned.map { now.timeIntervalSince($0) > Double(days) * 86400 } ?? false }
            guard !old.isEmpty else { continue }
            for mark in old { kept.deleted[mark.id] = now }
            kept.marks.removeAll { mark in old.contains { $0.id == mark.id } }
            try save(kept, book)
        }
    }

    /// Moves a book's marks, binned ones too, to wherever `place` puts each: for a book that is joined to others or split.
    public func transfer(from book: UUID, _ place: @Sendable (Mark) -> Mark) throws {
        let kept = try load(book)
        var stay = Kept(marks: [], deleted: kept.deleted), gone: [UUID: [Mark]] = [:]
        for mark in kept.marks {
            let moved = place(mark)
            if moved.book == book { stay.marks.append(moved) } else { gone[moved.book, default: []].append(moved) }
        }
        for (other, marks) in gone {
            var there = try load(other)
            there.marks += marks
            try save(there, other)
        }
        try save(stay, book)
    }

    /// Marks made since `since` that have no words, in every book. A file that cannot be read is passed over.
    public func wordless(since: Date) -> [Mark] {
        var found: [Mark] = []
        for book in books() {
            guard let kept = try? load(book) else { continue }
            found += kept.marks.filter { $0.textFrom == .none && $0.binned == nil && $0.made >= since }
        }
        return found.sorted { $0.made < $1.made }
    }

    /// How many marks a book has, read without the store: for the library, which keeps a removed book only when it has some.
    static func count(_ book: UUID, in root: URL) -> Int {
        let url = root.appending(path: "Marks").appending(path: "\(book.uuidString).json")
        // One that cannot be read now may have some.
        guard let data = try? Data(contentsOf: url) else { return FileManager.default.fileExists(atPath: url.path) ? 1 : 0 }
        return (try? JSONDecoder().decode(Kept.self, from: data))?.marks.count { $0.binned == nil } ?? 0
    }

    func allBooks() -> [UUID] { books() }

    private func books() -> [UUID] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).compactMap { UUID(uuidString: String($0.dropLast(5))) }
    }

    /// Takes every mark of a book away, for good: only for the sample, whose marks were practice.
    public func forget(_ book: UUID) throws {
        if lastPress?.book == book { lastPress = nil }
        guard FileManager.default.fileExists(atPath: file(book).path) else { return }
        try FileManager.default.removeItem(at: file(book))
    }

    private func file(_ book: UUID) -> URL { folder.appending(path: "\(book.uuidString).json") }

    private func load(_ book: UUID) throws -> Kept {
        guard FileManager.default.fileExists(atPath: file(book).path) else { return Kept() }
        guard let data = try? Data(contentsOf: file(book)), let kept = try? JSONDecoder().decode(Kept.self, from: data) else { throw MarkError.unreadable }
        return kept
    }

    private func save(_ kept: Kept, _ book: UUID) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(kept).write(to: file(book), options: .atomic)
    }
}

/// One book's marks as its page shows them, newest made first: the new ones on top, then the kept ones under their chapters,
/// the chapter with the newest mark first.
/// A book's marks page: one list, newest first, kept or new alike, so looking at a mark never moves it.
public struct BookMarksPage: Sendable {
    public let marks: [Mark]
    /// How many have not been looked at yet: played or trimmed.
    public let new: Int

    public init(_ marks: [Mark], chapters: [Chapter]) {
        self.marks = marks.sorted { $0.made > $1.made }
        new = marks.filter { !$0.reviewed }.count
    }
}

/// Whether a press makes a mark. Away from the app (the lock screen, headphones, Siri, the Action Button, the car)
/// a press while the book is paused is a slip, so it marks nothing.
public enum MarkPress {
    public static func allowed(inApp: Bool, playing: Bool) -> Bool { inApp || playing }
}

/// When each book's file in a folder was last written.
func fileStamps(in folder: URL) -> [UUID: Date] {
    var stamps: [UUID: Date] = [:]
    for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
        guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { continue }
        stamps[id] = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }
    return stamps
}
