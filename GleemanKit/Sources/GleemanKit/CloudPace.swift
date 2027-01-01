import Foundation

/// From what the player does: when the place is said, and when iCloud is read.
public struct CloudPace: Sendable {
    public enum Act: Equatable, Sendable {
        case say(UUID)
        /// Play was pressed, after this long without listening.
        case played(UUID, after: TimeInterval)
        case read
    }
    /// The player as it is now. `saved` is when the place that was there at opening was kept.
    public struct Look: Sendable {
        public var book: UUID, place: Double, isPlaying: Bool, saved: Date
        public init(book: UUID, place: Double, isPlaying: Bool, saved: Date) { (self.book, self.place, self.isPlaying, self.saved) = (book, place, isPlaying, saved) }
    }

    static let saying = 120.0, reading = 60.0
    private var last: (look: Look, at: Date)?
    private var listened = Date.distantPast, said = Date.distantPast, read = Date.distantPast

    public init() {}

    /// Asked every few seconds and whenever the player starts or stops. `isShown` is false while the app is in the background.
    public mutating func look(_ now: Look?, isShown: Bool, at time: Date) -> [Act] {
        var acts: [Act] = [], isReading = isShown && time.timeIntervalSince(read) >= Self.reading
        let before = last
        last = now.map { ($0, time) }
        if let before, before.look.book != now?.book { acts.append(.say(before.look.book)) }
        if let now {
            let isNew = before?.look.book != now.book, wasPlaying = !isNew && before?.look.isPlaying == true
            if isNew { (listened, said, isReading) = (now.saved, time, true) }
            if now.isPlaying, !wasPlaying {
                acts.append(.played(now.book, after: max(0, time.timeIntervalSince(listened))))
                isReading = true
            }
            if !isNew, let before {
                let most = time.timeIntervalSince(before.at) * 3.5 + 15, moved = now.place - before.look.place
                if wasPlaying != now.isPlaying && wasPlaying || moved < -1 || moved > (wasPlaying ? most : 1) || now.isPlaying && time.timeIntervalSince(said) >= Self.saying {
                    acts.append(.say(now.book))
                    said = time
                }
            }
            if now.isPlaying || wasPlaying { listened = time }
        }
        if isReading { acts.append(.read); read = time }
        return acts
    }
}
