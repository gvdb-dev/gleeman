import Foundation
import Testing
@testable import GleemanKit

/// A calendar fixed to UTC, weeks from Monday, so the tests read the same anywhere.
let calendarUTC: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    c.firstWeekday = 2
    return c
}()

/// A moment in UTC, as "2026-12-14 17:12".
func stamp(_ text: String) -> Date {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "UTC")
    f.dateFormat = "yyyy-MM-dd HH:mm"
    return f.date(from: text)!
}

struct TimeLogTests {
    @Test func aStretchInsideOneHourLandsOnItsDayAndHour() async throws {
        let log = TimeLog(folder: try emptyFolder()), book = UUID()
        try await log.add(seconds: 600, book: book, endingAt: stamp("2026-12-14 17:20"), calendar: calendarUTC)
        let day = try #require(await log.days()["2026-12-14"])
        #expect(day.books[book] == 600)
        #expect(day.hours[17] == 600)
        #expect(day.total == 600)
    }

    @Test func aStretchOverMidnightIsSplitBetweenTwoDays() async throws {
        let log = TimeLog(folder: try emptyFolder()), book = UUID()
        try await log.add(seconds: 1800, book: book, endingAt: stamp("2026-12-15 00:10"), calendar: calendarUTC)
        let days = await log.days()
        #expect(days["2026-12-14"]?.hours[23] == 1200)
        #expect(days["2026-12-15"]?.hours[0] == 600)
        #expect(days["2026-12-14"]?.books[book] == 1200)
    }

    @Test func timeAddsUpAcrossStretches() async throws {
        let log = TimeLog(folder: try emptyFolder()), book = UUID()
        try await log.add(seconds: 60, book: book, endingAt: stamp("2026-12-14 10:01"), calendar: calendarUTC)
        try await log.add(seconds: 60, book: book, endingAt: stamp("2026-12-14 10:05"), calendar: calendarUTC)
        #expect(await log.days()["2026-12-14"]?.books[book] == 120)
    }

    @Test func theLogIsThereWhenOpenedAgain() async throws {
        let folder = try emptyFolder(), book = UUID()
        try await TimeLog(folder: folder).add(seconds: 90, book: book, endingAt: stamp("2026-12-14 10:01"), calendar: calendarUTC)
        #expect(await TimeLog(folder: folder).days()["2026-12-14"]?.books[book] == 90)
    }

    @Test func nothingOrLessThanNothingAddsNothing() async throws {
        let log = TimeLog(folder: try emptyFolder())
        try await log.add(seconds: 0, book: UUID(), endingAt: stamp("2026-12-14 10:01"), calendar: calendarUTC)
        try await log.add(seconds: -50, book: UUID(), endingAt: stamp("2026-12-14 10:01"), calendar: calendarUTC)
        #expect(await log.days().isEmpty)
    }

    @Test func aStretchLongerThanADayIsNotBelieved() async throws {
        // A clock moved by hours must not invent a day of listening.
        let log = TimeLog(folder: try emptyFolder())
        try await log.add(seconds: 90_000, book: UUID(), endingAt: stamp("2026-12-14 10:01"), calendar: calendarUTC)
        #expect(await log.days().isEmpty)
    }

    @Test func theSpeedListenedAtIsKept() async throws {
        let folder = try emptyFolder(), log = TimeLog(folder: folder), book = UUID()
        try await log.add(seconds: 60, book: book, speed: 1.5, endingAt: stamp("2026-12-14 10:01"), calendar: calendarUTC)
        try await log.add(seconds: 30, book: book, speed: 1.5, endingAt: stamp("2026-12-14 10:05"), calendar: calendarUTC)
        try await log.add(seconds: 45, book: book, speed: 1.15, endingAt: stamp("2026-12-14 10:09"), calendar: calendarUTC)
        #expect(await TimeLog(folder: folder).days()["2026-12-14"]?.speeds == [150: 90, 115: 45])
    }

    @Test func theTimeZoneListenedInIsKept() async throws {
        let log = TimeLog(folder: try emptyFolder()), book = UUID()
        var tokyo = calendarUTC
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        // Both are on the 14th where the listener was.
        try await log.add(seconds: 60, book: book, endingAt: stamp("2026-12-14 10:01"), calendar: calendarUTC)
        try await log.add(seconds: 90, book: book, endingAt: stamp("2026-12-14 12:01"), calendar: tokyo)
        #expect(await log.days()["2026-12-14"]?.zones == [calendarUTC.timeZone.identifier: 60, "Asia/Tokyo": 90])
    }

    @Test func daysWrittenBeforeSpeedsWereKeptAreRead() throws {
        struct Before: Codable { var books: [UUID: Double]; var hours: [Int: Double] }
        let book = UUID(), old = try JSONEncoder().encode(Before(books: [book: 60], hours: [10: 60]))
        let day = try JSONDecoder().decode(TimeDay.self, from: old)
        #expect(day == TimeDay(books: [book: 60], hours: [10: 60]))
        #expect(day.speeds.isEmpty && day.zones.isEmpty)
    }
}
