import Foundation

/// A book no longer here whose marks or map were kept, with all that is needed to open them without the audio.
public struct RemovedBook: Codable, Equatable, Identifiable, Sendable {
    static let fileName = "removed.json"

    /// The book as it was.
    public var book: Book
    public var removed: Date
    /// How far the listener was.
    public var place: Double
    /// It had something on its map.
    public var hasMap: Bool
    /// It had no marks and nothing on its map: what was heard is kept for when it comes back, and it is not listed.
    var quiet: Bool?
    /// What its files really are, for a book that came from a folder or a server.
    var prints: [String]?
    /// Of this file.
    var version: Int? = 1
    /// How many marks it has now. Counted when it is read.
    public var marks = 0
    public var id: UUID { book.id }

    private enum CodingKeys: String, CodingKey { case book, removed, place, hasMap, quiet, prints, version }

    init(book: Book, removed: Date, place: Double, hasMap: Bool, quiet: Bool? = nil, prints: [String]? = nil) {
        self.quiet = quiet
        self.prints = prints
        self.book = book
        self.removed = removed
        self.place = place
        self.hasMap = hasMap
    }

    /// Whether these are its very files, in order.
    func isOf(_ prints: [String]) -> Bool { prints == book.files.map(\.fingerprint) || prints == self.prints || isListing(prints) }

    /// A server's book of many files is listed with the first only, until it is fetched.
    func isListing(_ now: [String]) -> Bool {
        let before = book.files.map(\.fingerprint)
        return now.count == 1 && before.count > 1 && now[0].hasPrefix("shelf:") && before[0] == now[0] && before.dropFirst().allSatisfy { $0.hasPrefix(now[0] + "/") }
    }

    /// "Book map · 14 marks · finished 2 Nov", or "3 marks · up to Chapter 6".
    /// With book maps off, `maps` is false and the map is not told of.
    public func words(maps: Bool = true, now: Date = .now, calendar: Calendar = .current, locale: Locale = .current) -> String {
        var out = hasMap && maps ? ["Book map"] : []
        if marks > 0 { out.append(marks == 1 ? "1 mark" : "\(marks) marks") }
        if let reached = reached(now, calendar, locale) { out.append(reached) }
        return out.joined(separator: " \u{00B7} ")
    }

    /// "finished 2 Nov", or "up to Chapter 6". Nil for one never begun.
    private func reached(_ now: Date, _ calendar: Calendar, _ locale: Locale) -> String? {
        if book.finished { return book.finishedAt.map { "finished " + Self.day($0, now, calendar, locale) } ?? "finished" }
        guard place > 0 else { return nil }
        return "up to " + (book.chapters.count > 1 ? book.chapters[chapterIndex(at: place, in: book.chapters)].title : clockWords(place))
    }

    private static func day(_ day: Date, _ now: Date, _ calendar: Calendar, _ locale: Locale) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).day().month(.abbreviated)
        return day.formatted(calendar.component(.year, from: day) == calendar.component(.year, from: now) ? style : style.year())
    }

    /// On its own page: "Finished 2 Nov · removed 4 Dec".
    public func when(now: Date = .now, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let all = [reached(now, calendar, locale), "removed " + Self.day(removed, now, calendar, locale)].compactMap(\.self).joined(separator: " \u{00B7} ")
        return all.prefix(1).uppercased() + all.dropFirst()
    }

    /// What goes when it is forgotten. It names only what there is. `inCloud` is how many of its marks stay in iCloud.
    public func lost(notes: Bool, inCloud: Int = 0) -> String {
        let all = [hasMap ? "its book map" : nil, notes ? "your notes" : nil, marks == 0 ? nil : marks == 1 ? "1 mark" : "\(marks) marks", "your place", "its listening log"]
        let words = MapGoing.list(all) ?? ""
        return words.prefix(1).uppercased() + words.dropFirst() + " are deleted from this iPhone. This cannot be undone."
            + (inCloud == 0 ? "" : " Marks already in iCloud stay there, and come back if you add the book again.")
    }
}

/// Keeping what a removed book leaves behind, in `Maps/<book id>/`, beside the listener's edits. In the iPhone's backup.
enum RemovedKeep {
    /// As they are in the book's folder. The words of a long book are most of it, so they are kept small.
    static let small = [HeardWords.fileName, Story.fileName], plain = [Listened.fileName, MapPlaces.fileName, MapPlaces.seenName, "cover.jpg"]

    /// Keeps a book that has marks or a map, and of one with neither only what was heard. Nothing of the sample.
    /// `from` is its folder and `to` where its map is. What says what was heard and that it was here is written first, and it throws
    /// when that cannot be: the book must stay then. False when there was no room for its words and its people (`pack`).
    static func keep(_ book: Book, from: URL, to: URL, place: Double, marks: Int, now: Date = .now) throws -> Bool {
        let files = FileManager.default
        guard book.sample != true else { return true }
        var listened = Listened.read(from.appending(path: Listened.fileName)) ?? Listened()
        listened.firstOpen(at: place)
        let door = MapDoor(book, folder: from, map: to.appending(path: CastEdits.fileName)), heard = Heard(stretches: listened.upTo(place), place: place)
        let edits = door.edits(listened: listened, place: place), out = Set(edits.hidden.joined())
        // The phone's own people need not be made as heard only to see that there are some.
        func story() -> Story? { door.isMade ? door.story(listened: listened, place: place, words: nil) : Story.read(from.appending(path: Story.fileName)) }
        let people = castState(showCast: book.showCast, kind: door.kind) == .shown
            && story()?.people.contains { p in p.spellings.keys.allSatisfy { !out.contains($0) } && p.mentions.contains(where: heard.has) } == true
        let map = people || holds(edits), listed = map || marks > 0 || !edits.isEmpty
        guard listed || place > 0 else { return true }
        // With nothing to list, it does not write over what was kept of other files.
        if !listed, let old = read(to), !old.isOf(book.files.map(\.fingerprint)) { return true }
        let prints = door.prints
        try files.createDirectory(at: to, withIntermediateDirectories: true)
        // What was kept of it an earlier time may be of other files: nothing of that stays.
        clear(to)
        try listened.write(to: to.appending(path: Listened.fileName))
        let record = RemovedBook(book: book, removed: now, place: place, hasMap: map, quiet: listed ? nil : true, prints: prints == book.files.map(\.fingerprint) ? nil : prints)
        try JSONEncoder().encode(record).write(to: to.appending(path: RemovedBook.fileName), options: .atomic)
        return listed ? pack(from: from, to: to) : true
    }

