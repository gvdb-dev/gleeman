import Foundation
import Testing
@testable import GleemanKit

private let day = Date(timeIntervalSince1970: 1_796_000_000)
private let utc = TimeZone(identifier: "UTC")!

private func walden() -> Book {
    Book(title: "Walden", author: "Henry David Thoreau", narrator: "", files: [BookFile(name: "Walden.m4b", duration: 40_000, fingerprint: "abc")],
         chapters: [Chapter(title: "Economy", start: 0), Chapter(title: "Where I Lived, and What I Lived For", start: 7_000)], hasCover: false, added: day)
}

private func mark(_ book: Book, at pressed: Double, _ text: String, note: String = "", kept: Bool = true, binned: Bool = false) -> Mark {
    Mark(id: UUID(), book: book.id, start: pressed - 30, end: pressed, pressed: pressed, text: text, textFrom: text.isEmpty ? .none : .phone, note: note,
         made: day, changed: day, reviewed: kept, binned: binned ? day : nil)
}

struct WhatGoesOutTests {
    @Test func everyMarkOutOfTheBinGoesOutInBookOrderKeptOrNew() {
        let book = walden()
        let late = mark(book, at: 8_000, "Simplify, simplify."), early = mark(book, at: 768, "Quiet desperation."), new = mark(book, at: 900, "New, not looked at.", kept: false)
        let out = Sending.marks([late, new, mark(book, at: 950, "Binned.", binned: true), early])
        #expect(out.map(\.id) == [early.id, new.id, late.id])
    }

    @Test func aKeptMarkWithNoWordsAndNoNoteStaysBehind() {
        let book = walden()
        let noted = mark(book, at: 500, "", note: "Come back to this.")
        #expect(Sending.marks([mark(book, at: 400, ""), noted]).map(\.id) == [noted.id])
    }
}

struct MarksFileTests {
    @Test func theFileSaysTheBookAndEachMarkWithItsChapter() throws {
        let book = walden(), one = mark(book, at: 7_100, "I went to the woods.", note: "For the talk.")
        let file = Sending.file([(book, [one])], now: day)
        #expect(file.format == "gleeman-marks" && file.version == 1)
        #expect(file.books.count == 1)
        let said = try #require(file.books.first)
        #expect(said.title == "Walden" && said.authors == ["Henry David Thoreau"] && said.duration == 40_000)
        let kept = try #require(said.marks.first)
        #expect(kept.id == one.id && kept.text == "I went to the woods." && kept.note == "For the talk.")
        #expect(kept.chapter == "Where I Lived, and What I Lived For" && kept.start == 7_070 && kept.end == 7_100 && kept.pressed == 7_100)
    }

    @Test func aBookWithNothingToSendIsLeftOut() {
        let book = walden()
        #expect(Sending.file([(book, [mark(book, at: 100, "Binned.", binned: true), mark(book, at: 200, "")])], now: day).books.isEmpty)
    }

    @Test func aNewMarkWaitsForReadwiseOnlyUntilItHasWords() {
        let book = walden(), waiting = mark(book, at: 100, "", kept: false), heard = mark(book, at: 200, "Heard.", kept: false)
        #expect(Readwise.waiting([waiting, heard], sent: []).map(\.id) == [heard.id])
    }

    @Test func theFileIsReadBackAsItWasWritten() throws {
        let book = walden(), file = Sending.file([(book, [mark(book, at: 768, "Quiet desperation.")])], now: day)
        let data = try Sending.data(file)
        #expect(try Sending.read(data) == file)
        #expect(String(decoding: data, as: UTF8.self).contains("\"format\" : \"gleeman-marks\""))
    }

    @Test func severalAuthorsAreToldApart() {
        #expect(Sending.authors("Jane Roe, John Doe & Ann Poe") == ["Jane Roe", "John Doe", "Ann Poe"])
        #expect(Sending.authors("  ") == [])
    }

    @Test func theFileIsNamedAfterItsBookOrSaysHowMany() {
        #expect(Sending.fileName(titles: ["Walden"]) == "Walden marks.gleeman.json")
        #expect(Sending.fileName(titles: ["Walden", "Middlemarch"]) == "Gleeman marks, 2 books.gleeman.json")
        #expect(Sending.fileName(titles: ["A/B: C?"]) == "A B C marks.gleeman.json")
    }
}

