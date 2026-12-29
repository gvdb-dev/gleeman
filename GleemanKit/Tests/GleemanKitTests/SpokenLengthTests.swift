import Foundation
import Testing
@testable import GleemanKit

/// What VoiceOver says for lengths and for the bars on Listening.
struct SpokenLengthTests {
    @Test func lengthsAreWholeWords() {
        #expect(spokenLength(11 * 3600 + 42 * 60) == "11 hours 42 minutes")
        #expect(spokenLength(3600 + 60) == "1 hour 1 minute")
        #expect(spokenLength(7200) == "2 hours")
        #expect(spokenLength(35 * 60) == "35 minutes")
    }

    @Test func shortAndBrokenLengths() {
        #expect(spokenLength(20) == "less than a minute")
        #expect(spokenLength(59 * 60 + 50) == "1 hour")
        #expect(spokenLength(0) == nil)
        #expect(spokenLength(-5) == nil)
        #expect(spokenLength(.nan) == nil)
        #expect(spokenLength(.infinity) == nil)
    }

    /// A series says the length of all its books, and says nothing when one of them is not known: a total too short misleads.
    @Test func aSeriesIsItsBooksTogether() {
        #expect(spokenLength(of: [3600, 5400]) == "2 hours 30 minutes")
        #expect(spokenLength(of: [3600, 0]) == nil)
        #expect(spokenLength(of: []) == nil)
    }

    @Test func barsSayTheirDayAndTime() {
        #expect(spokenBar("Monday", 4800) == "Monday, 1 hour 20 minutes")
        #expect(spokenBar("Tuesday", 0) == "Tuesday, nothing")
    }

    @Test func aBarUnderWaySaysSoFar() {
        #expect(spokenBar("Friday", 600, underWay: true) == "Friday, 10 minutes so far")
        #expect(spokenBar("Friday", 0, underWay: true) == "Friday, nothing so far")
    }

    @Test func aBarStillToComeSaysSo() {
        #expect(spokenBar("Sunday", 0, toCome: true) == "Sunday, still to come")
    }
}