    /// The places and things kept by hand, here or in another part, those a line was given to, and ideas: on the map whatever the app finds.
    static func holds(_ edits: CastEdits) -> Bool { !edits.kept.isEmpty || !edits.ideas.isEmpty || !edits.known.isEmpty || edits.lines.contains { $0.to != nil } }

    /// The rest of what it needs to be opened, which takes room. What is there already stays. False when some of it could not be kept.
    static func pack(from: URL, to: URL) -> Bool {
        let files = FileManager.default
        var all = true
        for name in plain where files.fileExists(atPath: from.appending(path: name).path) && !files.fileExists(atPath: to.appending(path: name).path) {
            do { try files.copyItem(at: from.appending(path: name), to: to.appending(path: name)) } catch { all = false }
        }
        for name in small where files.fileExists(atPath: from.appending(path: name).path) && !files.fileExists(atPath: to.appending(path: name + packed).path) {
            do { try (Data(contentsOf: from.appending(path: name)) as NSData).compressed(using: .lzfse).write(to: to.appending(path: name + packed), options: .atomic) } catch { all = false }
        }
        return all
    }

    static let packed = ".lz"

    /// Takes away what was kept for a removed book, once it is back. Its marks and the listener's edits are not among it.
    static func clear(_ folder: URL) {
        for name in [RemovedBook.fileName] + plain + small.map({ $0 + packed }) { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
    }

    static func read(_ folder: URL) -> RemovedBook? {
        (try? Data(contentsOf: folder.appending(path: RemovedBook.fileName))).flatMap { try? JSONDecoder().decode(RemovedBook.self, from: $0) }
    }

    /// Puts it all back in the folder of the same book, added again: what was heard, the words and the story. Anything the folder has
    /// already stays. The very same files only; for others it is left as it is. `clear` takes away what was kept, once the book is safely in the library.
    static func bringBack(_ book: Book, from: URL, to: URL) -> Book? {
        let files = FileManager.default
        guard let old = read(from) else { return nil }
        let prints = book.files.map(\.fingerprint), listed = old.isListing(prints)
        guard old.isOf(prints) else { return nil }
        var words = false
        do {
            try files.createDirectory(at: to, withIntermediateDirectories: true)
            for name in plain where files.fileExists(atPath: from.appending(path: name).path) && !files.fileExists(atPath: to.appending(path: name).path) {
                try files.copyItem(at: from.appending(path: name), to: to.appending(path: name))
            }
            for name in small where !files.fileExists(atPath: to.appending(path: name).path) {
                if let data = unpacked(from.appending(path: name)) {
                    try data.write(to: to.appending(path: name), options: .atomic)
                    words = words || name == HeardWords.fileName
                }
            }
        } catch { return nil }
        var new = book
        if listed { new.files = old.book.files }
        // Its own text is not kept, so it is read along by the words heard.
        if words, new.text == nil { (new.text, new.readsAlong) = (BookTextFile(name: HeardWords.fileName, made: true), old.book.readsAlong) }
        (new.finished, new.finishedAt, new.lastPlayed) = (old.book.finished, old.book.finishedAt, old.book.lastPlayed)
        new.finishedHere = old.book.finishedHere
        (new.firstPlayed, new.finishes, new.begunAgain) = (old.book.firstPlayed, old.book.finishes, old.book.begunAgain)
        (new.speed, new.sound, new.evenVolume, new.markButton, new.showCast) = (old.book.speed, old.book.sound, old.book.evenVolume, old.book.markButton, old.book.showCast)
        new.numbers = new.numbers ?? old.book.numbers
        new.hasCover = files.fileExists(atPath: to.appending(path: "cover.jpg").path)
        // One only listed so far: its length and chapters are known from before, since it is the same file.
        if listed || new.duration == 0, old.book.duration > 0 {
            for i in new.files.indices { new.files[i].duration = old.book.files[i].duration }
            (new.title, new.author, new.narrator, new.series, new.seriesNumber, new.chapters) = (old.book.title, old.book.author, old.book.narrator, old.book.series, old.book.seriesNumber, old.book.chapters)
        }
        if words { ChapterNumbers.move(in: to, from: old.book.chapters, to: new.chapters, duration: new.duration) }
        return new
    }

    /// A file kept small, as it was.
    static func unpacked(_ url: URL) -> Data? {
        (try? Data(contentsOf: url.deletingLastPathComponent().appending(path: url.lastPathComponent + packed))).flatMap { try? ($0 as NSData).decompressed(using: .lzfse) as Data }
    }
}
