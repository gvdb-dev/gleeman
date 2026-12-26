import GleemanKit
import SwiftUI

/// One more place a book's marks can go, offered in the menu on the marks screen.
struct MarkAction {
    let name: String
    /// The small line under the name, such as how many marks are new.
    let note: @MainActor (Model, Book) async -> String?
    let run: @MainActor (Model, Book) async -> Void
}

/// One more place several books' marks can go at once, offered on the sheet for sending all marks.
struct AllMarkAction {
    let name: String
    let note: String
    /// Drawn with a PRO tag, for something not yet bought.
    let pro: @MainActor () -> Bool
    let run: @MainActor (Model, [Book]) async -> Void
}

/// What the share sheet is given for a book: a file for VoxCarrel and a Markdown note, made ahead so sharing is one tap.
struct ReadyToSend: Equatable {
    var file: URL?
    var note: URL?
    /// The marks as a spreadsheet, one row a mark.
    var sheet: URL?
    var text = ""
    var count = 0
}

extension Model {
    /// Where files made for sharing are put. Emptied by the system, and written over each time.
    private nonisolated static var outbox: URL { FileManager.default.temporaryDirectory.appending(path: "Sending") }

    /// Takes away the copies made for sharing, which hold notes: all at the start, and one book's when it is forgotten.
    func clearOutbox(of book: Book? = nil) {
        guard let book else { try? FileManager.default.removeItem(at: Self.outbox); return }
        for name in [MapDoor.fileName(for: book.title), Sending.fileName(titles: [book.title]), Sending.noteName(book.title), Sending.spreadsheetName(titles: [book.title])] {
            try? FileManager.default.removeItem(at: Self.outbox.appending(path: name))
        }
    }

    func write(_ data: Data, as name: String) -> URL? {
        let made = Self.put(data, as: name)
        if made == nil { notMade() }
        return made
    }

    private nonisolated static func put(_ data: Data, as name: String) -> URL? {
        let url = outbox.appending(path: name)
        try? FileManager.default.createDirectory(at: outbox, withIntermediateDirectories: true)
        return (try? data.write(to: url, options: .atomic)).map { url }
    }

    private func notMade() { Task { [log] in await log.write("file to send not made") } }

    /// A book's marks. Ones that cannot be read are said so in the log, or a book would be left out with no word of it.
    private func readMarks(_ book: Book) async -> [Mark] {
        do { return try await marks.marks(for: book.id) } catch {
            await log.write("marks not read", ["why": "\(error)"])
            return []
        }
    }

    /// Every book that has marks to send, with them.
    func marksToSend() async -> [(book: Book, marks: [Mark])] {
        var all: [(book: Book, marks: [Mark])] = []
        for book in await library.books() {
            let out = Sending.marks(await readMarks(book))
            if !out.isEmpty { all.append((book, out)) }
        }
        return all
    }

    /// One book's marks, ready for the share sheet.
    func ready(_ book: Book) async -> ReadyToSend { await ready([(book, await readMarks(book))]) }

    /// Every book's marks as one file.
    func readyAll() async -> (file: URL?, marks: Int, books: Int) {
        let all = await marksToSend()
        guard !all.isEmpty, let data = try? Sending.data(Sending.file(all, now: .now)) else { return (nil, 0, 0) }
        return (write(data, as: Sending.fileName(titles: all.map(\.book.title))), all.reduce(0) { $0 + $1.marks.count }, all.count)
    }

    /// Books' marks, ready for the share sheet: a Markdown note with a heading for each, plain text, a spreadsheet, and a file for VoxCarrel.
    /// Made away from the screen's own work: there can be thousands.
    func ready(_ books: [(book: Book, marks: [Mark])]) async -> ReadyToSend {
        let made = await Task.detached {
            let out = books.filter { !Sending.marks($0.marks).isEmpty }
            guard !out.isEmpty else { return ReadyToSend() }
            let titles = out.map(\.book.title), one = titles.count == 1
            let file = (try? Sending.data(Sending.file(out, now: .now))).flatMap { Self.put($0, as: Sending.fileName(titles: titles)) }
            let note = Self.put(Data((one ? Sending.markdown(out[0].book, out[0].marks) : Sending.markdown(all: out)).utf8), as: one ? Sending.noteName(titles[0]) : "Gleeman marks, \(titles.count) books.md")
            let sheet = Self.put(Data(Sending.spreadsheet(out).utf8), as: Sending.spreadsheetName(titles: titles))
            return ReadyToSend(file: file, note: note, sheet: sheet, text: one ? Sending.text(out[0].book, out[0].marks) : Sending.text(all: out), count: out.reduce(0) { $0 + Sending.marks($1.marks).count })
        }.value
        if made.count > 0, made.file == nil || made.note == nil || made.sheet == nil { notMade() }
        return made
    }

    /// Tells whatever sends marks by itself that marks of this book were kept.
    func kept(in book: Book) async {
        for told in extensions.onKept { await told(self, book) }
    }
}
