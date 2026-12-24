import Foundation

/// Play, pressed while no book can play yet: it waits for the book it was meant for, and for no other.
public struct PlayWish: Sendable {
    /// Pressed for a book, or with none open (the car or headphones, as the app starts): then for the next that opens, if that is soon.
    private var wish: (book: UUID?, until: Date)?
    static let soon = 15.0

    public init() {}

    public mutating func ask(_ book: UUID?, now: Date) { wish = (book, book == nil ? now + Self.soon : .distantFuture) }

    /// Another book is chosen: one that waits to play does not.
    public mutating func chosen(_ book: UUID) { if let meant = wish?.book, meant != book { wish = nil } }

    /// This book begins to open. From here a press waits however long that takes.
    public mutating func begins(_ book: UUID, now: Date) {
        chosen(book)
        if let wish { self.wish = wish.until > now ? (book, .distantFuture) : nil }
    }

    /// Whether this book, open now, is to play. Asked once.
    public mutating func taken(_ book: UUID) -> Bool {
        guard wish?.book == book else { return false }
        wish = nil
        return true
    }

    /// This book is let go of. A press for another stands.
    public mutating func letGo(_ book: UUID) { if wish?.book == book { clear() } }

    /// It was paused, or let go of.
    public mutating func clear() { wish = nil }
}
