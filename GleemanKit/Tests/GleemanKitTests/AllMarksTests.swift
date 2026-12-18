import Foundation
import Testing
@testable import GleemanKit

private let now = Date(timeIntervalSince1970: 1_796_000_000)
private let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; c.locale = Locale(identifier: "en_GB"); return c }()

private func book(_ title: String, _ author: String) -> Book {
    Book(title: title, author: author, narrator: "", files: [BookFile(name: "\(title).m4b", duration: 40_000, fingerprint: title)],
         chapters: [Chapter(title: "One", start: 0), Chapter(title: "Two", start: 7_000)], hasCover: false, added: now)
}

private func mark(_ book: Book, at pressed: Double, _ text: String, note: String = "", made: Date = now, kept: Bool = true, binned: Bool = false) -> Mark {
    Mark(id: UUID(), book: book.id, start: pressed - 30, end: pressed, pressed: pressed, text: text, textFrom: .phone, note: note,
         made: made, changed: made, reviewed: kept, binned: binned ? made : nil)
}

struct AllMarksTests {
    @Test func everyBooksMarksComeNewestMadeFirst() async throws {
        let store = MarkStore(folder: try emptyFolder()), a = UUID(), b = UUID()
        let old = try await store.press(book: a, place: 500, at: now.addingTimeInterval(-3_000)).mark
        let newest = try await store.press(book: b, place: 100, at: now).mark
        let middle = try await store.press(book: a, place: 50, at: now.addingTimeInterval(-60)).mark
        let binned = try await store.press(book: b, place: 900, at: now.addingTimeInterval(-10)).mark
        try await store.bin(binned.id, in: b, at: now)
        #expect(try await store.all().map(\.id) == [newest.id, middle.id, old.id])
    }

    @Test func searchFindsTheWordsTheNoteTheTitleAndTheAuthor() {
        let walden = book("Walden", "Henry David Thoreau"), emma = book("Emma", "Jane Austen")
        let words = mark(walden, at: 100, "Half agony, half hope."), noted = mark(emma, at: 200, "Silly things.", note: "Gives me HOPE"), other = mark(emma, at: 300, "Nothing here.")
        let books = [walden.id: walden, emma.id: emma]
        #expect(MarkSearch.find("hope", in: [words, noted, other], books: books).map(\.id) == [words.id, noted.id])
        #expect(MarkSearch.find("austen", in: [words, noted, other], books: books).map(\.id) == [noted.id, other.id])
        #expect(MarkSearch.find("WALDEN", in: [words, noted, other], books: books).map(\.id) == [words.id])
    }

    @Test func searchIgnoresAccentsAndAnEmptyQueryFindsEverything() {
        let monte = book("The Count of Monte Cristo", "Alexandre Dumas")
        let a = mark(monte, at: 100, "Le château d’If."), b = mark(monte, at: 200, "Wait and hope.")
        #expect(MarkSearch.find("chateau", in: [a, b], books: [monte.id: monte]).map(\.id) == [a.id])
        #expect(MarkSearch.find("  ", in: [a, b], books: [monte.id: monte]).count == 2)
    }

    @Test func daysAreTodayYesterdayTheWeekdayLastWeekThenTheMonth() {
        func label(_ daysAgo: Double) -> String { MarkDays.label(now.addingTimeInterval(-daysAgo * 86_400), now: now, calendar: utc) }
        // 1_796_000_000 is Monday 30 November 2026, 00:53 UTC.
        #expect(label(0) == "Today")
        #expect(label(1) == "Yesterday")
        #expect(label(2) == "Saturday")
        #expect(label(6) == "Tuesday")
        #expect(label(8) == "Last week")
        #expect(label(20) == "November")
        #expect(label(400) == "October 2025")
    }

