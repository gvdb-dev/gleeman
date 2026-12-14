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
}
