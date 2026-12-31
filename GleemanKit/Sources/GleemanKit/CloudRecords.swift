import CryptoKit
import Foundation

/// Whether something that came from another device can be used.
public enum CloudSound: Sendable {
    case sound
    /// Its date is more than a day ahead, from a clock that is wrong there or here. Kept, and looked at again later.
    case early
    /// It cannot be: never used, and never written over.
    case bad
}

enum CloudLimit {
    static let longest = 36_000_000.0, first = Date(timeIntervalSince1970: 946_684_800)

    /// iCloud may keep a date to the millisecond, and what is the same has to stay the same.
    static func kept(_ date: Date) -> Date { Date(timeIntervalSince1970: (max(date, first).timeIntervalSince1970 * 1_000).rounded() / 1_000) }

    static func sound(_ dates: [Date?], _ now: Date) -> CloudSound {
        let dates = dates.compactMap { $0 }
        guard dates.allSatisfy({ $0.timeIntervalSince1970.isFinite && $0 >= first }) else { return .bad }
        return dates.allSatisfy { $0 <= now.addingTimeInterval(86_400) } ? .sound : .early
    }
    static func isLength(_ seconds: Double) -> Bool { seconds.isFinite && seconds >= 0 && seconds <= longest }
    static func isPlace(_ seconds: Double, in length: Double) -> Bool { seconds.isFinite && seconds >= 0 && seconds <= (length > 0 ? length + 60 : longest) }
}

/// Where one device is in one book. Only that device writes it, so two never fight over one.
public struct CloudBook: Codable, Equatable, Sendable, Identifiable {
    /// "book-<device>-<the book's id there>"
    public var id: String
    public var title: String
    public var author: String
    public var narrator: String
    public var duration: Double
    /// The fingerprints of its files, in order. None when one is not known.
    public var prints: [String]
    public var seconds: Double
    public var saved: Date
    public var finished: Bool
    public var finishedAt: Date?
    /// When it left that device's library.
    public var removed: Date?
    public var app: String
    public var deviceName: String

    public static func name(device: String, book: UUID) -> String { "book-\(device)-\(book.uuidString)" }
    public var device: String { String(id.dropFirst(5).dropLast(37)) }
    public var book: UUID? { UUID(uuidString: String(id.suffix(36))) }

    /// Nil for the sample, which is nobody's book.
    public init?(_ book: Book, prints: [String], place: Place, device: String, app: String, deviceName: String) {
        guard book.sample != true else { return nil }
        id = Self.name(device: device, book: book.id)
        (title, author, narrator) = (book.title, book.author, book.narrator)
        duration = book.duration > 0 ? book.duration : book.link?.seconds ?? 0
        self.prints = prints.contains(where: MapDoor.standsIn) ? [] : prints
        (seconds, saved) = (place.seconds, CloudLimit.kept(place.saved))
        (finished, finishedAt) = (book.finished, book.finishedAt.map(CloudLimit.kept))
        (self.app, self.deviceName) = (app, deviceName)
    }

    public init(id: String, title: String, author: String, narrator: String, duration: Double, prints: [String], seconds: Double, saved: Date, finished: Bool,
                finishedAt: Date?, removed: Date?, app: String, deviceName: String) {
        (self.id, self.title, self.author, self.narrator, self.duration, self.prints) = (id, title, author, narrator, duration, prints)
        (self.seconds, self.saved, self.finished) = (seconds, CloudLimit.kept(saved), finished)
        (self.finishedAt, self.removed) = (finishedAt.map(CloudLimit.kept), removed.map(CloudLimit.kept))
        (self.app, self.deviceName) = (app, deviceName)
    }

    /// Asked of everything another device wrote, before it is used.
    public func soundness(_ now: Date) -> CloudSound {
        guard id.hasPrefix("book-"), id.utf8.count <= 200, book != nil, CloudLimit.isLength(duration), CloudLimit.isPlace(seconds, in: duration),
              [title, author, narrator, app, deviceName].allSatisfy({ $0.utf16.count <= 2_000 }), prints.count <= 5_000, prints.allSatisfy({ $0.utf8.count <= 200 }) else { return .bad }
        return CloudLimit.sound([saved, finishedAt, removed], now)
    }
}

