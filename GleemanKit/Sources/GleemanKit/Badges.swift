import Foundation

/// Things worth noticing about how someone listens. Ten are hidden until earned.
public enum Badge: String, CaseIterable, Codable, Sendable {
    case firstBook, nightOwl, earlyBird, tenBooks, marginalia, longHaul, wholeSeries, hundredHours, goalMet
    case goldilocks, reReader, weekendWarrior
    case marathon, ultraMarathon, roundTheClock, newYear, christmas, midnightMark, hundredDays, manyVoices, witchingHour, timeTraveler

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
        case .goldilocks: "Goldilocks"
        case .reReader: "Re-reader"
        case .weekendWarrior: "Weekend Warrior"
        case .ultraMarathon: "Ultra Marathon"
        case .christmas: "Christmas"
        case .witchingHour: "Witching Hour"
        case .timeTraveler: "Time Traveler"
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
        case .goldilocks: "1x, 1.5x and 2x in a week"
        case .reReader: "The same book, twice"
        case .weekendWarrior: "10 hours, Friday to Sunday"
        case .ultraMarathon: "15 hours in one day"
        case .christmas: "On 25 December"
        case .witchingHour: "A new book at 3 in the morning"
        case .timeTraveler: "Two time zones in one day"
        }
    }

    /// Not shown until earned.
    public var hidden: Bool {
        switch self {
        case .marathon, .ultraMarathon, .roundTheClock, .newYear, .christmas, .midnightMark, .hundredDays, .manyVoices, .witchingHour, .timeTraveler: true
        default: false
        }
    }
}

public enum BadgeRules {
    /// A minute in an hour or a day counts as listening then.
    static let aMinute = 60.0

    /// Each badge earned, with when. A book counts as finished only when it was finished in Gleeman.
    public static func earned(days: [String: TimeDay], books: [Book], marks: [Mark], goals: Goals, now: Date, calendar: Calendar = .current) -> [Badge: Date] {
        var won: [Badge: Date] = [:]
        let ordered = days.sorted { $0.key < $1.key }.compactMap { key, day in date(key, calendar).map { (date: $0, day: day) } }
        let finished = books.filter(\.isFinishedHere).compactMap { b in b.finishedAt.map { (book: b, at: $0) } }.sorted { $0.at < $1.at }
        let kept = marks.filter { $0.binned == nil }.sorted { $0.made < $1.made }

        if let first = finished.first { won[.firstBook] = first.at }
        won[.nightOwl] = ordered.first { ($0.day.hours.filter { $0.key < 4 }.values.max() ?? 0) >= aMinute }?.date
        won[.earlyBird] = ordered.first { ($0.day.hours.filter { (4..<6).contains($0.key) }.values.max() ?? 0) >= aMinute }?.date
        won[.marathon] = ordered.first { $0.day.total >= 5 * 3600 }?.date
        won[.ultraMarathon] = ordered.first { $0.day.total >= 15 * 3600 }?.date
        won[.christmas] = ordered.first { calendar.component(.month, from: $0.date) == 12 && calendar.component(.day, from: $0.date) == 25 && $0.day.total >= aMinute }?.date
        won[.weekendWarrior] = weekend(ordered, calendar)
        won[.goldilocks] = threeSpeeds(ordered, calendar)
        won[.timeTraveler] = ordered.first { date, day in
            // By the clock, not the name: London and Dublin are one.
            Set(day.zones.filter { $0.value >= aMinute }.compactMap { TimeZone(identifier: $0.key)?.secondsFromGMT(for: date) }).count >= 2
        }?.date
        won[.witchingHour] = books.compactMap(\.firstPlayed).filter { calendar.component(.hour, from: $0) == 3 }.min()
        won[.reReader] = books.filter { $0.finishedHere != nil || !$0.isFromElsewhere }.compactMap { ($0.finishes ?? []).dropFirst().first }.min()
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
        won[.wholeSeries] = series.values.filter { $0.count >= 2 && $0.allSatisfy(\.isFinishedHere) }.compactMap { $0.compactMap(\.finishedAt).max() }.min()

        if kept.count >= 100 { won[.marginalia] = kept[99].made }
        won[.midnightMark] = kept.first { calendar.component(.hour, from: $0.made) == 0 && calendar.component(.minute, from: $0.made) == 0 }?.made
        return won
    }

    /// Badges given for a book that was finished on another device, before only those finished here counted. One of a book that is gone stays.
    public static func mistaken(_ given: [Badge: Date], won: [Badge: Date], books: [Book]) -> Set<Badge> {
        let elsewhere = books.filter { $0.finishedHere == nil && $0.isFromElsewhere }.flatMap { ($0.finishes ?? []) + ($0.finished ? [$0.finishedAt].compactMap { $0 } : []) }
        return Set([Badge.firstBook, .tenBooks, .longHaul, .wholeSeries, .goalMet, .manyVoices].filter { badge in
            guard won[badge] == nil, let when = given[badge] else { return false }
            return elsewhere.contains { abs($0.timeIntervalSince(when)) < 1 }
        })
    }

    /// The day ten hours were reached between Friday at five in the afternoon and the end of Sunday.
    private static func weekend(_ ordered: [(date: Date, day: TimeDay)], _ calendar: Calendar) -> Date? {
        var friday: Date?, sum = 0.0
        for (date, day) in ordered {
            // 1 is Sunday, 6 Friday, 7 Saturday.
            let weekday = calendar.component(.weekday, from: date), since = [6: 0, 7: 1, 1: 2][weekday]
            guard let since, let began = calendar.date(byAdding: .day, value: -since, to: date) else { continue }
            if began != friday { (friday, sum) = (began, 0) }
            sum += weekday == 6 ? day.hours.filter { $0.key >= 17 }.values.reduce(0, +) : day.total
            if sum >= 10 * 3600 { return date }
        }
        return nil
    }

    /// The day the third of 1x, 1.5x and 2x or faster was listened at, each for a minute, in one week of the calendar.
    private static func threeSpeeds(_ ordered: [(date: Date, day: TimeDay)], _ calendar: Calendar) -> Date? {
        var week: Date?, slow = 0.0, middle = 0.0, fast = 0.0
        for (date, day) in ordered where !day.speeds.isEmpty {
            let began = calendar.dateInterval(of: .weekOfYear, for: date)?.start
            if began != week { (week, slow, middle, fast) = (began, 0, 0, 0) }
            slow += day.speeds[100] ?? 0
            middle += day.speeds[150] ?? 0
            fast += day.speeds.filter { $0.key >= 200 }.values.reduce(0, +)
            if min(slow, middle, fast) >= aMinute { return date }
        }
        return nil
    }

    /// How close a badge that counts up is, from 0 to 1. Nil for one that does not count.
    public static func progress(_ badge: Badge, days: [String: TimeDay], books: [Book], marks: [Mark], goals: Goals, now: Date, calendar: Calendar = .current) -> Double? {
        let year = calendar.component(.year, from: now)
        let finishedThisYear = books.filter { $0.isFinishedHere && $0.finishedAt.map { calendar.component(.year, from: $0) == year } == true }.count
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
