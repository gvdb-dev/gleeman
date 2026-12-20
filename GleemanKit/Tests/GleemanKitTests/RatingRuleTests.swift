import Foundation
import Testing
@testable import GleemanKit

struct RatingRuleTests {
    let mine = made("Mine"), sample = made("Walden", sample: true)

    static func made(_ title: String, sample: Bool = false) -> Book {
        var b = Book(title: title, author: "", narrator: "", files: [BookFile(name: "a.m4b", duration: 3600, fingerprint: title)],
                     chapters: [], hasCover: false, added: .distantPast)
        if sample { b.sample = true }
        return b
    }

    func marks(_ count: Int, in book: Book, binned: Date? = nil) -> [Mark] {
        (0..<count).map { n in
            Mark(id: UUID(), book: book.id, start: Double(n), end: Double(n) + 30, pressed: Double(n) + 30, text: "Words", textFrom: .phone, note: "",
                 made: .distantPast, changed: .distantPast, reviewed: false, binned: binned)
        }
    }

    func days(_ count: Int, of book: Book, seconds: Double = 600) -> [String: TimeDay] {
        Dictionary(uniqueKeysWithValues: (1...max(1, count)).prefix(count).map { ("2026-12-0\($0)", TimeDay(books: [book.id: seconds])) })
    }

    /// Asks with everything in order, but for what a test changes.
    func asks(marks: [Mark]? = nil, days: [String: TimeDay]? = nil, heardOut: Bool = false, since: String = "2026-12-01 10:00",
              asked: String? = nil, askedIn: String? = nil, version: String = "1.2") -> Bool {
        RatingRule.mayAsk(marks: marks ?? self.marks(3, in: mine), days: days ?? self.days(3, of: mine), books: [mine, sample], heardOut: heardOut,
                          since: stamp(since), lastAsked: asked.map(stamp), lastVersion: askedIn, version: version, now: stamp("2026-12-20 10:00"))
    }

    @Test func threeMarksAndThreeDaysAreEnough() { #expect(asks()) }

    @Test func twoMarksOrTwoDaysAreNot() {
        #expect(!asks(marks: marks(2, in: mine)))
        #expect(!asks(days: days(2, of: mine)))
        #expect(!asks(marks: [], days: [:]))
    }

    @Test func aDayWithLessThanAMinuteDoesNotCount() { #expect(!asks(days: days(3, of: mine, seconds: 30))) }

    @Test func theSampleAndTheBinDoNotCount() {
        #expect(!asks(marks: marks(5, in: sample)))
        #expect(!asks(days: days(5, of: sample)))
        #expect(!asks(marks: marks(2, in: mine) + marks(3, in: mine, binned: .distantPast)))
    }

    @Test func aBookHeardToItsEndIsEnoughWithoutMarks() { #expect(asks(marks: [], days: [:], heardOut: true)) }

    @Test func neverWithinADayOfTheFirstStart() {
        #expect(!asks(heardOut: true, since: "2026-12-19 10:01"))
        #expect(asks(heardOut: true, since: "2026-12-19 10:00"))
    }

    @Test func onceInAVersion() {
        #expect(!asks(asked: "2026-01-01 10:00", askedIn: "1.2"))
        #expect(asks(asked: "2026-01-01 10:00", askedIn: "1.1"))
    }

    @Test func sixtyDaysApart() {
        #expect(!asks(asked: "2026-10-22 10:00", askedIn: "1.1"))
        #expect(asks(asked: "2026-10-21 10:00", askedIn: "1.1"))
        #expect(asks(asked: "2026-10-20 10:00", askedIn: "1.1"))
    }

    /// The phone's clock was set back since: nothing is asked until it has caught up.
    @Test func aClockSetBackDoesNotAsk() { #expect(!asks(asked: "2027-03-01 10:00", askedIn: "1.1")) }
}
