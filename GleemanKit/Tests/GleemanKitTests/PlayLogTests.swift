import Foundation
import Testing
@testable import GleemanKit

private let noon = Date(timeIntervalSinceReferenceDate: 800_000_000)
private let chapters = [Chapter(title: "Economy", start: 0), Chapter(title: "Sounds", start: 1000), Chapter(title: "Solitude", start: 3290), Chapter(title: "Visitors", start: 4910)]

private var calendar: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/London")!
    return c
}
private let british = Locale(identifier: "en_GB")

/// A moment on 15 December 2026, London time.
private func at(_ hour: Int, _ minute: Int, day: Int = 15) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

@Suite struct PlayLogTests {
    @Test func aStretchIsKeptWhenItStops() {
        var log = PlayLog()
        log.started(at: 600, now: noon, car: false)
        log.reached(800, now: noon + 200)
        log.stopped(at: 800, now: noon + 200)
        #expect(log.visits.count == 1)
        let v = log.visits[0]
        #expect(v.kind == .played && v.from == 600 && v.to == 800 && v.began == noon && v.ended == noon + 200 && !v.quiet)
        #expect(log.open == nil)
    }

    @Test func aBlipIsNotKept() {
        var log = PlayLog()
        log.started(at: 600, now: noon, car: false)
        log.stopped(at: 603, now: noon + 3)
        #expect(log.visits.isEmpty)
    }

    @Test func aJumpWhilePlayingClosesTheStretchAndOpensAnother() {
        var log = PlayLog()
        log.started(at: 3290, now: noon, car: false)
        log.reached(3542, now: noon + 252)
        log.jumped(from: 3542, to: 5100, now: noon + 252, playing: true, car: false)
        #expect(log.visits.map(\.kind) == [.played, .jumped])
        #expect(log.visits[0].from == 3290 && log.visits[0].to == 3542)
        #expect(log.visits[1].from == 3542 && log.visits[1].to == 5100)
        #expect(log.open?.from == 5100)
    }

    @Test func aJumpWhilePausedIsAJumpAlone() {
        var log = PlayLog()
        log.jumped(from: 3542, to: 5100, now: noon, playing: false, car: false)
        #expect(log.visits.map(\.kind) == [.jumped])
        #expect(log.open == nil)
    }

    @Test func aSmallMoveIsNotAJump() {
        var log = PlayLog()
        log.started(at: 3500, now: noon, car: false)
        log.jumped(from: 3542, to: 3590, now: noon + 42, playing: true, car: false)
        log.reached(3600, now: noon + 52)
        #expect(log.visits.isEmpty)
        #expect(log.open?.from == 3500 && log.open?.to == 3600)
    }

    @Test func aLongUntouchedStretchIsQuiet() {
        var log = PlayLog()
        log.started(at: 2290, now: noon, car: false)
        log.touched(at: 2300, now: noon + 60)
        log.reached(3290, now: noon + 1860)
        log.stopped(at: 3290, now: noon + 1860)
        #expect(log.visits[0].quietFrom == 2300)
        #expect(log.visits[0].target == 2300)
    }

    @Test func aTouchedStretchIsNotQuiet() {
        var log = PlayLog()
        log.started(at: 2290, now: noon, car: false)
        log.touched(at: 3200, now: noon + 1700)
        log.stopped(at: 3290, now: noon + 1860)
        #expect(!log.visits[0].quiet)
        #expect(log.visits[0].target == 2290)
    }

    @Test func aJumpGoesBackToWhereItLeft() {
        var log = PlayLog()
        log.jumped(from: 3542, to: 5100, now: noon, playing: false, car: false)
        #expect(log.visits[0].target == 3542)
    }

    @Test func oldVisitsArePruned() {
        var log = PlayLog()
        let old = noon - 31 * 86_400
        log.started(at: 0, now: old, car: false)
        log.stopped(at: 100, now: old + 100)
        log.started(at: 200, now: noon - 100, car: false)
        log.stopped(at: 300, now: noon)
        #expect(log.newest(nil, now: noon).map(\.from) == [200])
        log.prune(now: noon)
        #expect(log.visits.map(\.from) == [200])
    }

    @Test func pruningKeepsTheNewestPlayedStretchHoweverOld() {
        var log = PlayLog()
        let old = noon - 60 * 86_400
        log.started(at: 0, now: old, car: false)
        log.stopped(at: 100, now: old + 100)
        log.started(at: 500, now: old + 200, car: false)
        log.stopped(at: 900, now: old + 600)
        log.jumped(from: 900, to: 4000, now: old + 700, playing: false, car: false)
        log.prune(now: noon)
        // The last session, two months ago, stays for the catch-up; the older stretch and the jump go.
        #expect(log.visits.map(\.from) == [500])
        #expect(log.visits.first?.kind == .played)
        // A newer stretch within the 30 days takes its place as the one kept.
        log.started(at: 4000, now: noon - 100, car: false)
        log.stopped(at: 4100, now: noon)
        log.prune(now: noon)
        #expect(log.visits.map(\.from) == [4000])
    }

    @Test func newestPutsThePlayingStretchFirst() {
        var log = PlayLog()
        log.started(at: 0, now: noon, car: false)
        log.stopped(at: 100, now: noon + 100)
        log.started(at: 200, now: noon + 200, car: false)
        log.stopped(at: 300, now: noon + 300)
        log.started(at: 400, now: noon + 400, car: false)
        #expect(log.newest(3, now: noon + 500).map(\.from) == [400, 200, 0])
        #expect(log.newest(2, now: noon + 500).map(\.from) == [400, 200])
    }

