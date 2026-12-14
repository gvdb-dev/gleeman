import Foundation

/// Things worth noticing about how someone listens. Six are hidden until earned.
public enum Badge: String, CaseIterable, Codable, Sendable {
    case firstBook, nightOwl, earlyBird, tenBooks, marginalia, longHaul, wholeSeries, hundredHours, goalMet
    case marathon, roundTheClock, newYear, midnightMark, hundredDays, manyVoices

    public var name: String {
        switch self {
        case .firstBook: "First Book"
        case .nightOwl: "Night Owl"
        case .earlyBird: "Early Bird"
        case .tenBooks: "Ten Books"
        case .marginalia: "Marginalia"
        case .longHaul: "Long Haul"
        case .wholeSeries: "Whole Series"
        case .hundredHours: "100 Hours"
        case .goalMet: "Goal Met"
        case .marathon: "Marathon"
        case .roundTheClock: "Round the Clock"
        case .newYear: "New Year"
        case .midnightMark: "Midnight Mark"
        case .hundredDays: "Hundred Days"
        case .manyVoices: "Many Voices"
        }
    }

    /// What earns it, in a few words.
    public var line: String {
        switch self {
        case .firstBook: "Finished one"
        case .nightOwl: "After midnight"
        case .earlyBird: "Before 6 in the morning"
        case .tenBooks: "In one year"
        case .marginalia: "100 marks"
        case .longHaul: "A 20 hour book"
        case .wholeSeries: "Every book in one"
        case .hundredHours: "100 hours listened"
        case .goalMet: "The year's book goal"
        case .marathon: "5 hours in one day"
        case .roundTheClock: "Every hour of the day"
        case .newYear: "On 1 January"
        case .midnightMark: "A mark at midnight"
        case .hundredDays: "Listened on 100 days"
        case .manyVoices: "5 narrators, finished"
        }
    }

    /// Not shown until earned.
    public var hidden: Bool {
        switch self {
        case .marathon, .roundTheClock, .newYear, .midnightMark, .hundredDays, .manyVoices: true
        default: false
        }
    }
}

public enum BadgeRules {
    /// A minute in an hour or a day counts as listening then.
    static let aMinute = 60.0

    /// Each badge earned, with when.
    public static func earned(days: [String: TimeDay], books: [Book], marks: [Mark], goals: Goals, now: Date, calendar: Calendar = .current) -> [Badge: Date] {
        var won: [Badge: Date] = [:]
        let ordered = days.sorted { $0.key < $1.key }.compactMap { key, day in date(key, calendar).map { (date: $0, day: day) } }
        let finished = books.filter(\.finished).compactMap { b in b.finishedAt.map { (book: b, at: $0) } }.sorted { $0.at < $1.at }
        let kept = marks.filter { $0.binned == nil }.sorted { $0.made < $1.made }

        if let first = finished.first { won[.firstBook] = first.at }
        won[.nightOwl] = ordered.first { ($0.day.hours.filter { $0.key < 4 }.values.max() ?? 0) >= aMinute }?.date
        won[.earlyBird] = ordered.first { ($0.day.hours.filter { (4..<6).contains($0.key) }.values.max() ?? 0) >= aMinute }?.date
        won[.marathon] = ordered.first { $0.day.total >= 5 * 3600 }?.date
        won[.newYear] = ordered.first { calendar.component(.month, from: $0.date) == 1 && calendar.component(.day, from: $0.date) == 1 && $0.day.total >= aMinute }?.date

        var hours = Set<Int>(), listenedDays = 0, total = 0.0
        for (date, day) in ordered {
            hours.formUnion(day.hours.filter { $0.value >= aMinute }.keys)
            if hours.count == 24, won[.roundTheClock] == nil { won[.roundTheClock] = date }
            if day.total >= aMinute { listenedDays += 1 }
            if listenedDays >= 100, won[.hundredDays] == nil { won[.hundredDays] = date }
            total += day.total
            if total >= 100 * 3600, won[.hundredHours] == nil { won[.hundredHours] = date }
        }

        var perYear: [Int: [Date]] = [:]
        for f in finished { perYear[calendar.component(.year, from: f.at), default: []].append(f.at) }
        won[.tenBooks] = perYear.values.filter { $0.count >= 10 }.map { $0[9] }.min()
        let thisYear = perYear[calendar.component(.year, from: now)] ?? []
        if goals.yearBooks > 0, thisYear.count >= goals.yearBooks { won[.goalMet] = thisYear[goals.yearBooks - 1] }
        won[.longHaul] = finished.first { $0.book.duration >= 20 * 3600 }?.at

        var voices = Set<String>()
        for f in finished {
            let voice = f.book.narrator.trimmingCharacters(in: .whitespaces).lowercased()
            guard !voice.isEmpty else { continue }
            voices.insert(voice)
            if voices.count == 5 { won[.manyVoices] = f.at; break }
        }

        let series = Dictionary(grouping: books.filter { ($0.series ?? "").trimmingCharacters(in: .whitespaces).isEmpty == false }) { $0.series! }
        won[.wholeSeries] = series.values.filter { $0.count >= 2 && $0.allSatisfy(\.finished) }.compactMap { $0.compactMap(\.finishedAt).max() }.min()

        if kept.count >= 100 { won[.marginalia] = kept[99].made }
        won[.midnightMark] = kept.first { calendar.component(.hour, from: $0.made) == 0 && calendar.component(.minute, from: $0.made) == 0 }?.made
        return won
    }

    /// How close a badge that counts up is, from 0 to 1. Nil for one that does not count.
    public static func progress(_ badge: Badge, days: [String: TimeDay], books: [Book], marks: [Mark], goals: Goals, now: Date, calendar: Calendar = .current) -> Double? {
        let year = calendar.component(.year, from: now)
        let finishedThisYear = books.filter { $0.finished && $0.finishedAt.map { calendar.component(.year, from: $0) == year } == true }.count
        switch badge {
        case .hundredHours: return min(1, days.values.reduce(0) { $0 + $1.total } / (100 * 3600))
        case .goalMet: return goals.yearBooks > 0 ? min(1, Double(finishedThisYear) / Double(goals.yearBooks)) : nil
        case .tenBooks: return min(1, Double(finishedThisYear) / 10)
        case .marginalia: return min(1, Double(marks.filter { $0.binned == nil }.count) / 100)
        default: return nil
        }
    }

    private static func date(_ key: String, _ calendar: Calendar) -> Date? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }
}
