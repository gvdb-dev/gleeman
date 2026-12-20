import Foundation

/// The speeds the car's one button steps through.
public let carSpeeds: [Double] = [1, 1.2, 1.5, 2]

/// The next speed up, or back to the first after the last.
public func nextCarSpeed(after speed: Double) -> Double {
    carSpeeds.first { $0 > speed + 0.001 } ?? carSpeeds[0]
}

/// Whether choosing a book in the car's lists starts it. The book that is already open is only shown, playing or paused as it was.
public func carStarts(chosen: UUID, open: UUID?) -> Bool { chosen != open }

/// The books the car lists: only those on this iPhone, since a book cannot be fetched from the driver's seat.
public func carBooks(_ books: [Book], away: Set<UUID>) -> [Book] { books.filter { !away.contains($0.id) } }

/// Books started and not finished, most recently played first.
public func inProgress(_ books: [Book]) -> [Book] {
    books.filter { $0.lastPlayed != nil && !$0.finished }.sorted { $0.lastPlayed! > $1.lastPlayed! }
}

/// "Sounds · 2 min left in chapter". A book of one chapter says the time left alone.
/// The time is the listener's own, at the book's speed, as the player says it.
public func continueLine(_ book: Book, place: Double, speed: Double = 1) -> String {
    guard book.chapters.count > 1 else { return "\(lengthWords(listenersTime(book.duration - place, speed: speed))) left" }
    let index = chapterIndex(at: place, in: book.chapters)
    let end = index + 1 < book.chapters.count ? book.chapters[index + 1].start : book.duration
    return "\(book.chapters[index].title) · \(lengthWords(listenersTime(end - place, speed: speed))) left in chapter"
}

/// Seconds of book as seconds of the listener's time at this speed.
public func listenersTime(_ seconds: Double, speed: Double) -> Double { seconds / max(0.5, speed) }

/// One line of the car's chapter list.
public struct ChapterRow: Equatable, Sendable {
    public let title: String
    public let start: Double
    public let length: Double
    public let marks: Int
}

public func chapterRows(_ book: Book, marksPressedAt pressed: [Double]) -> [ChapterRow] {
    book.chapters.enumerated().map { index, chapter in
        let end = index + 1 < book.chapters.count ? book.chapters[index + 1].start : book.duration
        return ChapterRow(title: chapter.title, start: chapter.start, length: end - chapter.start, marks: pressed.filter { $0 >= chapter.start && $0 < end }.count)
    }
}

/// The second line of a library row in the car.
public func carLibraryLine(_ item: ShelfItem) -> String {
    switch item {
    case .book(let book): book.author
    case .series(let series): "\(series.books.count) books · \(series.books[0].author)"
    }
}

/// 43 min, or 2 h 41 min.
public func lengthWords(_ seconds: Double) -> String {
    let seconds = told(seconds), minutes = Int((seconds / 60).rounded())
    if minutes < 1 { return "\(Int(seconds)) s" }
    if minutes < 60 { return "\(minutes) min" }
    return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
}
