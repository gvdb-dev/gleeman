import Foundation
import Testing
@testable import GleemanKit

struct BadgesTests {
    func book(_ title: String, hours: Double = 8, narrator: String = "", series: String? = nil, finished: String? = nil) -> Book {
        var b = Book(title: title, author: "", narrator: narrator, files: [BookFile(name: "a.m4b", duration: hours * 3600, fingerprint: title)],
                     chapters: [], hasCover: false, added: .distantPast)
        b.series = series
        if let finished { b.setFinished(true, at: stamp(finished)) }
        return b
    }

    func day(hours: [Int: Double]) -> TimeDay {
        TimeDay(books: [UUID(): hours.values.reduce(0, +)], hours: hours)
    }

    func earned(days: [String: TimeDay] = [:], books: [Book] = [], marks: [Mark] = [], goals: Goals = Goals()) -> [Badge: Date] {
        BadgeRules.earned(days: days, books: books, marks: marks, goals: goals, now: stamp("2026-12-14 12:00"), calendar: calendarUTC)
    }

    @Test func theFirstBookFinishedEarnsFirstBook() {
        let won = earned(books: [book("A", finished: "2026-03-02 10:00"), book("B", finished: "2026-01-02 10:00"), book("C")])
        #expect(won[.firstBook] == stamp("2026-01-02 10:00"))
    }

    @Test func listeningAfterMidnightEarnsNightOwlAndBeforeSixEarlyBird() {
        let won = earned(days: ["2026-12-10": day(hours: [0: 120]), "2026-12-11": day(hours: [5: 90])])
        #expect(won[.nightOwl] != nil && won[.earlyBird] != nil)
        #expect(earned(days: ["2026-12-10": day(hours: [0: 30, 6: 600])]).isEmpty)
    }

    @Test func tenBooksInOneYearButNotAcrossTwo() {
        let ten = (1...10).map { book("B\($0)", finished: "2026-0\(min($0, 9))-1\($0 % 9) 10:00") }
        #expect(earned(books: ten)[.tenBooks] != nil)
        let split = (1...5).map { book("X\($0)", finished: "2025-05-0\($0) 10:00") } + (1...5).map { book("Y\($0)", finished: "2026-05-0\($0) 10:00") }
        #expect(earned(books: split)[.tenBooks] == nil)
    }

    @Test func aHundredMarksEarnsMarginaliaButBinnedOnesDoNotCount() {
        let id = UUID()
        func mark(_ binned: Bool) -> Mark {
            Mark(id: UUID(), book: id, start: 0, end: 30, pressed: 30, text: "", textFrom: .none, note: "", made: stamp("2026-12-01 10:00"),
                 changed: stamp("2026-12-01 10:00"), reviewed: false, binned: binned ? .now : nil)
        }
        #expect(earned(marks: (0..<100).map { _ in mark(false) })[.marginalia] != nil)
        #expect(earned(marks: (0..<99).map { _ in mark(false) } + [mark(true)])[.marginalia] == nil)
    }

    @Test func aTwentyHourBookFinishedEarnsLongHaul() {
        #expect(earned(books: [book("Long", hours: 20, finished: "2026-06-01 10:00")])[.longHaul] != nil)
        #expect(earned(books: [book("Short", hours: 19.5, finished: "2026-06-01 10:00")])[.longHaul] == nil)
    }

    @Test func everyBookOfASeriesFinishedEarnsWholeSeries() {
        let done = [book("1", series: "Epic", finished: "2026-01-01 10:00"), book("2", series: "Epic", finished: "2026-02-01 10:00")]
        #expect(earned(books: done)[.wholeSeries] == stamp("2026-02-01 10:00"))
        #expect(earned(books: done + [book("3", series: "Epic")])[.wholeSeries] == nil)
        #expect(earned(books: [book("Alone", series: "Solo", finished: "2026-01-01 10:00")])[.wholeSeries] == nil)
    }

    @Test func aHundredHoursEarnsHundredHoursAndShowsHowClose() {
        let days = ["2026-12-01": day(hours: [10: 74 * 3600])]
        #expect(earned(days: days)[.hundredHours] == nil)
        #expect(BadgeRules.progress(.hundredHours, days: days, books: [], marks: [], goals: Goals(), now: stamp("2026-12-14 12:00"), calendar: calendarUTC) == 0.74)
    }

