import GleemanKit
import SwiftUI
import UserNotifications

/// The pages reached from the Library card.
enum StatsPage: Hashable {
    case listening(StatsPeriod)
    case goals
    /// Every book's marks.
    case marks
    case badges
    /// What was kept from books no longer here.
    case removed
    /// One of them, on a page of its own.
    case gone(UUID)
    /// A book's own page.
    case book(UUID)
}

enum StatsPeriod: String, CaseIterable, Hashable {
    case week = "Week", month = "Month", year = "Year"
}

/// How Quill looks, by what is happening.
enum QuillMood: String {
    case listen, hello = "wave", book = "munch", cheer, asleep = "sleep"
}

/// Keeps the time listened, works out the badges, and says when one is new. Everything stays on this phone.
@MainActor @Observable final class Stats {
    let log: TimeLog
    private(set) var days: [String: TimeDay] = [:]
    private(set) var earned: [Badge: Date] = [:]
    /// Badges earned and not yet shown full screen, oldest first.
    private(set) var unseen: [Badge] = []
    /// The latest badge, shown once under the Library card until Badges is opened.
    private(set) var fresh: Badge?
    /// The badge being shown full screen.
    var celebrating: Badge?
    /// Where the Library has gone: Listening, Goals, Badges.
    var path: [StatsPage] = []
    private(set) var books: [Book] = []
    private(set) var marks: [Mark] = []
    /// When the stretch being counted began, on a clock that moving the phone's time does not change.
    @ObservationIgnored private var since: ContinuousClock.Instant?
    @ObservationIgnored private var playing: UUID?
    @ObservationIgnored private var speed: Double?
    @ObservationIgnored private var ticking: Task<Void, Never>?
    @ObservationIgnored private let saved = UserDefaults.standard

    init(folder: URL) {
        log = TimeLog(folder: folder)
        if let stored = saved.dictionary(forKey: "badgesEarned") as? [String: Double] {
            earned = Dictionary(uniqueKeysWithValues: stored.compactMap { key, value in Badge(rawValue: key).map { ($0, Date(timeIntervalSince1970: value)) } })
        }
        unseen = (saved.stringArray(forKey: "badgesUnseen") ?? []).compactMap(Badge.init(rawValue:))
        fresh = saved.string(forKey: "badgeFresh").flatMap(Badge.init(rawValue:))
    }

    /// Weeks run Monday to Sunday, wherever the phone is set.
    nonisolated static var calendar: Calendar {
        var c = Calendar.current
        c.firstWeekday = 2
        c.minimumDaysInFirstWeek = 4
        return c
    }

    // MARK: Settings

    static var goals: Goals {
        Goals(weekSeconds: UserDefaults.standard.double(forKey: "weekGoalHours") * 3600, yearBooks: UserDefaults.standard.integer(forKey: "yearGoalBooks"))
    }
    static var showGoals: Bool { UserDefaults.standard.bool(forKey: "showGoals") }
    static var showBadges: Bool { UserDefaults.standard.bool(forKey: "showBadges") }
    static var quill: Bool { UserDefaults.standard.bool(forKey: "quill") }
    static var name: String {
        let name = (UserDefaults.standard.string(forKey: "quillName") ?? "").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Quill" : name
    }

    // MARK: Recording

