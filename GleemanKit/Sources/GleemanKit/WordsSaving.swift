import Foundation

/// When a book's heard words, held in memory while they are made, are written to its folder. The whole file is written each
/// time, so not after every piece: now and then while the making goes on or follows the listening, and always when it ends or
/// pauses, when the book is paused or another opened, and when the app goes to the background. The pieces made and their words
/// are in the one file, so a write lost to the app being stopped only means those pieces are made again.
public enum WordsSaving {
    /// The least time between two writes of a book's words while they are being made: 2 minutes, and longer for a longer file, so that
    /// no more than about 70 MB is written in an hour. A word takes about 64 bytes.
    public static func gap(words: Int) -> Double { min(900, max(120, Double(words) * 64 / 20_000)) }

    /// How long to wait before writing words that changed now: 0 to write at once, else the seconds until the gap is up.
    /// `lastWrite` is nil for a book not written since the app started. `force` (ending, pausing, a book change, the background) writes at once.
    public static func wait(lastWrite: Date?, now: Date, force: Bool, words: Int) -> Double {
        guard !force, let lastWrite else { return 0 }
        return max(0, gap(words: words) - now.timeIntervalSince(lastWrite))
    }
}
