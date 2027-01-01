import Foundation
import Testing
@testable import GleemanKit

private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Singapore")!; return c }
private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

@Suite struct NightHoursTests {
    private let night = NightHours(from: 22, to: 6)

    @Test func theNightRunsOverMidnight() {
        #expect(night.start(at: at(30, 23), calendar: calendar) == at(30, 22))
        #expect(night.start(at: at(31, 3), calendar: calendar) == at(30, 22))
        #expect(night.start(at: at(30, 22), calendar: calendar) == at(30, 22))
        #expect(night.start(at: at(31, 6), calendar: calendar) == nil)
        #expect(night.start(at: at(30, 14), calendar: calendar) == nil)
    }

    @Test func aNightInsideOneDayWorksToo() {
        let late = NightHours(from: 0, to: 7)
        #expect(late.start(at: at(30, 2), calendar: calendar) == at(30, 0))
        #expect(late.start(at: at(30, 23), calendar: calendar) == nil)
    }

    @Test func itIsSavedAsTwoHoursAndAnythingElseIsTheUsual() {
        #expect(NightHours(saved: "21-7") == NightHours(from: 21, to: 7))
        #expect(NightHours(saved: "21-7").saved == "21-7")
        for bad in ["", "22", "a-b", "25-6", "7-7", "-1-6"] { #expect(NightHours(saved: bad) == .usual) }
    }
}

@Suite struct SleepAgainTests {
    private func again(now: Date, stopped: Date? = nil, atNight: Bool = true, off: Date? = nil, byItself: Bool = false, car: Bool = false) -> Bool {
        sleepsAgain(now: now, stopped: stopped, atNight: atNight, hours: .usual, turnedOff: off, byItself: byItself, car: car, calendar: calendar)
    }

    @Test func soonAfterItStoppedTheBookTheTimerRunsAgainByDayAndNight() {
        #expect(again(now: at(30, 14, 1), stopped: at(30, 14), atNight: false))
        #expect(!again(now: at(30, 14, 2), stopped: at(30, 14), atNight: false))
        #expect(!again(now: at(30, 14, 5), stopped: at(30, 14)))
    }

    @Test func turnedOffSoonAfterItStoppedTheBookItStaysOff() {
        #expect(!again(now: at(30, 23, 1), stopped: at(30, 23), off: at(30, 23, 0).addingTimeInterval(20)))
        // Turned off before that timer was started, it is an older wish.
        #expect(again(now: at(30, 23, 1), stopped: at(30, 23), off: at(30, 22, 15)))
    }

    @Test func atNightAnyPlayStartsItHoweverLongAfter() {
        #expect(again(now: at(31, 3), stopped: at(30, 23)))
        #expect(again(now: at(30, 22, 30)))
        #expect(!again(now: at(31, 3), stopped: at(30, 23), atNight: false))
        #expect(!again(now: at(30, 21, 59)))
    }

    @Test func turnedOffByHandItStaysOffUntilTheNextNight() {
        #expect(!again(now: at(31, 3), off: at(30, 23)))
        #expect(again(now: at(31, 23), off: at(30, 23)))
        // Turned off in the afternoon says nothing about the night.
        #expect(again(now: at(30, 23), off: at(30, 15)))
    }

    /// A call that ends, or the next book, is nobody pressing play; and someone driving at night is not going to sleep.
    @Test func onlyAPressOfPlayAndNeverInTheCar() {
        #expect(!again(now: at(31, 3), byItself: true))
        #expect(!again(now: at(31, 3), car: true))
    }
}

@Suite struct ShakeTests {
    /// Samples at 50 a second, `g` the force felt.
    private func feel(_ finder: inout ShakeFinder, _ forces: [Double], from: Double = 0) -> Bool {
        var found = false
        for (i, g) in forces.enumerated() where finder.felt(x: 0, y: 0, z: g, at: from + Double(i) / 50) { found = true }
        return found
    }
    private func swings(_ count: Int, force: Double, samples: Int = 6) -> [Double] {
        (0..<count).flatMap { n in Array(repeating: n.isMultiple(of: 2) ? 1 + force : 1 - force, count: samples) }
    }

    @Test func aShakeIsSeveralHardSwings() {
        var finder = ShakeFinder()
        #expect(feel(&finder, swings(6, force: 1.6)))
    }

