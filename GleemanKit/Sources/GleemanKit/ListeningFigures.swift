import Foundation

/// The figures for one week, month or year of listening.
public struct ListeningPeriod: Equatable, Sendable {
    /// Where the period starts, at midnight.
    public var start: Date
    /// Seconds for each day (a week or month) or each month (a year).
    public var bars: [Double]
    public var total: Double
    /// The same length of time before it.
    public var previous: Double
    public var daysListened: Int
    /// Seconds a day over the days so far (a week or month), or a week (a year).
    public var average: Double
    /// The books listened to, the most first, each with a minute or more.
    public var books: [(book: UUID, seconds: Double)]

    public static func == (l: Self, r: Self) -> Bool {
        l.start == r.start && l.bars == r.bars && l.total == r.total && l.previous == r.previous && l.books.map(\.book) == r.books.map(\.book)
    }
}

public enum ListeningFigures {
    public static func week(of date: Date, days: [String: TimeDay], calendar: Calendar = .current) -> ListeningPeriod {
        let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        let dates = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        let before = (1...7).compactMap { calendar.date(byAdding: .day, value: -$0, to: start) }
        return daily(start: start, dates: dates, before: before, now: date, days: days, calendar: calendar)
    }

    public static func month(of date: Date, days: [String: TimeDay], calendar: Calendar = .current) -> ListeningPeriod {
        let start = calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
        let count = calendar.range(of: .day, in: .month, for: date)?.count ?? 30
        let dates = (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        let lastStart = calendar.date(byAdding: .month, value: -1, to: start) ?? start
        let lastCount = calendar.range(of: .day, in: .month, for: lastStart)?.count ?? 30
        let before = (0..<lastCount).compactMap { calendar.date(byAdding: .day, value: $0, to: lastStart) }
        return daily(start: start, dates: dates, before: before, now: date, days: days, calendar: calendar)
    }

    public static func year(of date: Date, days: [String: TimeDay], calendar: Calendar = .current) -> ListeningPeriod {
        let year = calendar.component(.year, from: date)
        var bars = Array(repeating: 0.0, count: 12), previous = 0.0, listened = 0
        var books: [UUID: Double] = [:]
        for (key, day) in days {
            let parts = key.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { continue }
            if parts[0] == year {
                bars[parts[1] - 1] += day.total
                if day.total > 0 { listened += 1 }
                for (book, seconds) in day.books { books[book, default: 0] += seconds }
            } else if parts[0] == year - 1 {
                previous += day.total
            }
        }
        let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? date
        let weeks = max(1, date.timeIntervalSince(start) / (7 * 86_400))
        let total = bars.reduce(0, +)
        return ListeningPeriod(start: start, bars: bars, total: total, previous: previous, daysListened: listened, average: total / weeks, books: ordered(books))
    }

    /// Books finished in the year of `date`, the latest first.
    public static func finished(in date: Date, books: [Book], calendar: Calendar = .current) -> [Book] {
        let year = calendar.component(.year, from: date)
        return books.filter { $0.finished && $0.finishedAt.map { calendar.component(.year, from: $0) == year } == true }
            .sorted { ($0.finishedAt ?? .distantPast) > ($1.finishedAt ?? .distantPast) }
    }

    private static func daily(start: Date, dates: [Date], before: [Date], now: Date, days: [String: TimeDay], calendar: Calendar) -> ListeningPeriod {
        let keyed = dates.map { days[TimeLog.key(for: $0, calendar: calendar)] }
        let bars = keyed.map { $0?.total ?? 0 }
        var books: [UUID: Double] = [:]
        for day in keyed.compactMap({ $0 }) { for (book, seconds) in day.books { books[book, default: 0] += seconds } }
        let previous = before.reduce(0) { $0 + (days[TimeLog.key(for: $1, calendar: calendar)]?.total ?? 0) }
        let soFar = max(1, min(dates.count, (calendar.dateComponents([.day], from: start, to: now).day ?? 0) + 1))
        let total = bars.reduce(0, +)
        return ListeningPeriod(start: start, bars: bars, total: total, previous: previous, daysListened: bars.filter { $0 > 0 }.count,
                               average: total / Double(soFar), books: ordered(books))
    }

    private static func ordered(_ books: [UUID: Double]) -> [(book: UUID, seconds: Double)] {
        books.filter { $0.value >= 60 }.map { (book: $0.key, seconds: $0.value) }.sorted { $0.seconds > $1.seconds }
    }
}

/// The listener's two goals: time each week, and books each year.
public struct Goals: Codable, Equatable, Sendable {
    public var weekSeconds: Double
    public var yearBooks: Int

    public init(weekSeconds: Double = 7 * 3600, yearBooks: Int = 30) {
        self.weekSeconds = weekSeconds
        self.yearBooks = yearBooks
    }

    /// How much of the week's goal is done, from 0 to 1.
    public func weekFraction(_ seconds: Double) -> Double { weekSeconds > 0 ? min(1, seconds / weekSeconds) : 0 }

    /// "7 to go, about one every 3 days", or "Goal met".
    public func yearLine(finished: Int, on date: Date, calendar: Calendar = .current) -> String {
        let left = yearBooks - finished
        guard left > 0 else { return "Goal met" }
        let year = calendar.component(.year, from: date)
        let end = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1)) ?? date
        let daysLeft = max(1, (calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: end).day ?? 1))
        let ratio = Double(daysLeft) / Double(left), every = Int(ratio.rounded())
        let often = left == 1 && daysLeft <= 1 ? "today" : ratio < 0.8 ? "more than one a day" : every <= 1 ? "about one a day" : "about one every \(every) days"
        return "\(left) to go, \(often)"
    }
}
