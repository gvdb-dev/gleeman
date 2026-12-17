import Foundation

/// When a book's heard words, held in memory while they are made, are written to its folder. The whole file is written each
/// time, so not after every piece: at most every 2 minutes while the making goes on, and always when it ends or pauses, when
/// another book is opened, and when the app goes to the background. The pieces made and their words are in the one file, so
/// a write lost to the app being stopped only means those pieces are made again.
public enum WordsSaving {
    /// The least time between two writes of a book's words while they are being made.
    public static let gap = 120.0

    /// How long to wait before writing words that changed now: 0 to write at once, else the seconds until the gap is up.
    /// `lastWrite` is nil for a book not written since the app started. `now` (ending, pausing, a book change, the background) writes at once.
    public static func wait(lastWrite: Date?, now: Date, force: Bool) -> Double {
        guard !force, let lastWrite else { return 0 }
        return max(0, gap - now.timeIntervalSince(lastWrite))
    }
}