    @Test func aBackwardClockIsClamped() {
        var log = PlayLog()
        log.started(at: 0, now: noon, car: false)
        log.reached(100, now: noon + 30)
        log.stopped(at: 100, now: noon - 50)
        #expect(log.visits.count == 1 && log.visits[0].ended == noon + 30)
        #expect(log.visits[0].began <= log.visits[0].ended)
    }

    @Test func aSkipBackDoesNotLoseTheStretch() {
        var log = PlayLog()
        log.started(at: 600, now: noon, car: false)
        log.reached(620, now: noon + 20)
        log.reached(592, now: noon + 22)
        log.stopped(at: 598, now: noon + 28)
        #expect(log.visits.count == 1)
    }

    @Test func aStaleTickAfterAJumpIsIgnored() {
        var log = PlayLog()
        log.started(at: 3500, now: noon, car: false)
        log.jumped(from: 3542, to: 5100, now: noon + 42, playing: true, car: false)
        log.reached(3542.5, now: noon + 42.4)
        #expect(log.open?.to == 5100)
        log.reached(5102, now: noon + 44)
        #expect(log.open?.to == 5102)
    }

    @Test func joinedBooksKeepEveryPartsLog() {
        var one = PlayLog(), two = PlayLog()
        one.started(at: 0, now: noon, car: false)
        one.stopped(at: 100, now: noon + 100)
        two.started(at: 10, now: noon + 200, car: false)
        two.stopped(at: 60, now: noon + 250)
        let joined = PlayLog.joined([(one, 0), (two, 1000)])
        #expect(joined.visits.map { $0.from } == [0, 1010])
        #expect(joined.visits.map { $0.to } == [100, 1060])
        #expect(joined.open == nil)
    }

    @Test func theStoreKeepsALogAcrossLaunches() async throws {
        let folder = try emptyFolder(), book = UUID()
        var log = PlayLog()
        log.started(at: 0, now: noon, car: true)
        log.reached(100, now: noon + 100)
        try await PlayLogStore(folder: folder).save(log, for: book)
        let read = await PlayLogStore(folder: folder).log(for: book)
        #expect(read == log)
        #expect(await PlayLogStore(folder: folder).log(for: UUID()) == PlayLog())
    }
}

@Suite struct PlayLogWordsTests {
    private func visit(_ kind: Visit.Kind, _ from: Double, _ to: Double, began: Date = at(22, 5), ended: Date = at(22, 41), quietFrom: Double? = nil, car: Bool = false) -> Visit {
        Visit(kind: kind, from: from, to: to, began: began, ended: ended, quietFrom: quietFrom, car: car)
    }

    @Test func titles() {
        #expect(visitTitle(visit(.jumped, 3542, 5100), chapters: chapters, bookTitle: "Walden") == "Jumped from Solitude 4:12")
        #expect(visitTitle(visit(.played, 3290, 3542), chapters: chapters, bookTitle: "Walden") == "Solitude 0:00 to 4:12")
        #expect(visitTitle(visit(.played, 3280, 3290), chapters: chapters, bookTitle: "Walden") == "Sounds 38:00 to Solitude 0:00")
        #expect(visitTitle(visit(.played, 3290, 3542), chapters: [Chapter(title: "Walden", start: 0)], bookTitle: "Walden") == "54:50 to 59:02")
        #expect(visitTitle(visit(.played, 0, 252), chapters: [], bookTitle: "Walden") == "0:00 to 4:12")
    }

    @Test func details() {
        #expect(visitDetail(visit(.jumped, 3542, 5100, began: at(22, 41), ended: at(22, 41)), chapters: chapters, bookTitle: "Walden", calendar: calendar, locale: british) == "22:41 · to Visitors 3:10")
        #expect(visitDetail(visit(.played, 3290, 3542), chapters: chapters, bookTitle: "Walden", calendar: calendar, locale: british) == "22:05 to 22:41 · 36 min")
        #expect(visitDetail(visit(.played, 2280, 3290, began: at(23, 2), ended: at(0, 15, day: 16), quietFrom: 2280), chapters: chapters, bookTitle: "Walden", calendar: calendar, locale: british) == "23:02 to 00:15 · played on, nothing touched")
        #expect(visitDetail(visit(.played, 1000, 2110, began: at(8, 12), ended: at(8, 31), car: true), chapters: chapters, bookTitle: "Walden", calendar: calendar, locale: british) == "08:12 to 08:31 · 19 min · in the car")
        #expect(visitDetail(visit(.played, 0, 4400, began: at(8, 0), ended: at(9, 12)), chapters: chapters, bookTitle: "Walden", calendar: calendar, locale: british) == "08:00 to 09:12 · 1 h 12 min")
    }

    @Test func days() {
        let now = at(22, 50)
        #expect(visitDay(at(22, 41), now: now, calendar: calendar, locale: british) == "Tonight")
        #expect(visitDay(at(9, 0), now: now, calendar: calendar, locale: british) == "Today")
        #expect(visitDay(at(23, 2, day: 14), now: now, calendar: calendar, locale: british) == "Yesterday")
        #expect(visitDay(at(17, 40, day: 13), now: now, calendar: calendar, locale: british) == "Sunday")
        #expect(visitDay(at(17, 40, day: 3), now: now, calendar: calendar, locale: british) == "3 December")
    }

    @Test func targets() {
        #expect(visitTarget(visit(.jumped, 3542, 5100), chapters: chapters) == "4:12")
        #expect(visitTarget(visit(.played, 2280, 3290, quietFrom: 2290), chapters: chapters) == "21:30")
        #expect(visitTarget(visit(.played, 3290, 3542), chapters: []) == "54:50")
    }
}
