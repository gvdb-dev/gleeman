import Foundation
import Testing
@testable import GleemanKit

private func book(_ title: String, series: String? = "Harbour", number: Double? = nil, finished: Bool = false, played: Date? = nil) -> Book {
    Book(title: title, author: "", narrator: "", series: series, seriesNumber: number, files: [BookFile(name: "a", duration: 100, fingerprint: title)],
         chapters: [], hasCover: false, lastPlayed: played, finished: finished)
}

@Suite struct BookAboutTests {
    @Test func tagsAndCodesAreTakenOut() {
        #expect(BookAbout.tidy("<p>An island&#39;s <b>bookkeeper</b> &amp; her father.</p><p>Second&nbsp;part<br/>here.</p>") == "An island's bookkeeper & her father.\n\nSecond part\nhere.")
    }
    @Test func aLessThanSignIsNotATag() { #expect(BookAbout.tidy("1 < 2 and 3 > 2") == "1 < 2 and 3 > 2") }
    @Test func anEscapedCodeIsReadOnce() { #expect(BookAbout.tidy("&amp;lt;b&amp;gt;") == "&lt;b&gt;") }
    @Test func emptyIsNothing() {
        #expect(BookAbout.tidy(nil) == nil)
        #expect(BookAbout.tidy("  <p> </p>\n") == nil)
    }
    @Test func theLongestTagOfAFileIsTaken() {
        #expect(BookAbout.said(by: ["desc": "Short", "ldes": "Much longer", "SERIES": "A name that is longer than both"]) == "Much longer")
        #expect(BookAbout.said(by: ["DESCRIPTION": "From an MP3"]) == "From an MP3")
        #expect(BookAbout.said(by: ["©cmt": "Ripped by someone"]) == nil)
    }
    @Test func askedAndFoundNothingIsRemembered() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        #expect(BookAbout.read(folder) == .notAsked)
        try BookAbout.write(nil, folder)
        #expect(BookAbout.read(folder) == .none)
        try BookAbout.write("An island.", folder)
        #expect(BookAbout.read(folder) == .text("An island."))
    }
    @Test func manyAreNotedAndOnlyTheNewOnesAreWritten() async throws {
        let a = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), b = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        #expect(await BookAbout.note([(a, ["One"]), (b, ["Two"])]) == 2)
        #expect(await BookAbout.note([(a, ["One"]), (b, ["Three"])]) == 1)
        #expect(BookAbout.read(b) == .text("Three"))
    }
    @Test func aServersListSaysIt() throws {
        let list = Data(#"{"results":[{"id":"1","media":{"duration":10,"numTracks":1,"metadata":{"title":"A","description":"<p>Rich</p>"}}},{"id":"2","media":{"duration":10,"numTracks":1,"metadata":{"title":"B","description":null}}},{"id":"3","media":{"duration":10,"numTracks":1,"metadata":{"title":"C","description":"<p>Rich</p>","descriptionPlain":"Plain"}}}]}"#.utf8)
        #expect(try Shelf.books(inList: list).map(\.about) == ["Rich", nil, "Plain"])
    }
    @Test func aListedBookKeepsItsLength() throws {
        let listed = try Shelf.books(inList: Data(#"{"results":[{"id":"1","media":{"duration":33960,"numTracks":1,"metadata":{"title":"A"}}}]}"#.utf8))[0]
        #expect(Shelf.book(for: listed, connection: UUID(), id: UUID()).link?.seconds == 33960)
    }
}

@Suite struct BookPageButtonTests {
    private func button(away: Bool = false, queued: Bool = false, arrived: Double? = nil, finished: Bool = false, seconds: Double = 0, playing: Bool = false) -> BookPageButton {
        BookPageButton(away: away, queued: queued, arrived: arrived, finished: finished, seconds: seconds, duration: 1000, playing: playing)
    }
    @Test func eachStateHasItsButton() {
        #expect(button() == .start)
        #expect(button(seconds: 380) == .resume)
        #expect(button(finished: true, seconds: 990) == .again)
        #expect(button(away: true) == .download)
        #expect(button(away: true, queued: true, arrived: 0.4) == .downloading(0.4))
        #expect(button(seconds: 380, playing: true) == .playing)
    }
    @Test func aFinishedBookThatIsNotHereIsDownloadedFirst() { #expect(button(away: true, finished: true) == .download) }
    @Test func aBookBarelyOpenedIsAStart() { #expect(button(seconds: 4) == .start) }
    @Test func aFinishedBookBeingHeardAgainGoesOn() {
        #expect(button(finished: true, seconds: 400) == .resume)
        #expect(button(finished: true) == .again)
    }
    @Test func playingWinsOverFinished() { #expect(button(finished: true, seconds: 500, playing: true) == .playing) }
}

@Suite struct BookPageWordsTests {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Australia/Sydney")!; return c }
    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }

    @Test func daysAreSaidAsPeopleSayThem() {
        let now = day(2026, 12, 20, 9)
        #expect(dayWords(day(2026, 12, 20, 1), now: now, calendar: calendar) == "today")
        #expect(dayWords(day(2026, 12, 19, 23), now: now, calendar: calendar) == "yesterday")
        #expect(dayWords(day(2026, 12, 2), now: now, calendar: calendar) == "2 December")
        #expect(dayWords(day(2025, 12, 2), now: now, calendar: calendar) == "2 December 2025")
    }
    @Test func theCastIsNamedUpToThree() {
        #expect(castWords(["Clark", "Brandt", "Mara", "A", "B"], finished: false) == "Clark, Brandt, Mara and 2 more")
        #expect(castWords(["Clark", "Brandt"], finished: false) == "Clark and Brandt")
        #expect(castWords(["Clark", "Brandt", "Mara"], finished: false) == "Clark, Brandt and Mara")
        #expect(castWords(["Clark"], finished: false) == "Clark")
        #expect(castWords(["Clark", "Brandt"], finished: true) == "2 people")
        #expect(castWords([], finished: false) == nil)
    }
    @Test func ofHowManyOnlyWhenTheWholeRunIsHere() {
        let all = (1...4).map { book("\($0)", number: Double($0)) }
        #expect(numberInSeries(all[1], in: all) == "book 2 of 4")
        // Books 2 and 7 of a longer series: "book 7 of 2" would be nonsense.
        let some = [book("a", number: 2), book("b", number: 7)]
        #expect(numberInSeries(some[1], in: some) == "book 7")
        #expect(numberInSeries(book("x"), in: some) == nil)
    }
    @Test func eachBookOfASeriesSaysWhereItStands() {
        let all = [book("1", number: 1, finished: true), book("2", number: 2), book("3", number: 3), book("4", number: 4)]
        let fractions = [1, 0.62, 0, 0]
        let said = seriesStates(all) { b in fractions[all.firstIndex { $0.id == b.id }!] }
        #expect(all.map { said[$0.id] } == ["Finished", "62%", "Next", "Not started"])
    }
    @Test func withNothingBegunTheFirstUnfinishedIsNext() {
        let all = [book("1", number: 1, finished: true), book("2", number: 2), book("3", number: 3)]
        #expect(seriesStates(all) { $0.finished ? 1 : 0 }[all[1].id] == "Next")
    }
    @Test func aSeriesNotBegunHasNoNext() {
        let all = [book("1", number: 1), book("2", number: 2)]
        #expect(Set(seriesStates(all) { _ in 0 }.values) == ["Not started"])
    }
}
