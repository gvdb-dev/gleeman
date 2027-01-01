import Foundation
import Testing
@testable import GleemanKit

/// A moment in the days these are about.
let midday = Date(timeIntervalSince1970: 1_798_632_000)

func cloudBook(_ title: String = "Emma", by author: String = "Jane Austen", length: Double = 36_000, prints: [String] = [], device: String = "mac-1", id: UUID = UUID(),
               at seconds: Double = 0, saved: Date = midday, removed: Date? = nil) -> CloudBook {
    let book = Book(id: id, title: title, author: author, narrator: "", files: [BookFile(name: "a.m4b", duration: length, fingerprint: "p")], chapters: [Chapter(title: title, start: 0)], hasCover: false)
    var out = CloudBook(book, prints: prints, place: Place(seconds: seconds, saved: saved), device: device, app: "AudioBar", deviceName: device)!
    out.removed = removed
    return out
}

func cloudMark(_ note: String = "", id: UUID = UUID(), home: String = "book-mac-1-x", length: Double = 36_000, changed: Date = midday) -> CloudMark {
    CloudMark(Mark(id: id, book: UUID(), start: 70, end: 100, pressed: 100, text: "", textFrom: .none, note: note, made: midday, changed: changed, reviewed: false, binned: nil), home: home, homeLength: length)
}

struct CloudRecordsTests {
    @Test func aMarkGoesThereAndBackTheSame() {
        let book = UUID()
        var mark = Mark(id: UUID(), book: book, start: 70.25, end: 100.5, pressed: 100, text: "Words", textFrom: .edited, note: "A note", made: midday, changed: midday.addingTimeInterval(5), reviewed: true, binned: midday.addingTimeInterval(9))
        mark.trimmed = true
        #expect(CloudMark(mark, home: "h", homeLength: 9).mark(in: book) == mark)
    }

    @Test func datesAreKeptToTheMillisecond() {
        let mark = cloudMark(changed: Date(timeIntervalSince1970: 1_798_632_001.23456))
        #expect(abs(mark.changed.timeIntervalSince1970 - 1_798_632_001.235) < 0.00001)
        #expect(CloudMark(mark.mark(in: UUID()), home: mark.home, homeLength: mark.homeLength) == mark, "the same after a second time")
    }

    @Test func notTrimmedIsSaidInOneWay() {
        var mark = cloudMark().mark(in: UUID())
        let none = CloudMark(mark, home: "h", homeLength: 1)
        mark.trimmed = false
        #expect(CloudMark(mark, home: "h", homeLength: 1) == none)
    }

    @Test func theSampleIsNotForOtherDevices() {
        var book = Book(title: "Walden", author: "", narrator: "", files: [], chapters: [], hasCover: false)
        book.sample = true
        #expect(CloudBook(book, prints: [], place: Place(), device: "d", app: "a", deviceName: "n") == nil)
    }

    @Test func whatStandsInForAFingerprintIsNotOne() {
        #expect(cloudBook(prints: ["1", "shelf:x/2"]).prints.isEmpty)
        #expect(cloudBook(prints: ["1", "2"]).prints == ["1", "2"])
    }

    @Test func itsDeviceAndBookAreReadFromItsName() {
        let id = UUID(), book = cloudBook(device: "AB-CD-1", id: id)
        #expect(book.device == "AB-CD-1" && book.book == id && book.id == CloudBook.name(device: "AB-CD-1", book: id))
    }

    /// A server's book can have no length of its files yet, only what the server says.
    @Test func aBookOnAServerHasTheLengthItIsListedWith() {
        var book = Book(title: "Emma", author: "", narrator: "", files: [BookFile(name: "", duration: 0, fingerprint: "shelf:x")], chapters: [], hasCover: false)
        book.link = BookLink(folder: UUID(), path: "1")
        book.link?.seconds = 500
        #expect(CloudBook(book, prints: [], place: Place(saved: .distantPast), device: "d", app: "a", deviceName: "n")?.duration == 500)
    }

    @Test func aBookNeverBegunIsSound() {
        let book = cloudBook(saved: .distantPast)
        #expect(book.soundness(midday) == .sound && book.seconds == 0)
    }

    @Test func whatCannotBeIsNotSound() {
        func bad(_ change: (inout CloudMark) -> Void) -> CloudSound { var mark = cloudMark(); change(&mark); return mark.soundness(midday) }
        // Its sound would be read for its words, all of it.
        #expect(bad { $0.start = 0; $0.end = $0.homeLength; $0.pressed = $0.homeLength } == .bad)
        #expect(bad { $0.start = 0; $0.end = 10; $0.pressed = $0.homeLength } == .bad)
        #expect(bad { _ in } == .sound)
        #expect(bad { $0.start = .nan } == .bad)
        #expect(bad { $0.end = .infinity } == .bad)
        #expect(bad { $0.end = 36_061; $0.pressed = 100 } == .bad)
        #expect(bad { $0.end = 60 } == .bad, "before its start")
        #expect(bad { $0.homeLength = 36_000_001 } == .bad)
        #expect(bad { $0.made = Date(timeIntervalSince1970: 9) } == .bad)
        #expect(bad { $0.note = String(repeating: "a", count: 200_001) } == .bad)
        #expect(bad { $0.text = String(repeating: "a", count: 100_001) } == .bad)
        #expect(bad { $0.changed = midday.addingTimeInterval(10 * 365 * 86_400) } == .early)
        #expect(bad { $0.binned = midday.addingTimeInterval(3 * 86_400) } == .early, "a clock that is days ahead: looked at again later")
        func worse(_ change: (inout CloudBook) -> Void) -> CloudSound { var book = cloudBook(); change(&book); return book.soundness(midday) }
        #expect(worse { $0.seconds = 36_061 } == .bad)
        #expect(worse { $0.duration = -1 } == .bad)
        #expect(worse { $0.title = String(repeating: "a", count: 2_001) } == .bad)
        #expect(worse { $0.prints = Array(repeating: "a", count: 5_001) } == .bad)
        #expect(worse { $0.duration = 0; $0.seconds = 500 } == .sound, "a length that is not known limits nothing")
    }

    @Test func aMarkThatIsGoneHasNoWords() {
        var mark = cloudMark("A note")
        mark.binned = midday
        let gone = CloudMark(gone: mark.id, was: CloudBase(mark), at: midday.addingTimeInterval(99))
        #expect(gone.text == "" && gone.note == "" && gone.start == 0 && gone.end == 0 && gone.emptied == midday.addingTimeInterval(99))
        #expect(gone.binned == midday && gone.home == mark.home && gone.homeLength == mark.homeLength && gone.soundness(midday) == .sound)
    }

    @Test func whatIsRememberedTellsWhichPartMoved() {
        let mark = cloudMark("One")
        var other = mark
        other.note = "Two"
        #expect(CloudBase(mark).passage == CloudBase(other).passage && CloudBase(mark).note != CloudBase(other).note && CloudBase(mark).whole != CloudBase(other).whole)
        other = mark
        other.reviewed = true
        #expect(CloudBase(mark).note == CloudBase(other).note && CloudBase(mark).whole != CloudBase(other).whole)
        // Two texts side by side are never one: "ab" and "c" is not "a" and "bc".
        var a = mark, b = mark
        (a.text, a.note, b.text, b.note) = ("ab", "c", "a", "bc")
        #expect(CloudBase(a).whole != CloudBase(b).whole)
    }
}