    @Test func lyingStillTurningOverOrOneKnockIsNotAShake() {
        var still = ShakeFinder(), over = ShakeFinder(), knock = ShakeFinder()
        #expect(!feel(&still, Array(repeating: 1, count: 500)))
        #expect(!feel(&over, swings(12, force: 0.5, samples: 20)))
        #expect(!feel(&knock, [1, 1, 4.5, -2, 1, 1] + Array(repeating: 1, count: 100)))
    }

    @Test func swingsFarApartDoNotAddUp() {
        var finder = ShakeFinder()
        for n in 0..<6 { #expect(!feel(&finder, [2.8, 2.8, 2.8, 1, 1], from: Double(n) * 2)) }
    }

    @Test func oneShakeIsFoundOnce() {
        var finder = ShakeFinder(), found = 0
        for (i, g) in swings(10, force: 1.6).enumerated() where finder.felt(x: 0, y: 0, z: g, at: Double(i) / 50) { found += 1 }
        #expect(found == 1)
    }
}

@Suite struct MorningTests {
    private let chapters = [Chapter(title: "Sounds", start: 0), Chapter(title: "Solitude", start: 2700)]
    /// Set at 23:48 at 1000 s in, stopped by the timer at 00:03, at 1x.
    private func night(minutes: Double = 15, byTimer: Bool = true, speed: Double = 1) -> PlayLog {
        var log = PlayLog()
        let begin = at(30, 23, 40), touch = at(30, 23, 48), end = touch + minutes * 60
        log.started(at: 1000 - 480 * speed, now: begin, car: false)
        log.reached(1000, now: touch)
        log.touched(at: 1000, now: touch)
        log.reached(1000 + minutes * 60 * speed, now: end)
        if byTimer { log.timerStops() }
        log.stopped(at: 1000 + minutes * 60 * speed, now: end)
        return log
    }

    @Test func aShortTimerKeepsTheLastTouchAndItsTime() throws {
        let visit = try #require(night().visits.last)
        #expect(visit.byTimer == true)
        #expect(visit.touch == 1000 && visit.touchedAt == at(30, 23, 48))
        // The moon in Where you've been is for half an hour untouched, as before.
        #expect(visit.quietFrom == nil)
        #expect(night(minutes: 40).visits.last?.quietFrom == 1000)
    }

    @Test func stoppedByHandKeepsNoTouch() throws {
        let visit = try #require(night(byTimer: false).visits.last)
        #expect(visit.byTimer == nil && visit.touch == nil && visit.touchedAt == nil)
    }

    @Test func theTimersWordIsForOneStretchOnly() throws {
        var log = night()
        log.started(at: 1900, now: at(31, 8), car: false)
        log.stopped(at: 1960, now: at(31, 8, 1))
        #expect(log.visits.last?.byTimer == nil)
    }

    @Test func aLogFromAnOlderVersionStillOpens() throws {
        let old = #"{"visits":[{"id":"\#(UUID().uuidString)","kind":"played","from":0,"to":60,"began":0,"ended":60,"car":false}]}"#
        let log = try JSONDecoder().decode(PlayLog.self, from: Data(old.utf8))
        #expect(log.visits.count == 1 && log.visits[0].byTimer == nil)
    }

    @Test func itSurvivesBeingSavedOvernight() throws {
        let log = try JSONDecoder().decode(PlayLog.self, from: JSONEncoder().encode(night()))
        #expect(Morning(log: log, place: 1900, now: at(31, 7)) != nil)
    }

    @Test func joinedBooksMoveTheTouchAlong() {
        let whole = PlayLog.joined([(PlayLog(), 0), (night(), 5000)])
        #expect(whole.visits.last?.touch == 6000)
    }

    /// After a call the book goes on by itself: the last touch is still the one before the call.
    @Test func goingOnByItselfIsNotATouch() throws {
        var log = PlayLog()
        log.started(at: 100, now: at(30, 23), car: false)
        log.stopped(at: 160, now: at(30, 23, 1))
        log.started(at: 160, now: at(30, 23, 5), car: false, byHand: false)
        log.timerStops()
        log.stopped(at: 760, now: at(30, 23, 15))
        #expect(log.visits.last?.touch == 100 && log.visits.last?.touchedAt == at(30, 23))
        // The next book by itself: nobody touched this one at all.
        var next = PlayLog()
        next.started(at: 0, now: at(30, 23), car: false, byHand: false)
        next.timerStops()
        next.stopped(at: 900, now: at(30, 23, 15))
        #expect(next.visits.last?.byTimer == true && next.visits.last?.touch == nil)
    }

