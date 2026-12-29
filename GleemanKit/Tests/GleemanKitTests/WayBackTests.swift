import Foundation
import Testing
@testable import GleemanKit

private let noon = Date(timeIntervalSinceReferenceDate: 800_000_000)

@Suite struct WayBackTests {
    @Test func aBigJumpOffersTheWayBack() {
        var jumps = Jumps()
        jumps.moved(from: 760, to: 1800, at: noon)
        #expect(jumps.offer(at: noon) == WayBack(place: 760, forward: false))
    }

    @Test func aJumpBackwardsOffersTheWayBackToo() {
        var jumps = Jumps()
        jumps.moved(from: 1800, to: 900, at: noon)
        #expect(jumps.offer(at: noon) == WayBack(place: 1800, forward: false))
    }

    @Test func aJumpOfAMinuteOrLessOffersNothing() {
        var jumps = Jumps()
        jumps.moved(from: 760, to: 820, at: noon)
        #expect(jumps.offer(at: noon) == nil)
    }

    @Test func aSmallJumpLeavesAnEarlierOfferInPlace() {
        var jumps = Jumps()
        jumps.moved(from: 760, to: 1800, at: noon)
        jumps.moved(from: 1800, to: 1830, at: noon + 2)
        #expect(jumps.offer(at: noon + 3) == WayBack(place: 760, forward: false))
    }

    @Test func theOfferLastsTenSeconds() {
        var jumps = Jumps()
        jumps.moved(from: 760, to: 1800, at: noon)
        #expect(jumps.offer(at: noon + 9.9) != nil)
        #expect(jumps.offer(at: noon + 10) == nil)
    }

    @Test func withVoiceOverTheOfferLastsAMinute() {
        var jumps = Jumps()
        jumps.lasts = Jumps.spoken
        jumps.moved(from: 760, to: 1800, at: noon)
        #expect(jumps.offer(at: noon + 59) != nil)
        #expect(jumps.offer(at: noon + 60) == nil)
    }

    @Test func aSecondBigJumpWhileTheOfferShowsKeepsThePlaceYouStartedFrom() {
        var jumps = Jumps()
        jumps.moved(from: 760, to: 1800, at: noon)
        jumps.moved(from: 1805, to: 3600, at: noon + 5)
        #expect(jumps.offer(at: noon + 6) == WayBack(place: 760, forward: false))
    }

    @Test func eachJumpInARunGivesTenMoreSeconds() {
        var jumps = Jumps()
        jumps.moved(from: 760, to: 1800, at: noon)
        jumps.moved(from: 1805, to: 3600, at: noon + 5)
        #expect(jumps.offer(at: noon + 14) == WayBack(place: 760, forward: false))
        #expect(jumps.offer(at: noon + 15) == nil)
    }

    @Test func aBigJumpAfterTheOfferHasGoneStartsAfresh() {
        var jumps = Jumps()
        jumps.moved(from: 760, to: 1800, at: noon)
        jumps.moved(from: 1815, to: 3600, at: noon + 15)
        #expect(jumps.offer(at: noon + 16) == WayBack(place: 1815, forward: false))
    }

    @Test func aRunThatEndsWhereItStartedOffersNothing() {
        var jumps = Jumps()
        jumps.moved(from: 760, to: 1800, at: noon)
        jumps.moved(from: 1800, to: 750, at: noon + 3)
        #expect(jumps.offer(at: noon + 4) == nil)
    }

    @Test func aBigJumpWhileTheWayForwardShowsStartsAfresh() {
        var jumps = Jumps()
        jumps.moved(from: 760, to: 1800, at: noon)
        _ = jumps.take(from: 1803, at: noon + 3)
        jumps.moved(from: 765, to: 200, at: noon + 5)
        #expect(jumps.offer(at: noon + 6) == WayBack(place: 765, forward: false))
    }

    @Test func goingBackOffersTheWayForwardOnce() {
        var jumps = Jumps()
        jumps.moved(from: 760, to: 1800, at: noon)
        #expect(jumps.take(from: 1803, at: noon + 3) == 760)
        #expect(jumps.offer(at: noon + 4) == WayBack(place: 1803, forward: true))
        #expect(jumps.offer(at: noon + 13) == nil)
        #expect(jumps.take(from: 762, at: noon + 5) == 1803)
        #expect(jumps.offer(at: noon + 6) == nil)
    }

    @Test func nothingIsTakenOnceTheOfferHasGone() {
        var jumps = Jumps()
        jumps.moved(from: 760, to: 1800, at: noon)
        #expect(jumps.take(from: 1811, at: noon + 11) == nil)
    }

    @Test func forgettingClearsTheOffer() {
        var jumps = Jumps()
        jumps.moved(from: 760, to: 1800, at: noon)
        jumps.forget()
        #expect(jumps.offer(at: noon) == nil)
    }

    @Test func theWordsNameTheChapterAndTheTimeInIt() {
        let chapters = [Chapter(title: "Economy", start: 0), Chapter(title: "Sounds", start: 3600), Chapter(title: "Solitude", start: 5500)]
        #expect(wayBackWords(WayBack(place: 4360, forward: false), chapters: chapters, bookTitle: "Walden") == "Back to Sounds · 12:40")
        #expect(wayBackWords(WayBack(place: 5500, forward: true), chapters: chapters, bookTitle: "Walden") == "Forward to Solitude · 0:00")
    }

    @Test func aBookOfOneChapterGetsTheTimeAlone() {
        let chapters = [Chapter(title: "Walden", start: 0)]
        #expect(wayBackWords(WayBack(place: 3725, forward: false), chapters: chapters, bookTitle: "Walden") == "Back to 1:02:05")
    }
}

@Suite struct WentTests {
    @Test func goingToALoggedPlaceOffersTheWayForward() {
        var jumps = Jumps()
        jumps.went(from: 5100, to: 3542, at: noon)
        #expect(jumps.offer(at: noon) == WayBack(place: 5100, forward: true))
        #expect(jumps.take(from: 3542, at: noon + 1) == 5100)
        #expect(jumps.offer(at: noon + 2) == nil)
    }
}
