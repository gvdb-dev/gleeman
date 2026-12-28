import Foundation

/// What the main button of a book's own page does now.
public enum BookPageButton: Equatable, Sendable {
    /// It is not on this phone.
    case download
    /// On its way, with how much has arrived where that is known.
    case downloading(Double?)
    case start
    case resume
    case again
    /// It plays already, so the button only opens Now Playing.
    case playing

    public init(away: Bool, queued: Bool, arrived: Double?, finished: Bool, seconds: Double, duration: Double, playing: Bool) {
        let part = duration > 0 ? seconds / duration : 0
        self = if playing { .playing }
            else if away { queued ? .downloading(arrived) : .download }
            // A finished book left part way is being heard again, and goes on from there.
            else if part > 0.005, !finished || part < 0.98 { .resume }
            else { finished ? .again : .start }
    }
}

/// "today", "yesterday", "2 December", and the year when it is another one.
public func dayWords(_ day: Date, now: Date, calendar: Calendar = .current) -> String {
    if calendar.isDate(day, inSameDayAs: now) { return "today" }
    if let before = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: before) { return "yesterday" }
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_AU")
    format.calendar = calendar
    format.timeZone = calendar.timeZone
    format.dateFormat = calendar.isDate(day, equalTo: now, toGranularity: .year) ? "d MMMM" : "d MMMM yyyy"
    return format.string(from: day)
}

/// "Clark, Brandt, Mara Quint and 5 more", most named first. Only how many, for a finished book. Nil with nobody to name.
public func castWords(_ names: [String], finished: Bool) -> String? {
    guard !names.isEmpty else { return nil }
    if finished { return names.count == 1 ? "1 person" : "\(names.count) people" }
    switch names.count {
    case 1: return names[0]
    case 2, 3: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    default: return names.prefix(3).joined(separator: ", ") + " and \(names.count - 3) more"
    }
}

/// "8 people, 2 places and things and 3 ideas", from what is on a book's map. Nil when nothing is.
public func mapWords(_ kinds: [MapKind]) -> String? {
    func n(_ which: Set<MapKind>, _ one: String, _ many: String) -> String? {
        let count = kinds.filter(which.contains).count
        return count == 0 ? nil : count == 1 ? "1 \(one)" : "\(count) \(many)"
    }
    let places = n([.place], "place", "places"), things = n([.thing], "thing", "things")
    let both = places != nil && things != nil ? n([.place, .thing], "", "places and things") : places ?? things
    let parts = [n([.person], "person", "people"), both, n([.idea], "idea", "ideas")].compactMap(\.self)
    guard let last = parts.last else { return nil }
    return parts.count == 1 ? last : parts.dropLast().joined(separator: ", ") + " and " + last
}

/// "book 2 of 4" when books 1 to 4 are all here, else "book 7": how long a series is cannot be told from part of it.
public func numberInSeries(_ book: Book, in all: [Book]) -> String? {
    guard let number = book.seriesNumber else { return nil }
    let whole = all.compactMap(\.seriesNumber).sorted() == (0..<all.count).map { Double($0 + 1) }
    return "book \(numberWords(number))" + (whole ? " of \(all.count)" : "")
}

/// Under each cover of a series: "Finished", "62%", "Next" or "Not started". Next is the first not begun after the furthest
/// book begun or finished, and there is none in a series not begun.
public func seriesStates(_ all: [Book], fraction: (Book) -> Double) -> [UUID: String] {
    let parts = all.map { ($0, $0.finished ? 1 : fraction($0)) }
    let furthest = parts.lastIndex { $0.1 > 0.005 }
    let next = furthest.flatMap { last in parts.indices.first { $0 > last } }
    return Dictionary(parts.enumerated().map { index, one in
        (one.0.id, one.0.finished ? "Finished" : one.1 > 0.005 ? "\(Int((one.1 * 100).rounded(.down)))%" : index == next ? "Next" : "Not started")
    }) { first, _ in first }
}
