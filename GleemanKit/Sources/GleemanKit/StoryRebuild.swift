import Foundation

/// When a book's story is made again. While its words are being made, a piece at a time, it is made again for new words in
/// what was listened to (2,000 of them, or a chapter heard to its end), and at most every 10 minutes. When the making ends or
/// pauses, it is made again for any new words at all, so the charger's work on the rest of the book is in the story too.
public enum StoryRebuild {
    /// Why the story is asked for.
    public enum Ask: Sendable, Comparable {
        /// A piece of words was made, and more are coming.
        case piece
        /// The making ended or paused, or the words came whole from a Mac.
        case ended
    }

    /// How many more heard words, in what was listened to, make a story worth making again.
    public static let newWords = 2000
    /// While words are being made, the story is made at most this often.
    public static let gap = 600.0

    /// Whether to make the story again. `newListened` and `doneListened` count only inside what was listened to;
    /// `newAll` and `doneAny` count everywhere. `sinceLast` is nil when it has not been made since the app started.
    /// `fewer` is fewer words than it was made from (they were taken away and are being made again); `older` a story made the old way.
    public static func due(_ ask: Ask, sinceLast: Double?, newListened: Int, doneListened: Bool, newAll: Int, doneAny: Bool, fewer: Bool, older: Bool) -> Bool {
        switch ask {
        case .ended:
            return older || fewer || newAll > 0 || doneAny
        case .piece:
            guard older || fewer || newListened >= newWords || doneListened else { return false }
            return sinceLast.map { $0 >= gap } ?? true
        }
    }

    /// How many words start outside `madeOver`, and inside `inside` when it is given. Both are merged and sorted, or are made so here.
    /// With no `madeOver` (a story from before it was kept) it is the words beyond `madeFrom`.
    public static func newWords(_ words: [TimedWord], madeOver: [ClosedRange<Double>]?, madeFrom: Int, inside: [ClosedRange<Double>]? = nil) -> Int {
        guard let madeOver else { return max(0, words.count - madeFrom) }
        let old = WordsOrder.merged(madeOver), within = inside.map { WordsOrder.merged($0) }
        return words.reduce(0) { count, word in
            guard !contains(old, word.start) else { return count }
            if let within, !contains(within, word.start) { return count }
            return count + 1
        }
    }

    /// The chapters newly heard to their end that overlap `inside`, or any of them when it is nil.
    public static func chapterDone(_ newlyDone: Set<Int>, chapters: [Chapter], duration: Double, inside: [ClosedRange<Double>]?) -> Bool {
        let ranges = WordsOrder.chapterRanges(chapters: chapters, duration: duration)
        return newlyDone.contains { index in
            guard ranges.indices.contains(index) else { return false }
            guard let inside else { return true }
            let chapter = ranges[index]
            return inside.contains { $0.lowerBound < chapter.upperBound && chapter.lowerBound < $0.upperBound }
        }
    }

    /// Whether a sorted, merged list of stretches holds `time`, by halving.
    static func contains(_ stretches: [ClosedRange<Double>], _ time: Double) -> Bool {
        var low = 0, high = stretches.count - 1
        while low <= high {
            let mid = (low + high) / 2
            if stretches[mid].upperBound < time { low = mid + 1 } else if stretches[mid].lowerBound > time { high = mid - 1 } else { return true }
        }
        return false
    }
}
