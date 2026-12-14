import Foundation
import Testing
@testable import GleemanKit

struct ListeningFiguresTests {
    let a = UUID(), b = UUID()

    func days(_ pairs: [(String, UUID, Double)]) -> [String: TimeDay] {
        var out: [String: TimeDay] = [:]
        for (key, book, seconds) in pairs { out[key, default: TimeDay()].books[book, default: 0] += seconds }
        return out
    }

    @Test func aWeekRunsMondayToSundayWithABarEachDay() {
        let log = days([("2026-12-08", a, 1800), ("2026-12-10", a, 3600), ("2026-12-13", b, 600), ("2026-12-06", a, 900)])
        let week = ListeningFigures.week(of: stamp("2026-12-13 17:00"), days: log, calendar: calendarUTC)
        #expect(week.bars == [0, 1800, 0, 3600, 0, 0, 600])
        #expect(week.total == 6000)
        #expect(week.previous == 900)
        #expect(week.daysListened == 3)
        #expect(week.start == stamp("2026-12-07 00:00"))
    }

    @Test func theAverageIsOverTheDaysSoFar() {
        let log = days([("2026-12-07", a, 3600), ("2026-12-08", a, 3600)])
        let week = ListeningFigures.week(of: stamp("2026-12-08 12:00"), days: log, calendar: calendarUTC)
        #expect(week.average == 3600)
    }

    @Test func booksAreListedMostFirstAndAMinuteOrMore() {
        let log = days([("2026-12-07", a, 1800), ("2026-12-08", b, 3600), ("2026-12-09", UUID(), 30)])
        let week = ListeningFigures.week(of: stamp("2026-12-09 12:00"), days: log, calendar: calendarUTC)
        #expect(week.books.map(\.book) == [b, a])
    }

    @Test func aMonthHasABarForEachOfItsDays() {
        let log = days([("2026-12-01", a, 60), ("2026-12-31", a, 120), ("2026-11-30", a, 500)])
        let month = ListeningFigures.month(of: stamp("2026-12-31 09:00"), days: log, calendar: calendarUTC)
        #expect(month.bars.count == 31)
        #expect(month.bars.first == 60 && month.bars.last == 120)
        #expect(month.previous == 500)
    }

    @Test func aYearHasABarForEachMonth() {
        let log = days([("2026-01-15", a, 100), ("2026-12-14", a, 200), ("2025-06-01", a, 900)])
        let year = ListeningFigures.year(of: stamp("2026-12-14 09:00"), days: log, calendar: calendarUTC)
        #expect(year.bars.count == 12)
        #expect(year.bars[0] == 100 && year.bars[11] == 200)
        #expect(year.total == 300 && year.previous == 900)
    }

    @Test func anEmptyLogGivesNoughtsAndNoTrouble() {
        let week = ListeningFigures.week(of: stamp("2026-12-14 09:00"), days: [:], calendar: calendarUTC)
        #expect(week.total == 0 && week.average == 0 && week.daysListened == 0 && week.books.isEmpty)
    }

    @Test func theWeekGoalIsAFractionThatStopsAtOne() {
        let goals = Goals(weekSeconds: 7 * 3600, yearBooks: 30)
        #expect(goals.weekFraction(6 * 3600 + 1200) > 0.9 && goals.weekFraction(6 * 3600 + 1200) < 0.91)
        #expect(goals.weekFraction(9 * 3600) == 1)
    }

    @Test func theYearGoalSaysHowManyToGoAndHowOften() {
        let goals = Goals(weekSeconds: 7 * 3600, yearBooks: 30)
        #expect(goals.yearLine(finished: 23, on: stamp("2026-12-11 09:00"), calendar: calendarUTC) == "7 to go, about one every 3 days")
        #expect(goals.yearLine(finished: 30, on: stamp("2026-12-11 09:00"), calendar: calendarUTC) == "Goal met")
        #expect(goals.yearLine(finished: 29, on: stamp("2026-12-31 09:00"), calendar: calendarUTC) == "1 to go, today")
        #expect(goals.yearLine(finished: 6, on: stamp("2026-12-14 09:00"), calendar: calendarUTC) == "24 to go, more than one a day")
        #expect(goals.yearLine(finished: 12, on: stamp("2026-12-14 09:00"), calendar: calendarUTC) == "18 to go, about one a day")
    }

    @Test func booksFinishedAreCountedByTheYearTheyWereFinished() {
        var done = Book(title: "Walden", author: "", narrator: "", files: [], chapters: [], hasCover: false, added: .distantPast)
        done.setFinished(true, at: stamp("2026-03-01 10:00"))
        var old = done; old.id = UUID(); old.finishedAt = stamp("2025-03-01 10:00")
        let open = Book(title: "Emma", author: "", narrator: "", files: [], chapters: [], hasCover: false, added: .distantPast)
        let year = ListeningFigures.finished(in: stamp("2026-12-14 10:00"), books: [done, old, open], calendar: calendarUTC)
        #expect(year.map(\.id) == [done.id])
    }
}
