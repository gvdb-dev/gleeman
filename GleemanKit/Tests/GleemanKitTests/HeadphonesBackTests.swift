import Foundation
import Testing
@testable import GleemanKit

/// The headphones went to another device while the book was paused, and the press of Play brings them back.
/// iOS tells an app that slept through it only once it wakes, so "gone" comes after the press.
struct HeadphonesBackTests {
    let t = Date(timeIntervalSince1970: 1_000)

    @Test func newsOfHeadphonesGoneJustAfterPlayWaitsForThemToComeBack() {
        let back = Kept()
        back.pressed(now: t)
        #expect(back.gone(now: t + 0.2, private: false) == .pause)
        #expect(back.routeChanged(now: t + 1, private: true))
        #expect(!back.routeChanged(now: t + 1.1, private: true), "asked once")
    }

    @Test func theyAreBackBeforeTheNewsIsRead() {
        let back = Kept()
        back.pressed(now: t)
        #expect(back.gone(now: t + 0.5, private: true) == .playOn)
    }

    @Test func headphonesTakenOutWhileItPlaysPauseTheBookForGood() {
        let back = Kept()
        back.pressed(now: t)
        #expect(back.gone(now: t + 60, private: false) == .pause)
        #expect(!back.routeChanged(now: t + 61, private: true))
        // Another pair took over: still a pause, as before.
        #expect(back.gone(now: t + 90, private: true) == .pause)
    }

    @Test func theSpeakerNeverStartsIt() {
        let back = Kept()
        back.pressed(now: t)
        _ = back.gone(now: t + 0.2, private: false)
        #expect(!back.routeChanged(now: t + 0.5, private: false))
        #expect(back.routeChanged(now: t + 1, private: true), "still waited for")
    }

    @Test func tooLongAwayIsNotWaitedFor() {
        let back = Kept()
        back.pressed(now: t)
        _ = back.gone(now: t + 0.2, private: false)
        #expect(!back.routeChanged(now: t + 0.2 + HeadphonesBack.wait + 0.1, private: true))
    }

    @Test func aPauseEndsTheWait() {
        let back = Kept()
        back.pressed(now: t)
        _ = back.gone(now: t + 0.2, private: false)
        back.paused()
        #expect(!back.routeChanged(now: t + 1, private: true))
        back.pressed(now: t + 10)
        back.paused()
        #expect(back.gone(now: t + 10.5, private: true) == .pause)
    }

    @Test func theInterruptionThatComesWithTheNewsDoesNotEndTheWaitButALaterCallDoes() {
        let back = Kept()
        back.pressed(now: t)
        _ = back.gone(now: t + 0.2, private: false)
        back.interrupted(now: t + 0.3)
        #expect(back.routeChanged(now: t + 1, private: true))
        back.pressed(now: t + 20)
        _ = back.gone(now: t + 20.2, private: false)
        back.interrupted(now: t + 23)
        #expect(!back.routeChanged(now: t + 24, private: true))
    }

    @Test func aRouteChangeWithNothingWaitedForDoesNothing() {
        let back = Kept()
        #expect(!back.routeChanged(now: t, private: true))
        back.pressed(now: t)
        #expect(!back.routeChanged(now: t + 0.5, private: true))
        #expect(back.gone(now: t - 100, private: true) == .pause, "a clock moved back is not just after")
    }
}

/// Held by reference, so its answers can be asked for inside an expectation.
private final class Kept {
    var it = HeadphonesBack()
    func pressed(now: Date) { it.pressed(now: now) }
    func gone(now: Date, private alone: Bool) -> HeadphonesBack.Answer { it.gone(now: now, private: alone) }
    func routeChanged(now: Date, private alone: Bool) -> Bool { it.routeChanged(now: now, private: alone) }
    func interrupted(now: Date) { it.interrupted(now: now) }
    func paused() { it.paused() }
}