struct MarkdownNoteTests {
    @Test func theNoteIsLaidOutAsVoxCarrelLaysOutItsOwn() {
        let book = walden()
        let note = Sending.markdown(book, [mark(book, at: 768, "The mass of men lead lives of quiet desperation.", note: "The line everyone quotes."),
                                           mark(book, at: 8_071, "Simplify, simplify.")], zone: utc)
        #expect(note == """
        ---
        title: "Walden"
        author: ["Henry David Thoreau"]
        highlights: 2
        ---

        # Walden

        Henry David Thoreau

        ## Highlights

        ### Economy

        > The mass of men lead lives of quiet desperation.

        **Note:** The line everyone quotes.

        Economy, 12:48 · Gleeman · 30 Nov 2026

        ### Where I Lived, and What I Lived For

        > Simplify, simplify.

        Where I Lived, and What I Lived For, 2:14:31 · Gleeman · 30 Nov 2026

        """)
    }

    @Test func aPassageOfSeveralLinesIsQuotedOnEveryLineAndANoteAloneStands() {
        let book = walden()
        let note = Sending.markdown(book, [mark(book, at: 100, "One.\nTwo."), mark(book, at: 200, "", note: "Only a thought.")], zone: utc)
        #expect(note.contains("> One.\n> Two.\n"))
        #expect(note.contains("\n\n**Note:** Only a thought.\n\nEconomy, 3:20"))
    }

    @Test func aTitleWithAColonOrQuoteIsSafeInTheProperties() {
        var book = walden(); book.title = "Walden: \"Life\" in the Woods"
        #expect(Sending.markdown(book, [], zone: utc).contains("title: \"Walden: \\\"Life\\\" in the Woods\"\n"))
    }

    @Test func theNoteIsNamedAfterTheBook() {
        #expect(Sending.noteName("Walden: Life/Woods") == "Walden Life Woods highlights.md")
    }

    @Test func whatTheListenerWroteBelowTheLineIsKeptWhenTheNoteIsWrittenAgain() {
        let old = "old marks\n\(Sending.line)\nMy own thoughts.\n"
        #expect(Sending.kept("new marks\n", over: old) == "new marks\n\(Sending.line)\nMy own thoughts.\n")
        #expect(Sending.kept("new marks\n", over: nil) == "new marks\n\(Sending.line)\n")
        #expect(Sending.kept("new\n", over: "old\r\n\(Sending.line)\r\nMine.\r\n") == "new\n\(Sending.line)\nMine.\r\n", "saved by an editor on Windows")
        #expect(Sending.kept("new\n", over: "old\n\(Sending.line) Mine.") == "new\n\(Sending.line)\n Mine.", "written on the line itself")
    }

    /// VoxCarrel keeps its notes in the same folder under the same names: Gleeman wrote over them and what was written below.
    @Test func aNoteThatIsNotGleemansIsLeftAlone() {
        #expect(Sending.onDisk("# Walden\n<!-- VoxCarrel rewrites everything above this line. -->\nMine.") == .others)
        #expect(Sending.note("new\n", over: .others) == nil)
        #expect(Sending.onDisk(" \n") == .text(" \n"))
        #expect(Sending.otherName("Walden highlights.md") == "Walden Gleeman highlights.md")
    }

    /// The first Emma was removed. The second took its name, and its marks went over what was written under the first's.
    @Test func aNameOnceGivenIsNeverAnotherBooks() {
        let one = Book(title: "Emma", author: "Austen", narrator: "", files: [], chapters: [], hasCover: false, added: Date(timeIntervalSince1970: 1))
        var two = Book(title: "Emma", author: "Austen", narrator: "", files: [], chapters: [], hasCover: false, added: Date(timeIntervalSince1970: 2))
        let first = Sending.noteNames([one, two]), later = Sending.noteNames([two], before: first)
        #expect(later[two.id] == first[two.id] && later[one.id] == "Emma highlights.md")
        two.title = "Persuasion"
        #expect(Sending.noteNames([two], before: later)[two.id] == "Persuasion highlights.md", "one given another title is called by it")
    }

    @Test func plainTextForCopying() {
        let book = walden()
        let text = Sending.text(book, [mark(book, at: 768, "Quiet desperation.", note: "Yes.")])
        #expect(text == "Walden, Henry David Thoreau\n\n\u{201C}Quiet desperation.\u{201D}\nYes.\nEconomy, 12:48\n")
    }
}

struct ReadwiseTests {
    @Test func aMarkIsSaidAsReadwiseTakesAHighlight() throws {
        let book = walden(), one = mark(book, at: 768, "Quiet desperation.", note: "Yes.")
        let said = try #require(Readwise.highlights(book, [one]).first)
        #expect(said.text == "Quiet desperation." && said.title == "Walden" && said.author == "Henry David Thoreau")
        #expect(said.note == "Yes." && said.location == 738 && said.location_type == "time_offset")
        #expect(said.source_type == "gleeman" && said.category == "books")
        #expect(said.highlighted_at == "2026-11-30T00:53:20Z")
    }

    @Test func marksWithNoWordsWaitAndMarksAlreadySentAreNotSentAgain() {
        let book = walden(), sent = mark(book, at: 100, "Sent."), fresh = mark(book, at: 200, "Fresh.")
        let waiting = Readwise.waiting([sent, fresh, mark(book, at: 300, "", note: "No words yet."), mark(book, at: 400, "Binned.", binned: true)], sent: [sent.id])
        #expect(waiting.map(\.id) == [fresh.id])
    }

    @Test func theRequestCarriesTheTokenAndTheHighlights() throws {
        let book = walden(), request = try Readwise.request(key: .token("abc"), Readwise.highlights(book, [mark(book, at: 768, "Quiet desperation.")]))
        #expect(request.url?.absoluteString == "https://readwise.io/api/v2/highlights/" && request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Token abc")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try #require(request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect((body["highlights"] as? [[String: Any]])?.first?["text"] as? String == "Quiet desperation.")
    }

    @Test func aLongPassageIsCutToWhatReadwiseTakes() {
        let book = walden()
        #expect(Readwise.highlights(book, [mark(book, at: 768, String(repeating: "a", count: 9_000))]).first?.text.count == 8_191)
    }
}

struct ChangedMarkTests {
    private let book = walden()

    @Test func aNoteAddedAfterAMarkWentIsStillToSend() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        var one = mark(book, at: 768, "Quiet desperation.")
        let store = SentStore(folder: folder)
        try await store.tell([one])
        #expect(try await Readwise.changed([one], said: store.told()).isEmpty)
        one.note = "Yes."
        #expect(try await Readwise.changed([one], said: SentStore(folder: folder).told()).map(\.id) == [one.id])
        #expect(Readwise.changed([one], said: [:]).isEmpty)
    }

    @Test func onlyWhatChangedIsSaid() throws {
        var one = mark(book, at: 768, "Quiet desperation.", note: "Yes.")
        let old = Readwise.Said(one)
        one.note = ""
        let request = try Readwise.update(key: .token("abc"), 13, from: old, to: .init(one))
        #expect(request.url?.absoluteString == "https://readwise.io/api/v2/highlights/13/" && request.httpMethod == "PATCH")
        #expect(try JSONDecoder().decode([String: String].self, from: #require(request.httpBody)) == ["note": ""])
    }

    @Test func theHighlightIsFoundByWhenAndWhereItWasMade() throws {
        let one = mark(book, at: 768, "Quiet desperation."), said = Readwise.Said(one)
        #expect(Readwise.find(key: .token("abc"), one).url?.query() == "highlighted_at__gt=2026-11-30T00:53:19Z&highlighted_at__lt=2026-11-30T00:53:21Z")
        #expect(Readwise.found(Data(#"{"results":[{"id":12,"location":5},{"id":13,"location":738}]}"#.utf8), said: said) == 13)
        #expect(Readwise.found(Data(#"{"results":[]}"#.utf8), said: said) == nil)
    }
}

struct SentTests {
    @Test func whatWasSentIsRememberedAcrossLaunches() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let one = UUID(), two = UUID()
        try await SentStore(folder: folder).remember([one], to: "readwise")
        let again = SentStore(folder: folder)
        #expect(try await again.sent(to: "readwise") == [one])
        try await again.remember([two, one], to: "readwise")
        #expect(try await again.sent(to: "readwise") == [one, two])
        #expect(try await again.sent(to: "notes").isEmpty)
    }

    /// One that could not be read counted as empty: every mark went to Readwise again.
    @Test func whileWhatWentCannotBeReadNothingIsSent() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), one = UUID()
        try await SentStore(folder: folder).remember([one], to: "readwise")
        let file = folder.appending(path: "sent.json")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let store = SentStore(folder: folder)
        await #expect(throws: SavedFileUnreadable.self) { try await store.sent(to: "readwise") }
        await #expect(throws: SavedFileUnreadable.self) { try await store.remember([UUID()], to: "readwise") }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(try await store.sent(to: "readwise") == [one])
    }
}

struct SpreadsheetTests {
    /// A note that starts "- call Ann" is a sum to Excel, and a book's title can come from anywhere.
    @Test func nothingInACellIsRunAsASum() {
        #expect(["=1+1", "+1", "- call Ann", "@me"].map(Sending.cell) == ["'=1+1", "'+1", "'- call Ann", "'@me"])
        #expect(Sending.cell("=A1,B1") == "\"'=A1,B1\"")
        #expect(Sending.cell("Well-read = good") == "Well-read = good")
    }

    @Test func booksOfOneTitleHaveNotesOfTheirOwn() {
        func emma(_ author: String, _ narrator: String, _ day: Double) -> Book {
            Book(title: "Emma", author: author, narrator: narrator, files: [], chapters: [], hasCover: false, added: Date(timeIntervalSince1970: day))
        }
        let books = [emma("Austen", "Ann", 3), emma("Austen", "Bea", 1), emma("Austen", "Cat", 2), emma("Austen", "Ann", 4)], names = Sending.noteNames(books)
        #expect(names[books[1].id] == "Emma highlights.md", "the first added keeps the name it has had")
        #expect(names[books[2].id] == "Emma (Austen) highlights.md")
        #expect(names[books[0].id] == "Emma (Austen, Ann) highlights.md")
        #expect(Set(names.values).count == 4)
    }

    /// The phone takes names of 255 bytes at most: a longer one made no file at all.
    @Test func aVeryLongTitleStillMakesAFile() {
        let long = String(repeating: "Émile ", count: 80)
        for name in [Sending.fileName(titles: [long]), Sending.noteName(long), Sending.spreadsheetName(titles: [long])] {
            #expect(name.utf8.count <= 255 && name.hasPrefix("Émile Émile"))
        }
    }

    @Test func eachKeptMarkIsOneRowUnderAHeader() {
        let book = walden()
        let csv = Sending.spreadsheet([(book, [mark(book, at: 7_100, "I went to the woods.", note: "For the talk."), mark(book, at: 90, "", kept: false)])], zone: utc)
        let lines = csv.split(separator: "\r\n", omittingEmptySubsequences: false).map(String.init)
        #expect(lines[0] == "Book,Author,Chapter,Time,Words,Note,Made")
        #expect(lines[1] == "Walden,Henry David Thoreau,\"Where I Lived, and What I Lived For\",1:58:20,I went to the woods.,For the talk.,2026-11-30")
        #expect(lines.count == 3 && lines[2].isEmpty)
    }

    @Test func aCommaQuoteOrLineBreakIsQuotedSoTheRowStaysWhole() {
        let book = walden()
        let csv = Sending.spreadsheet([(book, [mark(book, at: 60, "He said \"go\",\nthen left.")])], zone: utc)
        #expect(csv.contains(",\"He said \"\"go\"\",\nthen left.\","))
    }

    @Test func severalBooksFollowEachOtherInOneFile() {
        let one = walden(), two = Book(title: "Emma", author: "Jane Austen", narrator: "", files: [BookFile(name: "Emma.m4b", duration: 900, fingerprint: "e")], chapters: [], hasCover: false, added: day)
        let csv = Sending.spreadsheet([(one, [mark(one, at: 60, "A.")]), (two, [mark(two, at: 61, "B.")])], zone: utc)
        #expect(csv.split(separator: "\r\n").map { $0.split(separator: ",").first.map(String.init) ?? "" } == ["Book", "Walden", "Emma"])
        #expect(Sending.spreadsheetName(titles: ["Walden"]) == "Walden marks.csv")
        #expect(Sending.spreadsheetName(titles: ["Walden", "Emma"]) == "Gleeman marks, 2 books.csv")
    }

struct NoteOnDiskTests {
    @Test func aNoteThatCannotBeReadIsNotWrittenOver() {
        #expect(Sending.note("new marks\n", over: .unreadable) == nil)
    }

    @Test func aNoteThatWasReadKeepsWhatWasWrittenBelowTheLine() {
        #expect(Sending.note("new marks\n", over: .text("old\n\(Sending.line)\nMine.\n")) == "new marks\n\(Sending.line)\nMine.\n")
        #expect(Sending.note("new marks\n", over: .none) == "new marks\n\(Sending.line)\n")
    }
}
}