    @Test func marksAreGroupedByDayInTheirOrder() {
        let walden = book("Walden", "Henry David Thoreau")
        let today = mark(walden, at: 1, "a"), alsoToday = mark(walden, at: 2, "b", made: now.addingTimeInterval(-60)), yesterday = mark(walden, at: 3, "c", made: now.addingTimeInterval(-86_400))
        let days = MarkDays.group([today, alsoToday, yesterday], now: now, calendar: utc)
        #expect(days.map(\.label) == ["Today", "Yesterday"])
        #expect(days[0].marks.map(\.id) == [today.id, alsoToday.id])
    }

    @Test func byBookTheBookMarkedLastComesFirstWithItsCountAndNewestMark() {
        let walden = book("Walden", "Henry David Thoreau"), emma = book("Emma", "Jane Austen")
        let w1 = mark(walden, at: 1, "w1", made: now.addingTimeInterval(-500)), e1 = mark(emma, at: 1, "e1", made: now.addingTimeInterval(-100)), w2 = mark(walden, at: 2, "w2", made: now.addingTimeInterval(-900))
        let shelf = MarkShelf.byBook([e1, w1, w2])
        #expect(shelf.map(\.book) == [emma.id, walden.id])
        #expect(shelf[1].count == 2 && shelf[1].newest.id == w1.id)
    }

    @Test func allBooksMakeOneNoteWithAHeadingForEach() {
        let walden = book("Walden", "Henry David Thoreau"), emma = book("Emma", "Jane Austen")
        let note = Sending.markdown(all: [(walden, [mark(walden, at: 100, "Simplify, simplify."), mark(walden, at: 200, "Binned.", binned: true)]), (emma, [mark(emma, at: 8_000, "Silly things.", note: "Ha.")])], zone: utc.timeZone)
        #expect(note.hasPrefix("---\ntitle: \"Gleeman marks\"\nbooks: 2\nhighlights: 2\n---\n"))
        #expect(note.contains("\n# Walden\n\nHenry David Thoreau\n\n## One\n\n> Simplify, simplify.\n"))
        #expect(note.contains("\n# Emma\n\nJane Austen\n\n## Two\n\n> Silly things.\n\n**Note:** Ha.\n"))
        #expect(!note.contains("Binned."))
        #expect(note.range(of: "# Walden")!.lowerBound < note.range(of: "# Emma")!.lowerBound)
    }

    @Test func allBooksAsTextAreEachBooksTextOneAfterTheOther() {
        let walden = book("Walden", "Henry David Thoreau"), emma = book("Emma", "Jane Austen")
        let w = [mark(walden, at: 100, "Simplify.")], e = [mark(emma, at: 100, "Silly.")]
        #expect(Sending.text(all: [(walden, w), (emma, e), (book("Empty", ""), [])]) == Sending.text(walden, w) + "\n" + Sending.text(emma, e))
    }

    @Test func aBooksPageShowsTheNewestMarkFirst() {
        let walden = book("Walden", "Thoreau")
        let early = mark(walden, at: 9_000, "Late in the book, made first.", made: now.addingTimeInterval(-600), kept: false)
        let late = mark(walden, at: 100, "Early in the book, made last.", made: now, kept: false)
        let keptOld = mark(walden, at: 200, "Kept long ago.", made: now.addingTimeInterval(-9_000))
        let keptTwo = mark(walden, at: 8_000, "Kept in chapter two.", made: now.addingTimeInterval(-5_000))
        let keptOne = mark(walden, at: 300, "Kept in chapter one, recently.", made: now.addingTimeInterval(-1_000))
        let page = BookMarksPage([early, late, keptOld, keptTwo, keptOne], chapters: walden.chapters)
        #expect(page.new.map(\.id) == [late.id, early.id])
        // Chapters come in the order of their newest mark, and each chapter's marks newest first.
        #expect(page.chapters.map(\.index) == [0, 1])
        #expect(page.chapters[0].marks.map(\.id) == [keptOne.id, keptOld.id])
        #expect(page.chapters[1].marks.map(\.id) == [keptTwo.id])
    }
}