    @Test func theYearsBookGoalMetEarnsGoalMet() {
        let goals = Goals(weekSeconds: 3600, yearBooks: 2)
        #expect(earned(books: [book("A", finished: "2026-01-01 10:00"), book("B", finished: "2026-05-01 10:00")], goals: goals)[.goalMet] == stamp("2026-05-01 10:00"))
    }

    @Test func theHiddenOnes() {
        #expect(earned(days: ["2026-12-10": day(hours: [10: 3600, 11: 3600, 12: 3600, 13: 3600, 14: 3600])])[.marathon] != nil)
        #expect(earned(days: ["2026-01-01": day(hours: [10: 600])])[.newYear] != nil)
        let clock = Dictionary(uniqueKeysWithValues: (0..<24).map { ($0, 120.0) })
        #expect(earned(days: ["2026-12-10": day(hours: clock)])[.roundTheClock] != nil)
        let hundred = Dictionary(uniqueKeysWithValues: (0..<100).map { (TimeLog.key(for: stamp("2026-01-01 10:00").addingTimeInterval(Double($0) * 86_400), calendar: calendarUTC), day(hours: [10: 120])) })
        #expect(earned(days: hundred)[.hundredDays] != nil)
        let voices = (1...5).map { book("V\($0)", narrator: "N\($0)", finished: "2026-02-0\($0) 10:00") }
        #expect(earned(books: voices)[.manyVoices] != nil)
        let midnight = Mark(id: UUID(), book: UUID(), start: 0, end: 30, pressed: 30, text: "", textFrom: .none, note: "",
                            made: stamp("2026-12-10 00:00").addingTimeInterval(20), changed: .now, reviewed: false, binned: nil)
        #expect(earned(marks: [midnight])[.midnightMark] != nil)
    }

    @Test func aNarratorWrittenWithASpaceIsStillOneVoice() {
        let voices = (1...4).map { book("V\($0)", narrator: "N\($0)", finished: "2026-02-0\($0) 10:00") } + [book("V5", narrator: "N1 ", finished: "2026-02-05 10:00")]
        #expect(earned(books: voices)[.manyVoices] == nil)
    }

    @Test func thereAreFifteenAndSixAreHidden() {
        #expect(Badge.allCases.count == 15)
        #expect(Badge.allCases.filter(\.hidden).count == 6)
    }
}

struct OddFactsTests {
    let drawn = 6 * 3600.0 + 20 * 60

    @Test func theDrawingsLinesComeOutWordForWord() {
        #expect(OddFacts.line(.heart, seconds: drawn) == "Your heart beat about 27,000 times to a story this week.")
        #expect(OddFacts.line(.bamboo, seconds: drawn) == "A bamboo plant grew 24 cm while you listened. Show-off.")
        #expect(OddFacts.year(seconds: 214 * 3600) == "Your hair grew 3 mm this year. All of it to stories.")
    }

    @Test func eachWeekGetsTheNextFact() {
        #expect(OddFacts.week(seconds: drawn, week: 1) != OddFacts.week(seconds: drawn, week: 2))
        #expect(OddFacts.week(seconds: drawn, week: 3) == OddFacts.week(seconds: drawn, week: 3 + OddFacts.Kind.allCases.count))
    }

    @Test func aMonthsFactUsesTheMonthsTimeAndSaysSo() {
        #expect(OddFacts.line(.heart, seconds: drawn, period: "this month") == "Your heart beat about 27,000 times to a story this month.")
        #expect(OddFacts.week(seconds: 0, week: 5, period: "this month") == "Nothing yet this month. Quill is saving a fact for you.")
    }

    @Test func aYearWithNothingHasAGentleLine() {
        #expect(OddFacts.year(seconds: 0) == "Nothing yet this year. Quill is saving a fact for you.")
    }

    @Test func aWeekWithNothingHasAGentleLine() {
        #expect(OddFacts.week(seconds: 0, week: 5) == "Nothing yet this week. Quill is saving a fact for you.")
    }

    @Test func smallAmountsStillReadWell() {
        #expect(OddFacts.line(.bamboo, seconds: 600) == "A bamboo plant grew 0.6 cm while you listened. Show-off.")
        #expect(OddFacts.line(.paint, seconds: 600) == "Long enough to watch paint start to dry. You chose better.")
    }
}
