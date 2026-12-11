import ActivityKit

/// What the lock screen panel shows for the book being played.
struct PlayingAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var isPlaying: Bool
        var chapter: String
        /// True for a moment after a mark is made.
        var marked = false
    }
    var title: String
}
