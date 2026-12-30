import Foundation

/// When another device's place is offered, and when not again.
public struct CloudOffers: Codable, Equatable, Sendable {
    struct Known: Codable, Equatable, Sendable {
        /// When the place here was saved, the last time iCloud was read and nothing was offered. Playing on since then does not make it later
        /// than a place that was there all along.
        var held: Date?
        /// The newest place there that was looked at and is no news any more.
        var seen: Date?
        /// Stay here was pressed.
        var stays = false
    }
    var books: [UUID: Known] = [:]

    public init() {}

    /// iCloud was read. Gives the place to offer, if any. `lastRead` is when it was read before this, for a book not looked at until now.
    public mutating func read(_ book: UUID, mine: Place, theirs: [CloudBook], lastRead: Date? = nil) -> RemotePlace? {
        var known = books[book] ?? Known()
        guard !known.stays else { return nil }
        let newest = theirs.max { $0.saved < $1.saved }
        let held = known.held ?? min(mine.saved, lastRead ?? mine.saved)
        if let newest, !newest.finished, let offer = Step.offer(mine: mine.seconds, saved: held, theirs: Self.place(newest), declined: known.seen) {
            // Until it is answered or passed, however long is played with the question on the screen.
            known.held = held
            books[book] = known
            return offer
        }
        known.held = mine.saved
        if let newest { known.seen = max(newest.saved, known.seen ?? newest.saved) }
        books[book] = known
        return nil
    }

    /// There is no place here, and there is one elsewhere. Whatever is played from now on is not later than that one.
    mutating func notBegun(_ book: UUID) { if books[book] == nil { books[book] = Known(held: .distantPast) } }

    public mutating func answered(_ book: UUID, _ place: RemotePlace, stay: Bool, now: Date) {
        books[book] = Known(held: now, seen: place.at, stays: stay)
    }

    /// Play was pressed after this long a rest. Half an hour ends Stay here.
    public mutating func played(_ book: UUID, after rest: TimeInterval) {
        if rest >= 1_800 { books[book]?.stays = false }
    }

    /// For a book never begun here: the newest place there is.
    public static func start(_ theirs: [CloudBook]) -> RemotePlace? {
        theirs.max { $0.saved < $1.saved }.flatMap { $0.finished || $0.seconds <= 0 ? nil : place($0) }
    }

    public mutating func forget(besides books: Set<UUID>) { self.books = self.books.filter { books.contains($0.key) } }

    private static func place(_ book: CloudBook) -> RemotePlace { RemotePlace(seconds: book.seconds, at: book.saved, finished: false, device: book.deviceName) }
}
