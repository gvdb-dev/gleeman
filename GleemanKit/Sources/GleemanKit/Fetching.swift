import Foundation

/// What is fetched to this phone by itself, from a Mac or a server.
public enum KeepAhead: String, Codable, CaseIterable, Sendable {
    /// A book is fetched when it is started.
    case started
    /// And the book after the one being listened to, in a series.
    case next
    /// Every book that is not finished.
    case every

    public var name: String {
        switch self {
        case .started: "Books I start"
        case .next: "And the next in a series"
        case .every: "Every book"
        }
    }
}

/// Words and rules for fetching books to this phone ahead of listening.
public enum Fetching {
    public struct Line: Equatable, Sendable {
        public var title: String
        public var detail: String
        public init(title: String, detail: String) { self.title = title; self.detail = detail }
    }

    /// How many books are fetched at the same time.
    public static let atOnce = 2
    /// Room that is always left free on the phone.
    public static let spare: Int64 = 500_000_000

    /// "402 MB", "1.1 GB".
    public static func size(_ bytes: Int64) -> String {
        bytes < 999_500_000 ? "\(max(1, Int((Double(bytes) / 1_000_000).rounded()))) MB" : String(format: "%.1f GB", Double(bytes) / 1_000_000_000)
    }

    /// Under the title of a book that is not on this phone: "On your Mac · 402 MB".
    public static func whereabouts(place: String, size: Int64?) -> String {
        [place, size.map(Fetching.size)].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    /// Under the title of a book that is arriving: "Fetching · 40% of 412 MB".
    public static func progress(fraction: Double?, size: Int64?) -> String {
        let amount = [fraction.map { "\(Int(($0 * 100).rounded()))%" }, size.map(Fetching.size)].compactMap { $0 }.joined(separator: " of ")
        return amount.isEmpty ? "Fetching" : "Fetching \u{00B7} \(amount)"
    }

    public static func waiting(size: Int64?) -> String { whereabouts(place: "Waiting", size: size) }

    /// The line at the top of the library while books are fetched. `held` says why nothing is moving, when nothing is.
    /// `from` is where the books are when they are all in one place, as said under a title: "On your Mac", "In Audiobooks".
    public static func line(total: Int, done: Int, bytesLeft: Int64?, held: String?, from: String? = nil) -> Line {
        // When nothing moves, what is said is what is still to come: the ones already here are not "to fetch".
        let count = held == nil ? total : max(1, total - done)
        var books = count == 1 ? "1 book" : "\(count) books"
        if let from, let space = from.firstIndex(of: " ") { books += " from" + from[space...] }
        if let held { return Line(title: "\(books) to fetch", detail: held) }
        let left = bytesLeft.flatMap { $0 > 0 ? "\(size($0)) to go" : nil }
        return Line(title: "Fetching \(books)", detail: ["\(min(total, done + 1)) of \(total)", left].compactMap { $0 }.joined(separator: " \u{00B7} "))
    }

    /// The books to start on now, in the order they were asked for.
    public static func next(queue: [UUID], running: Set<UUID>) -> [UUID] {
        Array(queue.filter { !running.contains($0) }.prefix(max(0, atOnce - running.count)))
    }

    public static func hasRoom(needed: Int64, free: Int64) -> Bool { needed <= 0 || needed + spare <= free }
}

extension Keeping {
    /// The books of one Mac or server that should be fetched without being asked for, in order.
    /// A book the listener unticked is left alone, and so is a finished one.
    public static func ahead(_ policy: KeepAhead, from place: UUID, books: [Book], started: Set<UUID>) -> [UUID] {
        let theirs = books.filter { $0.link?.folder == place }
        func wanted(_ book: Book) -> Bool { book.link?.folder == place && book.keep != false && !book.finished }
        switch policy {
        case .started: return []
        case .every: return theirs.filter(wanted).map(\.id)
        case .next:
            var ids: [UUID] = []
            let all = allSeries(books)
            for book in theirs where started.contains(book.id) {
                guard let series = all[seriesKey(book.series ?? "")], let index = series.firstIndex(where: { $0.id == book.id }) else { continue }
                if let following = series[(index + 1)...].first(where: { !$0.finished }), wanted(following), !started.contains(following.id), !ids.contains(following.id) { ids.append(following.id) }
            }
            return ids
        }
    }

    /// The books of the series a book belongs to, for keeping them all. Empty for a book in no series.
    public static func series(of book: Book, in books: [Book]) -> [Book] { GleemanKit.series(of: book, in: books)?.books ?? [] }
}
