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

    /// A Mac or another player said it was finished. That is not a book finished in Gleeman.
    func elsewhere(_ title: String, hours: Double = 8, narrator: String = "", series: String? = nil, at: String) -> Book {
        var b = book(title, hours: hours, narrator: narrator, series: series)
        b.take(finished: true, at: stamp(at))
        return b
    }

    @Test func aBookFinishedElsewhereEarnsNothing() {
        #expect(earned(books: [elsewhere("A", hours: 21, at: "2026-12-05 00:25")]).isEmpty)
        let ten = (1...9).map { elsewhere("B\($0)", narrator: "N\($0)", at: "2026-05-0\($0) 10:00") } + [book("C", narrator: "N", finished: "2026-06-01 10:00")]
        let won = earned(books: ten, goals: Goals(weekSeconds: 0, yearBooks: 5))
        #expect(won == [.firstBook: stamp("2026-06-01 10:00")], "only the one finished here counts")
        #expect(BadgeRules.progress(.tenBooks, days: [:], books: ten, marks: [], goals: Goals(), now: stamp("2026-12-14 12:00"), calendar: calendarUTC) == 0.1)
        let series = [book("1", series: "Epic", finished: "2026-01-01 10:00"), elsewhere("2", series: "Epic", at: "2026-02-01 10:00")]
        #expect(earned(books: series)[.wholeSeries] == nil)
    }

    @Test func finishingItHereAfterwardsCountsOnce() {
        var b = elsewhere("A", at: "2026-06-01 10:00")
        b.played(from: 0, at: stamp("2026-07-01 10:00"))
        #expect(earned(books: [b]).isEmpty)
        b.setFinished(true, at: stamp("2026-07-09 10:00"))
        let won = earned(books: [b])
        #expect(won[.firstBook] == stamp("2026-07-09 10:00") && won[.reReader] == nil, "the first time it was finished here")
    }

    /// Before it was kept where a book was finished: one from a server or a folder that was never played here.
    private func old(_ link: Bool = true, played: Date? = nil) -> Book {
        var b = book("Old", finished: "2026-12-05 00:25")
        b.finishedHere = nil
        b.lastPlayed = played
        if link { b.link = BookLink(folder: UUID(), path: "5") }
        return b
    }

    @Test func oneFromBeforeCountsUnlessItWasNeverPlayedHere() {
        #expect(earned(books: [old()]).isEmpty)
        #expect(earned(books: [old(played: stamp("2026-12-04 10:00"))])[.firstBook] != nil)
        #expect(earned(books: [old(false)])[.firstBook] != nil, "a file added by hand and marked by hand")
        var played = old()
        played.played(from: 0, at: stamp("2026-12-10 10:00"))
        played.setFinished(true, at: stamp("2026-12-12 10:00"))
        #expect(earned(books: [played])[.reReader] == nil)
    }

    @Test func aBadgeGivenForABookFinishedElsewhereIsTakenBack() {
        let given = [Badge.firstBook: stamp("2026-12-05 00:25"), .nightOwl: stamp("2026-12-05 00:25")]
        #expect(BadgeRules.mistaken(given, won: [:], books: [old()]) == [.firstBook])
        var unmarked = old()
        unmarked.setFinished(false, at: stamp("2026-12-31 18:30"))
        #expect(BadgeRules.mistaken(given, won: [:], books: [unmarked]) == [.firstBook], "marked as not started before this came")
        #expect(BadgeRules.mistaken(given, won: [.firstBook: stamp("2026-12-01 10:00")], books: [old()]).isEmpty, "earned another way")
        #expect(BadgeRules.mistaken(given, won: [:], books: []).isEmpty, "a book that was removed keeps its badge")
        #expect(BadgeRules.mistaken(given, won: [:], books: [old(played: stamp("2026-12-04 10:00"))]).isEmpty)
        // Finished here, and later once more on the Mac.
        var both = book("Both", finished: "2026-12-05 00:25")
        both.played(from: 0, at: stamp("2026-12-06 10:00"))
        both.take(finished: true, at: stamp("2026-12-20 10:00"))
        #expect(BadgeRules.mistaken(given, won: earned(books: [both]), books: [both]).isEmpty)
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

    @Test func thereAreTwentyTwoAndTenAreHidden() {
        #expect(Badge.allCases.count == 22)
        #expect(Badge.allCases.filter(\.hidden) == [.marathon, .ultraMarathon, .roundTheClock, .newYear, .christmas, .midnightMark, .hundredDays, .manyVoices, .witchingHour, .timeTraveler])
    }

    @Test func fifteenHoursInOneDayEarnsUltraMarathon() {
        func clock(_ n: Int) -> [Int: Double] { Dictionary(uniqueKeysWithValues: (0..<n).map { ($0 + 6, 3600.0) }) }
        #expect(earned(days: ["2026-12-10": day(hours: clock(14))])[.ultraMarathon] == nil)
        let won = earned(days: ["2026-12-10": day(hours: clock(15))])
        #expect(won[.ultraMarathon] == stamp("2026-12-10 00:00"))
        #expect(won[.marathon] != nil)
    }

    @Test func listeningOnThe25thOfDecemberEarnsChristmas() {
        #expect(earned(days: ["2026-12-25": day(hours: [10: 90])])[.christmas] != nil)
        #expect(earned(days: ["2026-12-25": day(hours: [10: 30]), "2026-12-24": day(hours: [10: 600]), "2026-11-25": day(hours: [10: 600])])[.christmas] == nil)
    }

    @Test func tenHoursFromFridayAtFiveToSundayEarnsWeekendWarrior() {
        // 11 December 2026 is a Friday.
        let won = earned(days: ["2026-12-11": day(hours: [17: 3600, 18: 3600]), "2026-12-12": day(hours: [10: 14_400]), "2026-12-13": day(hours: [10: 14_400])])
        #expect(won[.weekendWarrior] == stamp("2026-12-13 00:00"))
        // Before five on Friday, and Monday, are not the weekend.
        #expect(earned(days: ["2026-12-11": day(hours: [16: 3600, 17: 3600]), "2026-12-12": day(hours: [10: 14_400]), "2026-12-13": day(hours: [10: 14_400]), "2026-12-14": day(hours: [10: 3600])])[.weekendWarrior] == nil)
        // Nor do two weekends add up.
        #expect(earned(days: ["2026-12-05": day(hours: [10: 18_000]), "2026-12-12": day(hours: [10: 18_000])])[.weekendWarrior] == nil)
        // A Sunday alone will do.
        #expect(earned(days: ["2026-12-13": day(hours: [10: 36_000])])[.weekendWarrior] != nil)
    }

    @Test func threeSpeedsInOneWeekEarnGoldilocks() {
        func at(_ speeds: [Int: Double]) -> TimeDay { TimeDay(books: [UUID(): 600], hours: [10: 600], speeds: speeds) }
        // Monday 7 to Sunday 13 December 2026.
        let won = earned(days: ["2026-12-07": at([100: 300]), "2026-12-09": at([150: 60]), "2026-12-13": at([250: 90])])
        #expect(won[.goldilocks] == stamp("2026-12-13 00:00"))
        // Sunday and the Monday after are two weeks.
        #expect(earned(days: ["2026-12-13": at([100: 300, 150: 300]), "2026-12-14": at([200: 300])])[.goldilocks] == nil)
        // A speed passed through is not listened at, and 1.45 is not 1.5.
        #expect(earned(days: ["2026-12-07": at([100: 300, 150: 20, 200: 300])])[.goldilocks] == nil)
        #expect(earned(days: ["2026-12-07": at([100: 300, 145: 300, 200: 300])])[.goldilocks] == nil)
    }

    @Test func twoTimeZonesInOneDayEarnTimeTraveler() {
        func at(_ zones: [String: Double]) -> TimeDay { TimeDay(books: [UUID(): 600], hours: [10: 600], zones: zones) }
        #expect(earned(days: ["2026-12-10": at(["Europe/London": 300, "America/New_York": 60])])[.timeTraveler] == stamp("2026-12-10 00:00"))
        // Two names for the same time, a moment in one, or one each day, are not.
        #expect(earned(days: ["2026-12-10": at(["Europe/London": 300, "Europe/Dublin": 300])])[.timeTraveler] == nil)
        #expect(earned(days: ["2026-12-10": at(["Europe/London": 300, "America/New_York": 20])])[.timeTraveler] == nil)
        #expect(earned(days: ["2026-12-10": at(["Europe/London": 300]), "2026-12-11": at(["America/New_York": 300])])[.timeTraveler] == nil)
    }

    @Test func aNewBookStartedInTheHourOfThreeEarnsWitchingHour() {
        func started(_ text: String, from place: Double = 0) -> Book {
            var b = book("New")
            b.played(from: place, at: stamp(text))
            return b
        }
        #expect(earned(books: [started("2026-12-10 03:59")])[.witchingHour] == stamp("2026-12-10 03:59"))
        #expect(earned(books: [started("2026-12-10 04:00")])[.witchingHour] == nil)
        // One under way elsewhere is not new.
        #expect(earned(books: [started("2026-12-10 03:10", from: 5000)])[.witchingHour] == nil)
        var later = started("2026-12-09 20:00")
        later.played(from: 0, at: stamp("2026-12-10 03:10"))
        #expect(earned(books: [later])[.witchingHour] == nil)
    }

    @Test func theSameBookStartedAndFinishedTwiceEarnsReReader() {
        var b = book("Again")
        b.played(from: 0, at: stamp("2026-01-01 10:00"))
        b.setFinished(true, at: stamp("2026-01-05 10:00"))
        #expect(earned(books: [b])[.reReader] == nil)
        // Its last minutes heard once more are not a second time.
        b.played(from: 8 * 3600 - 60, at: stamp("2026-01-05 10:05"))
        b.setFinished(true, at: stamp("2026-01-05 10:06"))
        #expect(earned(books: [b])[.reReader] == nil)
        // Nor is the switch in its menu, off and on.
        b.setFinished(false, at: stamp("2026-01-06 10:00"))
        b.setFinished(true, at: stamp("2026-01-06 10:01"))
        #expect(earned(books: [b])[.reReader] == nil)
        b.played(from: 0, at: stamp("2026-06-01 10:00"))
        b.played(from: 9000, at: stamp("2026-06-02 10:00"))
        #expect(earned(books: [b])[.reReader] == nil)
        b.setFinished(true, at: stamp("2026-06-05 10:00"))
        #expect(earned(books: [b])[.reReader] == stamp("2026-06-05 10:00"))
    }

    @Test func aBookFinishedBeforeFinishesWereCountedHasItsFirst() throws {
        var old = book("Old")
        (old.finished, old.finishedAt, old.lastPlayed) = (true, stamp("2026-01-05 10:00"), stamp("2026-01-05 09:00"))
        var b = try JSONDecoder().decode(Book.self, from: JSONEncoder().encode(old))
        b.played(from: 0, at: stamp("2026-06-01 10:00"))
        var onTheMac = b
        b.setFinished(true, at: stamp("2026-06-05 10:00"))
        #expect(earned(books: [b])[.reReader] == stamp("2026-06-05 10:00"))
        #expect(b.firstPlayed == nil)
        onTheMac.take(finished: true, at: stamp("2026-06-05 10:00"))
        #expect(earned(books: [onTheMac])[.reReader] == nil)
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
