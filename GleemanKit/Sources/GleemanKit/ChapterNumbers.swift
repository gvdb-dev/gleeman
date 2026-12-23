import Foundation

/// Keeps what is known of a book by the number of its chapters right when its chapters change: which have their words made, and which
/// are lined up with its text. Without this a finished book would be heard all over again, or a part of it passed over.
enum ChapterNumbers {
    /// `folder` is the book's. Files that are not there, or cannot be read, are left.
    static func move(in folder: URL, from old: [Chapter], to new: [Chapter], duration: Double) {
        guard duration > 0, old.map(\.start) != new.map(\.start) else { return }
        let words = folder.appending(path: HeardWords.fileName)
        if let heard = HeardWords.read(words), let moved = HeardWords.joined([(heard, old, duration)], chapters: new, duration: duration) { try? moved.write(to: words) }
        ReadAlongStore.move(in: folder, from: old, to: new, duration: duration)
    }

    /// The new chapters that lie wholly inside those of the old ones that were done.
    static func moved(_ done: Set<Int>, from old: [Chapter], to new: [Chapter], duration: Double) -> Set<Int> {
        let ranges = WordsOrder.chapterRanges(chapters: old, duration: duration)
        let whole = WordsOrder.merged(done.filter(ranges.indices.contains).map { ranges[$0] })
        return Set(WordsOrder.chapterRanges(chapters: new, duration: duration).enumerated().filter { _, range in
            whole.contains { $0.lowerBound <= range.lowerBound + WordsOrder.slack && $0.upperBound >= range.upperBound - WordsOrder.slack }
        }.map(\.offset))
    }
}
