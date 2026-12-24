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
    @Test func startsOnlyOnAKnownChargerWithNothingPlaying() {
        #expect(ChargerGate.mayStart(power: .charging, playing: false))
        #expect(ChargerGate.mayStart(power: .full, playing: false))
        #expect(!ChargerGate.mayStart(power: .unknown, playing: false))
        #expect(!ChargerGate.mayStart(power: .unplugged, playing: false))
        #expect(!ChargerGate.mayStart(power: .charging, playing: true))
    }

    @Test func unknownPowerIsNotAReasonToStop() {
        #expect(ChargerGate.stopReason(power: .unknown, playing: false, openedSince: false) == nil)
        #expect(ChargerGate.stopReason(power: .unplugged, playing: false, openedSince: false) == "power removed")
    }

    @Test func onlyPlayingOrABookOpenedSinceStopsIt() {
        // A book open and not playing, whose own words are being made, is the charger's to wait for: no reason to stop.
        #expect(ChargerGate.stopReason(power: .charging, playing: false, openedSince: false) == nil)
        #expect(ChargerGate.stopReason(power: .full, playing: true, openedSince: false) == "book playing")
        #expect(ChargerGate.stopReason(power: .charging, playing: false, openedSince: true) == "book opened")
    }
}

struct OpenBookWordsTests {
    func action(words: Bool = false, played: Bool = true, finished: Bool = false, known: Bool = true, listen: Bool = true) -> OpenBookWords.Action {
        OpenBookWords.action(hasWords: words, played: played, finished: finished, transcriberKnown: known, canListen: listen)
    }

    @Test func wordsBegunCarryOn() {
        #expect(action(words: true, known: false, listen: false) == .carryOn)
    }

    @Test func aBookInProgressBeginsOnceThePhoneCanListen() {
        #expect(action() == .begin)
        // At launch the answer is not in yet: it waits for it, rather than giving up.
        #expect(action(known: false, listen: false) == .waitForTranscriber)
        // A phone that cannot listen begins nothing.
        #expect(action(known: true, listen: false) == .nothing)
    }

    @Test func aBookNotInProgressBeginsNothing() {
        #expect(action(played: false) == .nothing)
        #expect(action(finished: true) == .nothing)
    }
}
