import Foundation

/// One day's listening: seconds for each book, and for each hour of the day.
public struct TimeDay: Codable, Equatable, Sendable {
    public var books: [UUID: Double] = [:]
    public var hours: [Int: Double] = [:]

    public init(books: [UUID: Double] = [:], hours: [Int: Double] = [:]) {
        self.books = books
        self.hours = hours
    }

    /// All the day's listening, in seconds.
    public var total: Double { books.values.reduce(0, +) }
}

/// How long the listener listened, day by day, in their own time. Kept in one small file.
public actor TimeLog {
    private let file: URL
    private var kept: [String: TimeDay]?

    public init(folder: URL) {
        file = folder.appending(path: "Listening.json")
    }

    /// The days listened, keyed "2026-12-14".
    public func days() -> [String: TimeDay] { load() }

    /// Adds a stretch of listening that ended at `endingAt`, split at each hour and midnight it crosses.
    /// A stretch of nothing, or longer than a day (a clock moved), adds nothing.
    public func add(seconds: Double, book: UUID, endingAt end: Date, calendar: Calendar = .current) throws {
        guard seconds > 0, seconds <= 86_400 else { return }
        guard var days = read() else { throw SavedFileUnreadable(file) }
        var to = end, left = seconds
        while left > 0 {
            let hourStart = calendar.dateInterval(of: .hour, for: to.addingTimeInterval(-0.001))?.start ?? to
            let piece = min(left, to.timeIntervalSince(hourStart))
            let key = Self.key(for: hourStart, calendar: calendar), hour = calendar.component(.hour, from: hourStart)
            days[key, default: TimeDay()].books[book, default: 0] += piece
            days[key, default: TimeDay()].hours[hour, default: 0] += piece
            left -= piece
            to = hourStart
        }
        kept = days
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(days).write(to: file, options: .atomic)
    }

    /// "2026-12-14" for a moment, in the calendar's time zone.
    public static func key(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private func load() -> [String: TimeDay] { read() ?? [:] }

    /// The days on disk, or nil while the file is there but cannot be read: then nothing is kept, and it is tried again next time.
    private func read() -> [String: TimeDay]? {
        if let kept { return kept }
        switch SavedFile.read([String: TimeDay].self, from: file) {
        case .kept(let days): kept = days
        case .missing: kept = [:]
        case .unreadable: return nil
        }
        return kept
    }
}