/// One mark, written by every device that has its book.
public struct CloudMark: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    /// The book record whose clock its times are in, and how long that book was then.
    public var home: String
    public var homeLength: Double
    public var start: Double
    public var end: Double
    public var pressed: Double
    public var trimmed: Bool
    public var text: String
    public var textFrom: TextSource
    public var note: String
    public var made: Date
    public var changed: Date
    public var reviewed: Bool
    public var binned: Date?
    /// When it was emptied from the bin. It stays as a record without words, so that one that is missing never means "take it away".
    public var emptied: Date?

    public init(_ mark: Mark, home: String, homeLength: Double) {
        id = mark.id
        (self.home, self.homeLength) = (home, homeLength)
        (start, end, pressed, trimmed) = (mark.start, mark.end, mark.pressed, mark.trimmed == true)
        (text, textFrom, note) = (mark.text, mark.textFrom, mark.note)
        (made, changed) = (CloudLimit.kept(mark.made), CloudLimit.kept(mark.changed))
        (reviewed, binned) = (mark.reviewed, mark.binned.map(CloudLimit.kept))
    }

    /// One that is gone for good, from what is remembered of it.
    public init(gone id: UUID, was base: CloudBase, at: Date) {
        self.id = id
        (home, homeLength) = (base.home, base.homeLength)
        (start, end, pressed, trimmed, text, textFrom, note, reviewed) = (0, 0, 0, false, "", .none, "", true)
        let at = CloudLimit.kept(at), binned = base.binned ?? at
        (made, changed, self.binned, emptied) = (binned, binned, binned, at)
    }

    public init(id: UUID, home: String, homeLength: Double, start: Double, end: Double, pressed: Double, trimmed: Bool, text: String, textFrom: TextSource, note: String,
                made: Date, changed: Date, reviewed: Bool, binned: Date?, emptied: Date?) {
        (self.id, self.home, self.homeLength, self.start, self.end, self.pressed, self.trimmed) = (id, home, homeLength, start, end, pressed, trimmed)
        (self.text, self.textFrom, self.note, self.reviewed) = (text, textFrom, note, reviewed)
        (self.made, self.changed) = (CloudLimit.kept(made), CloudLimit.kept(changed))
        (self.binned, self.emptied) = (binned.map(CloudLimit.kept), emptied.map(CloudLimit.kept))
    }

    /// `here` is the mark as it is now, whose other fields stay.
    public func mark(in book: UUID, over here: Mark? = nil) -> Mark {
        var mark = here ?? Mark(id: id, book: book, start: start, end: end, pressed: pressed, text: text, textFrom: textFrom, note: note, made: made, changed: changed, reviewed: reviewed, binned: binned)
        (mark.start, mark.end, mark.pressed, mark.text, mark.textFrom, mark.note) = (start, end, pressed, text, textFrom, note)
        (mark.made, mark.changed, mark.reviewed, mark.binned) = (made, changed, reviewed, binned)
        if trimmed != (mark.trimmed == true) { mark.trimmed = trimmed }
        return mark
    }

    /// Asked of everything that comes from iCloud, and of what goes there: the others would leave it.
    public func soundness(_ now: Date) -> CloudSound {
        guard CloudLimit.isLength(homeLength), home.utf8.count <= 200, [start, end, pressed].allSatisfy({ CloudLimit.isPlace($0, in: homeLength) }), end >= start,
              // The app looks for its words in all of the sound between these.
              max(end, pressed) - min(start, pressed) <= Mark.longest,
              text.utf16.count <= 100_000, note.utf16.count <= 200_000, emptied == nil || binned != nil else { return .bad }
        return CloudLimit.sound([made, changed, binned, emptied], now)
    }
}

/// What is remembered of a mark as it last was in both places: enough to see which part of it moved since. No words are kept twice.
public struct CloudBase: Codable, Equatable, Sendable {
    /// The stretch and its words, the note, and all of it, each as a short digest.
    public var passage: String
    public var note: String
    public var whole: String
    public var home: String
    public var homeLength: Double
    public var binned: Date?
    public var isGone: Bool

    public init(_ mark: CloudMark) {
        func short(_ parts: [String]) -> String {
            var hash = SHA256()
            for part in parts { hash.update(data: Data("\(part.utf8.count):".utf8)); hash.update(data: Data(part.utf8)) }
            return Data(hash.finalize().prefix(8)).base64EncodedString()
        }
        func ms(_ date: Date?) -> String { date.map { String(($0.timeIntervalSince1970 * 1_000).rounded()) } ?? "" }
        passage = short([String(mark.start), String(mark.end), String(mark.pressed), String(mark.trimmed), mark.text, mark.textFrom.rawValue])
        note = short([mark.note])
        whole = short([passage, note, mark.home, String(mark.homeLength), ms(mark.made), ms(mark.changed), String(mark.reviewed), ms(mark.binned), ms(mark.emptied)])
        (home, homeLength, binned, isGone) = (mark.home, mark.homeLength, mark.binned, mark.emptied != nil)
    }
}