    @Test func aTouchFromAnotherDayIsNotThisNights() {
        var log = PlayLog()
        log.started(at: 0, now: at(20, 9), car: false)
        log.stopped(at: 600, now: at(20, 9, 10))
        log.started(at: 600, now: at(30, 23), car: false, byHand: false)
        log.timerStops()
        log.stopped(at: 1500, now: at(30, 23, 15))
        #expect(log.visits.last?.byTimer == true && log.visits.last?.touch == nil)
    }

    @Test func theCardIsForTheMorningAfterTheTimer() throws {
        let morning = try #require(Morning(log: night(), place: 1900, now: at(31, 7)))
        #expect(morning.from == 1000 && morning.began == at(30, 23, 48) && morning.to == 1900 && morning.touched)
        #expect(Morning(log: night(), place: 1900, now: at(31, 1, 2)) == nil)
        #expect(Morning(log: night(), place: 1900, now: at(31, 1, 4)) != nil)
        #expect(Morning(log: night(), place: 1900, now: at(32, 0, 4)) == nil)
        #expect(Morning(log: night(byTimer: false), place: 1900, now: at(31, 7)) == nil)
    }

    @Test func noCardOnceTheBookHasMovedOnOrWhenHardlyAnythingWasPlayed() {
        #expect(Morning(log: night(), place: 4000, now: at(31, 7)) == nil)
        var played = night()
        played.started(at: 1900, now: at(31, 6), car: false)
        played.stopped(at: 1960, now: at(31, 6, 1))
        #expect(Morning(log: played, place: 1960, now: at(31, 7)) == nil)
        var jumped = night()
        jumped.jumped(from: 1900, to: 1000, now: at(31, 6), playing: false, car: false)
        #expect(Morning(log: jumped, place: 1900, now: at(31, 7)) == nil)
        #expect(Morning(log: night(minutes: 1.5), place: 1090, now: at(31, 7)) == nil)
    }

    @Test func theClockTimesFollowTheSpeed() throws {
        let morning = try #require(Morning(log: night(speed: 0.9), place: 1810, now: at(31, 7)))
        #expect(abs(morning.time(at: 1000 + 120 * 0.9).timeIntervalSince(at(30, 23, 50))) < 0.01)
    }

    @Test func aSpotEveryTwoMinutesAndNeverMoreThanTwelve() throws {
        let short = try #require(Morning(log: night(), place: 1900, now: at(31, 7)))
        let spots = short.spots(words: [])
        #expect(spots.map(\.place) == [1000, 1120, 1240, 1360, 1480, 1600, 1720, 1840])
        #expect(spots.allSatisfy { $0.line == nil && $0.place < 1900 })
        let long = try #require(Morning(log: night(minutes: 60), place: 4600, now: at(31, 7)))
        #expect(long.spots(words: []).count == 12)
        #expect(long.spots(words: [])[1].place == 1300)
        let all = try #require(Morning(log: night(minutes: 400), place: 25_000, now: at(31, 12)))
        #expect(all.spots(words: []).count <= 12)
    }

    @Test func linesComeFromTheWordsAndNothingPastTheStopIsShown() throws {
        // A sentence of five words every ten seconds, far past the stop.
        var words: [TimedWord] = []
        for n in 0..<400 {
            for w in 0..<5 {
                let start = Double(n * 10 + w)
                words.append(TimedWord(text: w == 0 ? "Line\(n)" : w == 4 ? "end." : "word", start: start, end: start + 0.8))
            }
        }
        let morning = try #require(Morning(log: night(), place: 1900, now: at(31, 7)))
        let spots = morning.spots(words: words)
        #expect(spots.first?.line?.hasPrefix("Line100") == true && spots.first?.place == 1000)
        #expect(spots.allSatisfy { $0.place < 1900 && $0.line != nil })
        #expect(Set(spots.map(\.place)).count == spots.count)
        // Words for part of it: the rest are clips.
        let half = morning.spots(words: words.filter { $0.start < 1300 })
        #expect(half.contains { $0.line != nil } && half.last?.line == nil)
    }

    @Test func aLongLineIsCutAtItsStartNotItsEnd() {
        #expect(morningLine("One two three.") == "One two three.")
        #expect(morningLine((1...30).map(String.init).joined(separator: " ")) == "1 2 3 4 5 6 7 8 9 10 11 12 13 14\u{2026}")
    }

    @Test func theTitleFitsANap() {
        #expect(morningTitle(stopped: at(31, 0, 3), calendar: calendar) == "Fell asleep last night?")
        #expect(morningTitle(stopped: at(30, 14), calendar: calendar) == "Fell asleep?")
    }
}