    /// A book started playing.
    func started(_ book: UUID, speed: Double?) {
        flush()
        self.speed = speed
        since = .now
        playing = book
        ticking?.cancel()
        // Written each minute, so a phone that is switched off loses a minute at most.
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if Task.isCancelled { return }
                self?.flush()
            }
        }
    }

    /// The speed changed: what was listened to before it counts at the old one.
    func speed(now new: Double) {
        guard new != speed else { return }
        flush()
        speed = new
    }

    /// Playing stopped, or Gleeman is going to the background.
    func stopped() {
        flush()
        since = nil
        playing = nil
        ticking?.cancel()
        ticking = nil
    }

    /// Writes the time since the last write, and goes on counting.
    func flush() {
        guard let start = since, let book = playing else { return }
        let now = ContinuousClock.now, end = Date.now
        let part = start.duration(to: now).components, seconds = Double(part.seconds) + Double(part.attoseconds) / 1e18
        since = now
        let speed = speed
        Task {
            try? await log.add(seconds: seconds, book: book, speed: speed, endingAt: end, calendar: Self.calendar)
            await reload()
        }
    }

    /// Takes in the library and every book's marks, then looks for new badges.
    func refresh(books: [Book], marks store: MarkStore) async {
        let here = Set(books.map(\.id)), all = await store.all().filter { here.contains($0.book) }
        // Set together, so a check between them never sees the books without their marks.
        self.books = books
        marks = all
        await reload()
    }

    private func reload() async {
        days = await log.days()
        await check()
    }

    /// Finds badges just earned, dated when they were earned. The first time, everything already earned is kept quietly, with no screen for each.
    private func check() async {
        let days = days, books = books, marks = marks, goals = Self.goals
        // Away from the screen's own work: it looks at every mark and every day, each minute while a book plays.
        let won = await Task.detached { BadgeRules.earned(days: days, books: books, marks: marks, goals: goals, now: .now, calendar: Self.calendar) }.value
        let first = saved.object(forKey: "badgesEarned") == nil
        let mistaken = BadgeRules.mistaken(earned, won: won, books: books)
        for badge in mistaken { earned[badge] = nil }
        unseen.removeAll(where: mistaken.contains)
        if let fresh, mistaken.contains(fresh) { self.fresh = nil }
        let new = won.keys.filter { earned[$0] == nil }.sorted { (won[$0] ?? .now) < (won[$1] ?? .now) }
        if !new.isEmpty {
            for badge in new { earned[badge] = won[badge] ?? .now }
            if !first {
                unseen += new
                fresh = new.last
            }
        }
        if first || !new.isEmpty || !mistaken.isEmpty { save() }
        noteGoals()
    }

    private func save() {
        saved.set(Dictionary(uniqueKeysWithValues: earned.map { ($0.key.rawValue, $0.value.timeIntervalSince1970) }), forKey: "badgesEarned")
        saved.set(unseen.map(\.rawValue), forKey: "badgesUnseen")
        saved.set(fresh?.rawValue, forKey: "badgeFresh")
    }

    // MARK: Showing

    /// Shows the next new badge full screen, if there is one, nothing is playing and the cover screen is not up.
    func celebrateIfDue(playing: Bool, covered: Bool) {
        guard Self.showBadges, !playing, !covered, celebrating == nil, let next = unseen.first else { return }
        celebrating = next
    }

    func seen(_ badge: Badge) {
        unseen.removeAll { $0 == badge }
        celebrating = nil
        save()
    }

    /// Badges has been opened, so the Library stops saying a badge is new.
    func openedBadges() {
        guard fresh != nil else { return }
        fresh = nil
        save()
    }

    // MARK: Figures

    func week(_ now: Date = .now) -> ListeningPeriod { ListeningFigures.week(of: now, days: days, calendar: Self.calendar) }
    func month(_ now: Date = .now) -> ListeningPeriod { ListeningFigures.month(of: now, days: days, calendar: Self.calendar) }
    func year(_ now: Date = .now) -> ListeningPeriod { ListeningFigures.year(of: now, days: days, calendar: Self.calendar) }
    func finishedThisYear(_ now: Date = .now) -> [Book] { ListeningFigures.finished(in: now, books: books, calendar: Self.calendar) }

    /// The time spent listening to one book, on every day there was some.
    func listened(to book: UUID) -> Double { days.values.reduce(0) { $0 + ($1.books[book] ?? 0) } }

    func finished(in interval: DateInterval) -> [Book] {
        books.filter { $0.finished && $0.finishedAt.map(interval.contains) == true }
    }

    func marksMade(in interval: DateInterval, book: UUID? = nil) -> Int {
        marks.filter { $0.binned == nil && interval.contains($0.made) && (book == nil || $0.book == book) }.count
    }

    var today: Double { days[TimeLog.key(for: .now, calendar: Self.calendar)]?.total ?? 0 }

    /// The weekly fact, changing each week.
    func weekFact(_ seconds: Double, at date: Date = .now, period: String = "this week") -> String {
        OddFacts.week(seconds: seconds, week: Stats.calendar.component(.weekOfYear, from: date) + Stats.calendar.component(.yearForWeekOfYear, from: date) * 53,
                      name: Self.name, period: period)
    }

    /// The book listened to most on the day a badge was earned, for its sentence.
    func book(on date: Date) -> Book? {
        guard let day = days[TimeLog.key(for: date, calendar: Self.calendar)], let id = day.books.max(by: { $0.value < $1.value })?.key else { return nil }
        return books.first { $0.id == id }
    }

    /// A sentence for the badge screen.
    func story(_ badge: Badge) -> String {
        let name = Self.name, when = earned[badge] ?? .now
        let title = book(on: when)?.title
        let lastFinished = books.filter(\.isFinishedHere).max { ($0.finishedAt ?? .distantPast) < ($1.finishedAt ?? .distantPast) }
        switch badge {
        case .firstBook: return "You finished \(lastFinished?.title ?? "your first book"). The first of many."
        case .nightOwl: return "You listened past midnight\(title.map { ", in \($0)" } ?? ""). \(name) stayed up too."
        case .earlyBird: return "You listened before 6 in the morning\(title.map { ", in \($0)" } ?? ""). \(name) is still yawning."
        case .tenBooks: return "Ten books finished in one year. \(name) has been counting."
        case .marginalia: return "A hundred marks made. The margins are getting full."
        case .longHaul: return "You finished \(books.filter { $0.isFinishedHere && $0.duration >= 72_000 }.min { ($0.finishedAt ?? .distantFuture) < ($1.finishedAt ?? .distantFuture) }?.title ?? "a long one"), all 20 hours and more of it."
        case .wholeSeries: return "Every book in a series, finished. \(name) is impressed."
        case .hundredHours: return "A hundred hours of stories. \(name) heard every one."
        case .goalMet: return "You met this year's goal of \(Self.goals.yearBooks) books."
        case .marathon: return "Five hours in one day. \(name) needed a nap."
        case .roundTheClock: return "Over time, you have listened in every hour of the day."
        case .newYear: return "Your year started with a story."
        case .midnightMark: return "A mark made in the very first minute of a day."
        case .hundredDays: return "You have listened on a hundred different days."
        case .manyVoices: return "Books finished in five different voices."
        case .goldilocks: return "1x, 1.5x and 2x, all in one week. One of them must be just right."
        case .reReader: return "You finished \(books.first { $0.finishes?.dropFirst().first == when }?.title ?? "a book") for the second time. Old friends are the best."
        case .weekendWarrior: return "Ten hours between Friday evening and Sunday night. \(name) saluted."
        case .ultraMarathon: return "Fifteen hours in one day. \(name) is lying down."
        case .christmas: return "A story on 25 December\(title.map { ", in \($0)" } ?? ""). \(name) wore a hat."
        case .witchingHour: return "You started \(books.first { $0.firstPlayed == when }?.title ?? "a new book") at 3 in the morning. \(name) kept the light on."
        case .timeTraveler: return "You listened in two time zones in one day. \(name) has no idea what time it is."
        }
    }

    /// Quill's look on the Library card.
    func cardMood(playing: Bool) -> QuillMood {
        if playing { return .listen }
        if Self.showGoals, week().total >= Self.goals.weekSeconds, Self.goals.weekSeconds > 0 { return .cheer }
        if books.contains(where: { $0.finished && $0.finishedAt.map(Stats.calendar.isDateInToday) == true }) { return .book }
        return today < 60 ? .asleep : .hello
    }

    // MARK: The goal note

    /// A note on the lock screen when a goal is met, once, if the listener asked for it.
    private func noteGoals() {
        guard UserDefaults.standard.bool(forKey: "goalNote"), Self.showGoals else { return }
        let goals = Self.goals, week = week(), calendar = Stats.calendar
        let weekKey = "\(calendar.component(.yearForWeekOfYear, from: .now))-\(calendar.component(.weekOfYear, from: .now))"
        if goals.weekSeconds > 0, week.total >= goals.weekSeconds, saved.string(forKey: "goalNoteWeek") != weekKey {
            saved.set(weekKey, forKey: "goalNoteWeek")
            Self.note("Your \(Words.hours(goals.weekSeconds)), done", "This week\u{2019}s listening goal is met. \(Self.name) is pleased.")
        }
        let year = String(calendar.component(.year, from: .now))
        if goals.yearBooks > 0, finishedThisYear().count >= goals.yearBooks, saved.string(forKey: "goalNoteYear") != year {
            saved.set(year, forKey: "goalNoteYear")
            Self.note("\(goals.yearBooks) books this year", "This year\u{2019}s goal is met. \(Self.name) is cheering.")
        }
    }

    private static func note(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

extension Words {
    /// "6 h 20 min", "40 min", "2 h".
    static func span(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }

    /// "4 h 05", "35 min", for a book's time in a list.
    static func bookTime(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        let h = minutes / 60, m = minutes % 60
        return h == 0 ? "\(m) min" : String(format: "%d h %02d", h, m)
    }

    /// "7 hours", "1 hour", "7.5 hours".
    static func hours(_ seconds: Double) -> String {
        let h = seconds / 3600
        let number = h == h.rounded() ? String(Int(h)) : String(format: "%.1f", h)
        return h == 1 ? "1 hour" : "\(number) hours"
    }
}
