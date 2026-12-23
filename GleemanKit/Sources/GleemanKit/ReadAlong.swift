import Foundation

/// The file a book's words come from, kept in the book's folder.
public struct BookTextFile: Codable, Equatable, Sendable {
    public var name: String
    public var added: Date
    /// What the file was called where the listener chose it: "Walden.epub".
    public var from: String?
    /// True when the words were made from the audio, not read from the book's own text.
    public var made: Bool
    /// True when the audiobook was heard to leave out parts of this text.
    public var shorter: Bool?

    public init(name: String, added: Date = .now, made: Bool = false, from: String? = nil, shorter: Bool? = nil) {
        self.shorter = shorter
        self.name = name
        self.from = from
        self.added = added
        self.made = made
    }
}

/// Keeps each book's map between its voice and its text, in the book's folder, a chapter at a time.
public actor ReadAlongStore {
    private struct Kept: Codable {
        var map = TextMap()
        var done: Set<Int> = []
        /// 2 since every matched word has its own moment. An older map is too coarse to show the spoken word, so it is made again.
        var version: Int? = ReadAlongStore.version
        /// Where the chapters that `done` counts begin, noted when the book got others.
        var numbered: [Double]?
    }

    static let version = 2

    private let folder: @Sendable (UUID) -> URL
    private var open: [UUID: Kept] = [:]

    public init(folder: @escaping @Sendable (UUID) -> URL) { self.folder = folder }

    static let fileName = "read-along.json"
    private func file(_ book: UUID) -> URL { folder(book).appending(path: Self.fileName) }

    /// Reads a book's file again when it is next asked for: its chapters may have changed since.
    public func reread(_ book: UUID) { open[book] = nil }

    /// The book has other chapters now: those done are noted by their new numbers. False when it is to be tried again.
    static func move(in folder: URL, from old: [Chapter], to new: [Chapter], duration: Double) -> Bool {
        let file = folder.appending(path: fileName), starts = new.map(\.start)
        guard FileManager.default.fileExists(atPath: file.path) else { return true }
        guard let data = try? Data(contentsOf: file) else { return false }
        guard var kept = try? JSONDecoder().decode(Kept.self, from: data), kept.numbered != starts else { return true }
        kept.done = ChapterNumbers.moved(kept.done, from: ChapterNumbers.chapters(kept.numbered, else: old), to: new, duration: duration)
        kept.numbered = starts
        if (try? JSONEncoder().encode(kept).write(to: file, options: .atomic)) != nil { return true }
        // No room for it: lined up anew is better than chapters of the new numbers added to the old.
        return (try? FileManager.default.removeItem(at: file)) != nil
    }

    private func kept(_ book: UUID) -> Kept? {
        if let known = open[book] { return known }
        guard let data = try? Data(contentsOf: file(book)), let read = try? JSONDecoder().decode(Kept.self, from: data), read.version == Self.version else { return nil }
        open[book] = read
        return read
    }

    /// The map so far. Nil for a book with nothing lined up.
    public func map(_ book: UUID) -> TextMap? { kept(book)?.map }

    /// The chapters that have been lined up, whether or not anything of them was found in the text.
    public func chaptersDone(_ book: UUID) -> Set<Int> { kept(book)?.done ?? [] }

    /// Adds a chapter's map to the book's, and saves it.
    public func keep(_ map: TextMap, chapter: Int, of book: UUID) throws {
        var all = kept(book) ?? Kept()
        all.map = all.map.merged(with: map)
        all.done.insert(chapter)
        try FileManager.default.createDirectory(at: folder(book), withIntermediateDirectories: true)
        try JSONEncoder().encode(all).write(to: file(book), options: .atomic)
        open[book] = all
    }

    public func forget(_ book: UUID) throws {
        open[book] = nil
        if FileManager.default.fileExists(atPath: file(book).path) { try FileManager.default.removeItem(at: file(book)) }
    }
}

/// In what order a book is lined up with its text, and in what pieces.
public enum ReadAlongOrder {
    /// The chapter to do next: the one being played, then those after it, then those before, nearest first.
    public static func next(chapters: Int, done: Set<Int>, playing: Int) -> Int? {
        (Array(max(0, playing)..<max(playing, chapters)) + (0..<max(0, min(playing, chapters))).reversed()).first { !done.contains($0) }
    }

    /// A chapter, in pieces short enough to be written out one at a time.
    /// How many seconds to wait for a piece to be heard before taking the listening to have stalled.
    /// `pace` is how many seconds of a book this phone was last seen to hear in a second.
    public static func patience(piece seconds: Double, pace: Double?) -> Double {
        guard let pace, pace > 0 else { return 90 }
        return min(180, max(20, seconds / pace * 5))
    }

    public static func pieces(of chapter: ClosedRange<Double>, length: Double = 300) -> [ClosedRange<Double>] {
        var pieces: [ClosedRange<Double>] = [], from = chapter.lowerBound
        while from < chapter.upperBound {
            let to = min(chapter.upperBound, from + length)
            // Longer than any book, or so far on that a step no longer counts: an end that is never reached.
            guard to > from, pieces.count < 200_000 else { break }
            pieces.append(from...to)
            from = to
        }
        return pieces
    }
}

extension BookText {
    /// The sentences spoken inside marks, each mark given as the seconds it runs from and to.
    public func sentences(markedBy marks: [ClosedRange<Double>], map: TextMap) -> Set<Int> {
        var found = Set<Int>()
        for mark in marks {
            guard let words = map.words(between: mark), let first = sentence(atWord: words.lowerBound), let last = sentence(atWord: words.upperBound) else { continue }
            found.formUnion(first...last)
        }
        return found
    }
}
