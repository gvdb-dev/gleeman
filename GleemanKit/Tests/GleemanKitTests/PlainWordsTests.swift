import Foundation
import Testing
@testable import GleemanKit

/// What the look and words check of 27 December found said wrongly.
@Suite struct PlainWordsTests {
    @Test func aFewSecondsAreNotAMinute() {
        let began = Date(timeIntervalSince1970: 1_700_000_000)
        func said(_ seconds: Double) -> String? {
            visitDetail(Visit(kind: .played, from: 0, to: seconds, began: began, ended: began.addingTimeInterval(seconds), quietFrom: nil, car: false), chapters: [], bookTitle: "Walden")
                .components(separatedBy: " · ").last
        }
        #expect(said(8) == "8 s")
        #expect(said(0.3) == "1 s")
        #expect(said(51) == "1 min")
        #expect(said(4400) == "1 h 13 min")
    }

    @Test func togetherSaysHowOftenUntilItIsOften() {
        func said(_ scenes: Int, from: MapKind = .person, what: MapKind = .person) -> String {
            var link = CastLinked(id: 1, name: "Clark", scenes: scenes)
            (link.from, link.what) = (from, what)
            return link.row
        }
        #expect(said(1) == "Together once")
        #expect(said(2) == "Together twice")
        #expect(said(4) == "Together 4 times")
        #expect(said(5) == "Often together")
        #expect(said(2, what: .place) == "There twice")
        #expect(said(9, from: .place) == "Often there")
        #expect(said(0) == "")
        #expect(CastLinked(id: 1, name: "Clark", scenes: 4).saysHowOften && !CastLinked(id: 1, name: "Clark", scenes: 5).saysHowOften)
        #expect(!CastLinked(id: 1, name: "Clark", scenes: 2, label: "friend").saysHowOften)
    }

    @Test func initialsLeaveOutTitles() {
        #expect(initials("Mr. Weston") == "We")
        #expect(initials("Mr. Woodhouse") == "Wo")
        #expect(initials("Miss Bates") == "Ba")
        #expect(initials("Captain Ahab") == "Ah")
        #expect(initials("Sir John Falstaff") == "JF")
        #expect(initials("Dr. T. J. Eckleburg") == "TE")
        // A title alone, and a name that only starts like one.
        #expect(initials("Captain") == "C" && initials("The Captain") == "C")
        #expect(initials("Drake Merwin") == "DM")
        #expect(initials("Mr. O") == "O")
    }

    @Test func aShortNameIsNeverOnlyATitle() {
        #expect(shortName("Mr. Knightley") == "Mr. Knightley")
        #expect(shortName("Captain Ahab") == "Captain Ahab")
        #expect(shortName("Sir John Falstaff") == "Sir John")
        #expect(shortName("Mara Quint") == "Mara" && shortName("Captain") == "Captain")
    }

    @Test func heardInOneChapterIsSaidOnce() {
        #expect(heardWords(first: "Ch 1", last: "Ch 1") == "Heard in Ch 1")
        #expect(heardWords(first: "Ch 1", last: "Ch 9") == "First heard Ch 1 · last heard Ch 9")
    }

    /// Every reason says what to do next, and none passes on the system's own words.
    @Test func reasonsSayWhatToDo() {
        #expect(plainReason(CocoaError(.fileWriteOutOfSpace)).hasPrefix("There is not enough room on this iPhone."))
        #expect(plainReason(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))).hasPrefix("There is not enough room on this iPhone."))
        // Wrapped, as the system often gives it.
        #expect(plainReason(NSError(domain: "AVFoundationErrorDomain", code: -11800, userInfo: [NSUnderlyingErrorKey: CocoaError(.fileWriteOutOfSpace)])).hasPrefix("There is not enough room"))
        #expect(plainReason(CocoaError(.fileReadNoSuchFile)).contains("no longer where it was"))
        #expect(plainReason(CocoaError(.fileReadNoPermission)).contains("not allowed to open it"))
        #expect(plainReason(URLError(.notConnectedToInternet)).contains("connection"))
        for error in [CocoaError(.fileReadUnknown), CocoaError(.fileReadCorruptFile), LibraryError.unreadable, NSError(domain: "x", code: 7, userInfo: [NSLocalizedDescriptionKey: "Zorp"])] as [any Error] {
            #expect(plainReason(error) == "It could not be read or saved. Try again. If it fails again, choose Email us in Settings.")
        }
    }

    @Test func aFullPhoneIsOneThingHoweverItIsSaid() {
        let deep = NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteUnknown.rawValue, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))])
        #expect(noRoomLeft(deep) && noRoomLeft(CocoaError(.fileWriteOutOfSpace)) && !noRoomLeft(CocoaError(.fileReadNoPermission)))
        #expect(plainReason(deep).hasPrefix("There is not enough room"))
    }
}
