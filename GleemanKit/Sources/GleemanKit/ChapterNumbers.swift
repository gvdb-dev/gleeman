import Foundation

/// Keeps what is known of a book by the number of its chapters right when its chapters change: which have their words made, and which
/// are lined up with its text. Without this a finished book would be heard all over again, or a part of it passed over.
enum ChapterNumbers {
    /// `folder` is the book's. False when a file is there and could not be read or written just now, so it is to be tried again. Each file
    /// notes the chapters it goes by, so one that was moved already is left, however often this is asked.
    @discardableResult static func move(in folder: URL, from old: [Chapter], to new: [Chapter], duration: Double) -> Bool {
        guard duration > 0, old.map(\.start) != new.map(\.start) else { return true }
        let words = HeardWords.move(folder.appending(path: HeardWords.fileName), from: old, to: new, duration: duration)
        return ReadAlongStore.move(in: folder, from: old, to: new, duration: duration) && words
    }

    /// Whether a book has anything kept by those numbers.
    static func has(in folder: URL) -> Bool {
        [HeardWords.fileName, HeardWords.fileName + RemovedKeep.packed, ReadAlongStore.fileName].contains { FileManager.default.fileExists(atPath: folder.appending(path: $0).path) }
    }

    /// The chapters a file goes by: those it notes, else those the book had.
    static func chapters(_ noted: [Double]?, else old: [Chapter]) -> [Chapter] { noted.map { $0.map { Chapter(title: "", start: $0) } } ?? old }

    /// The new chapters that lie wholly inside those of the old ones that were done.
    static func moved(_ done: Set<Int>, from old: [Chapter], to new: [Chapter], duration: Double) -> Set<Int> {
        let ranges = WordsOrder.chapterRanges(chapters: old, duration: duration)
        let whole = WordsOrder.merged(done.filter(ranges.indices.contains).map { ranges[$0] })
        return Set(WordsOrder.chapterRanges(chapters: new, duration: duration).enumerated().filter { _, range in
            whole.contains { $0.lowerBound <= range.lowerBound + WordsOrder.slack && $0.upperBound >= range.upperBound - WordsOrder.slack }
        }.map(\.offset))
    }
}

/// Moves the numbers of books whose chapters changed, one book at a time. Beside the library, which answers meanwhile: a long book takes
/// seconds on a phone.
actor ChapterMoves {
    static let shared = ChapterMoves()
    struct Move: Sendable { var old: [Chapter], new: [Chapter] }

    /// What the library still has to be told of: the books that are right now, with the chapters they were moved from.
    func finish(_ ids: [UUID], in library: Library) async -> [UUID: Move] {
        var done: [UUID: Move] = [:]
        for id in ids {
            guard let (old, book) = await library.chapterMove(id) else { continue }
            if ChapterNumbers.move(in: library.folder(for: id), from: old, to: book.chapters, duration: book.duration) { done[id] = Move(old: old, new: book.chapters) }
        }
        return done
    }
}

extension Library {
    /// Moves the numbers of these books, those that wait for it, and notes which are done with one save. `busy` is asked before each:
    /// one taken up meanwhile is left for later.
    public func finishMoves(of ids: [UUID], busy: @Sendable (Set<UUID>) async -> Set<UUID> = { _ in [] }) async {
        var done: [UUID: ChapterMoves.Move] = [:]
        // One at a time, so a book about to be opened gets its turn among them.
        for id in ids where await busy([id]).isEmpty { done.merge(await ChapterMoves.shared.finish([id], in: self)) { $1 } }
        try? moved(done)
    }
}
