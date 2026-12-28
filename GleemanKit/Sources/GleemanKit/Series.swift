import Foundation

/// The series a file names, and the book's number in it, from the file's tags by their short names.
/// The plain series tag comes first, then the movement tags, then a grouping written as "Name #3".
public func seriesTags(_ tags: [String: String]) -> (name: String?, number: Double?) {
    func clean(_ key: String) -> String? {
        guard let value = tags[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
    // "nan" and "inf" are numbers to Swift, and cannot be kept in the library's file.
    func number(in text: String) -> Double? { Double(text).flatMap { abs($0) < 1e9 ? $0 : nil } }
    func number(_ key: String) -> Double? { clean(key).flatMap { number(in: $0.replacingOccurrences(of: ",", with: ".")) } }
    if let name = clean("SERIES") { return (name, number("SERIES-PART") ?? number("PART") ?? number("©mvi")) }
    if let name = clean("©mvn") { return (name, number("©mvi")) }
    if let group = clean("©grp"), let hash = group.lastIndex(of: "#"), let part = number(in: group[group.index(after: hash)...].trimmingCharacters(in: .whitespaces)) {
        let name = group[..<hash].trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return (name, part) }
    }
    return (nil, nil)
}

/// Books of one series, in reading order.
public struct Series: Equatable, Identifiable, Sendable {
    public var name: String
    public var books: [Book]
    public var id: String { seriesKey(name) }

    public init(name: String, books: [Book]) {
        self.name = name
        self.books = books
    }

    /// The book shown on top of the stack: the one being listened to, else the next not finished, else the first.
    public var top: Book {
        let open = books.filter { !$0.finished }
        if let playing = open.filter({ $0.lastPlayed != nil }).max(by: { $0.lastPlayed! < $1.lastPlayed! }) { return playing }
        return open.first ?? books[0]
    }

    /// The whole numbers missing between this book and the one after it.
    public func missing(after book: Book) -> [Int] {
        guard let index = books.firstIndex(where: { $0.id == book.id }), index + 1 < books.count,
              let here = book.seriesNumber, let there = books[index + 1].seriesNumber,
              // A number far out is a mistake, not a gap of thousands of books.
              abs(here) < 1e9, abs(there) < 1e9, there - here <= 1_000 else { return [] }
        let first = Int(here.rounded(.down)) + 1, last = Int(there.rounded(.up)) - 1
        return first <= last ? Array(first...last) : []
    }

    public var duration: Double { books.reduce(0) { $0 + $1.duration } }
}

/// One place on the library's shelf: a book on its own, or a series of two or more.
public enum ShelfItem: Equatable, Identifiable, Sendable {
    case book(Book)
    case series(Series)

    public var id: String {
        switch self {
        case .book(let book): book.id.uuidString
        case .series(let series): "series " + series.id
        }
    }
}

func seriesKey(_ name: String) -> String {
    name.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

private func inOrder(_ books: [Book]) -> [Book] {
    books.sorted { a, b in
        switch (a.seriesNumber, b.seriesNumber) {
        case let (x?, y?) where x != y: x < y
        case (_?, nil): true
        case (nil, _?): false
        default: a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }
}

/// The books as the library shows them: in the order given, with a series standing where its first book stood.
public func shelf(_ books: [Book]) -> [ShelfItem] {
    var groups: [String: [Book]] = [:]
    for book in books { if let name = book.series, !seriesKey(name).isEmpty { groups[seriesKey(name), default: []].append(book) } }
    var placed = Set<String>(), items: [ShelfItem] = []
    for book in books {
        guard let name = book.series, let group = groups[seriesKey(name)], group.count > 1 else { items.append(.book(book)); continue }
        if placed.insert(seriesKey(name)).inserted {
            let ordered = inOrder(group)
            items.append(.series(Series(name: ordered[0].series ?? name, books: ordered)))
        }
    }
    return items
}

/// The series a book belongs to, if the library has it and at least one other.
public func series(of book: Book, in books: [Book]) -> Series? {
    guard let name = book.series, !seriesKey(name).isEmpty else { return nil }
    let group = books.filter { $0.series.map(seriesKey) == seriesKey(name) }
    return group.count > 1 ? Series(name: name, books: inOrder(group)) : nil
}

/// The books of each series, by the name it is known by, in order: for asking about many books.
func allSeries(_ books: [Book]) -> [String: [Book]] {
    Dictionary(grouping: books.filter { !seriesKey($0.series ?? "").isEmpty }) { seriesKey($0.series ?? "") }.filter { $0.value.count > 1 }.mapValues(inOrder)
}

/// The next book of the same series that is here and not finished.
public func next(after book: Book, in books: [Book]) -> Book? {
    guard let all = series(of: book, in: books)?.books, let index = all.firstIndex(where: { $0.id == book.id }) else { return nil }
    return all[(index + 1)...].first { !$0.finished }
}

public func gapWords(_ missing: [Int]) -> String? {
    switch missing.count {
    case 0: nil
    case 1: "Book \(missing[0]) is not on this iPhone"
    case 2: "Books \(missing[0]) and \(missing[1]) are not on this iPhone"
    default: "Books \(missing[0]) to \(missing[missing.count - 1]) are not on this iPhone"
    }
}

/// 8 for 8.0, 2.5 for 2.5.
public func numberWords(_ number: Double) -> String {
    number == number.rounded() && abs(number) < 1e15 ? String(Int(number)) : String(number)
}

/// How a book's row in a series list is marked.
public enum SeriesRow {
    public struct Marks: Equatable, Sendable {
        /// A dark play button: the book is under way.
        public var dark: Bool
        /// The word "Next": the book to hear next, when it has not been started.
        public var next: Bool
    }

    public static func marks(next: Bool, begun: Bool, finished: Bool) -> Marks {
        Marks(dark: begun && !finished, next: next && !begun && !finished)
    }
}
