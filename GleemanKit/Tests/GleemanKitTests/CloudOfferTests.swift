import Foundation
import Testing
@testable import GleemanKit

struct CloudOfferTests {
    private let book = UUID()
    private func at(_ minutes: Double) -> Date { midday.addingTimeInterval(minutes * 60) }
    private func there(_ seconds: Double, _ minutes: Double, device: String = "phone", finished: Bool = false) -> CloudBook {
        var out = cloudBook(device: device, at: seconds, saved: at(minutes)); out.finished = finished; return out
    }

    @Test func playPressedBeforeItWasReadDoesNotHideTheOffer() {
        var offers = CloudOffers()
        #expect(offers.read(book, mine: Place(seconds: 1_000, saved: at(-600)), theirs: []) == nil)
        // The phone stopped an hour ago, and here five minutes were played since.
        let offer = offers.read(book, mine: Place(seconds: 1_300, saved: at(0)), theirs: [there(3_000, -60)])
        #expect(offer?.seconds == 3_000 && offer?.device == "phone")
        #expect(offers.read(book, mine: Place(seconds: 1_360, saved: at(1)), theirs: [there(3_000, -60)]) != nil, "and still a minute later")
    }

    @Test func behindOrOlderIsNotOffered() {
        var offers = CloudOffers()
        #expect(offers.read(book, mine: Place(seconds: 5_000, saved: at(-600)), theirs: [there(3_000, -60)]) == nil)
        // It was read then. Going back here later makes the old place no news.
        #expect(offers.read(book, mine: Place(seconds: 1_000, saved: at(5)), theirs: [there(3_000, -60)]) == nil)
        var known = CloudOffers()
        _ = known.read(book, mine: Place(seconds: 1_000, saved: at(0)), theirs: [])
        #expect(known.read(book, mine: Place(seconds: 1_000, saved: at(0)), theirs: [there(3_000, -60)]) == nil)
    }

    @Test func stayHereHoldsUntilPlayedAfterARest() {
        var offers = CloudOffers()
        _ = offers.read(book, mine: Place(seconds: 1_000, saved: at(-600)), theirs: [])
        let offer = offers.read(book, mine: Place(seconds: 1_000, saved: at(-600)), theirs: [there(3_000, -60)])!
        offers.answered(book, offer, stay: true, now: at(0))
        #expect(offers.read(book, mine: Place(seconds: 1_100, saved: at(2)), theirs: [there(3_200, 2)]) == nil, "the phone plays on")
        offers.played(book, after: 60)
        #expect(offers.read(book, mine: Place(seconds: 1_100, saved: at(2)), theirs: [there(3_200, 2)]) == nil)
        offers.played(book, after: 1_800)
        #expect(offers.read(book, mine: Place(seconds: 1_100, saved: at(2)), theirs: [there(3_200, 2)])?.seconds == 3_200)
    }

    @Test func thePlaceTurnedDownDoesNotComeAgain() {
        var offers = CloudOffers()
        let offer = offers.read(book, mine: Place(seconds: 1_000, saved: at(-600)), theirs: [there(3_000, -60)])!
        offers.answered(book, offer, stay: true, now: at(0))
        offers.played(book, after: 9_000)
        #expect(offers.read(book, mine: Place(seconds: 1_100, saved: at(200)), theirs: [there(3_000, -60)]) == nil)
    }

    @Test func goThereEndsIt() {
        var offers = CloudOffers()
        let offer = offers.read(book, mine: Place(seconds: 1_000, saved: at(-600)), theirs: [there(3_000, -60)])!
        offers.answered(book, offer, stay: false, now: at(0))
        #expect(offers.read(book, mine: Place(seconds: 3_000, saved: at(0)), theirs: [there(3_000, -60)]) == nil)
        #expect(offers.read(book, mine: Place(seconds: 3_100, saved: at(9)), theirs: [there(4_000, 30)])?.seconds == 4_000, "and later news is news")
    }

    /// The round that found it was cut short, and the book was played before the next.
    @Test func aBookNotBegunIsAskedAboutLater() {
        var offers = CloudOffers()
        offers.notBegun(book)
        #expect(offers.read(book, mine: Place(seconds: 90, saved: at(5)), theirs: [there(3_000, -60)], lastRead: at(0))?.seconds == 3_000)
    }

    @Test func ofTwoDevicesTheNewer() {
        var offers = CloudOffers()
        #expect(offers.read(book, mine: Place(seconds: 1_000, saved: at(-600)), theirs: [there(9_000, -90), there(3_000, -60, device: "tablet")])?.device == "tablet")
        #expect(CloudOffers.start([there(9_000, -90), there(3_000, -60)])?.seconds == 3_000)
    }

    @Test func finishedThereIsNoPlaceToGoTo() {
        var offers = CloudOffers()
        #expect(offers.read(book, mine: Place(seconds: 1_000, saved: at(-600)), theirs: [there(9_000, -60, finished: true)]) == nil)
        #expect(CloudOffers.start([there(9_000, -60, finished: true)]) == nil)
        #expect(CloudOffers.start([there(0, -60)]) == nil && CloudOffers.start([]) == nil)
    }
}
