import Foundation
import Testing
@testable import GleemanKit

struct ChargerQueueTests {
    func book(_ title: String, played: Double?, finished: Bool = false, files: Int = 1) -> Book {
        Book(title: title, author: "A", narrator: "",
             files: (0..<files).map { BookFile(name: "\($0).m4b", duration: 100, fingerprint: "\(title)\($0)") },
             chapters: [Chapter(title: title, start: 0)], hasCover: false,
             lastPlayed: played.map { Date(timeIntervalSinceReferenceDate: $0) }, finished: finished)
    }

    @Test func booksInProgressComeMostRecentFirst() {
        let old = book("old", played: 100), new = book("new", played: 300), mid = book("mid", played: 200)
        #expect(ChargerQueue.books([old, new, mid]) == [new.id, mid.id, old.id])
    }

    @Test func unplayedFinishedAndEmptyBooksAreLeftOut() {
        let kept = book("kept", played: 1)
        let others = [book("never", played: nil), book("done", played: 5, finished: true), book("none", played: 6, files: 0)]
        #expect(ChargerQueue.books(others + [kept]) == [kept.id])
    }
}

struct ChargerGateTests {
    @Test func startsOnlyOnAKnownChargerWithNothingElseMaking() {
        #expect(ChargerGate.mayStart(power: .charging, playing: false, openBookMaking: false))
        #expect(ChargerGate.mayStart(power: .full, playing: false, openBookMaking: false))
        #expect(!ChargerGate.mayStart(power: .unknown, playing: false, openBookMaking: false))
        #expect(!ChargerGate.mayStart(power: .unplugged, playing: false, openBookMaking: false))
        #expect(!ChargerGate.mayStart(power: .charging, playing: true, openBookMaking: false))
        #expect(!ChargerGate.mayStart(power: .charging, playing: false, openBookMaking: true))
    }

    @Test func unknownPowerIsNotAReasonToStop() {
        #expect(ChargerGate.stopReason(power: .unknown, playing: false, openBookMaking: false) == nil)
        #expect(ChargerGate.stopReason(power: .unplugged, playing: false, openBookMaking: false) == "power removed")
        #expect(ChargerGate.stopReason(power: .full, playing: true, openBookMaking: false) == "book opened")
        #expect(ChargerGate.stopReason(power: .charging, playing: false, openBookMaking: true) == "book opened")
    }
}
