import ActivityKit

/// What the lock screen panel shows for the book being played.
struct PlayingAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var isPlaying: Bool
        var chapter: String
        /// True for a moment after a mark is made.
        var marked = false
        /// The book, when it is not the one the panel was made for: the next one can start with the phone locked, where no new panel can be made.
        var title: String?
    }
    var title: String
}
