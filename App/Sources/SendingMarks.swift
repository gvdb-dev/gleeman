import GleemanKit
import SwiftUI

/// One more place a book's marks can go, offered in the menu on the marks screen.
struct MarkAction {
    let name: String
    /// The small line under the name, such as how many marks are new.
    let note: @MainActor (Model, Book) async -> String?
    let run: @MainActor (Model, Book) async -> Void
}

/// What the share sheet is given for a book: a file for VoxCarrel and a Markdown note, made ahead so sharing is one tap.
struct ReadyToSend: Equatable {
    var file: URL?
    var note: URL?
    var text = ""
    var count = 0
}

extension Model {
    /// Where files made for sharing are put. Emptied by the system, and written over each time.
    private static var outbox: URL { FileManager.default.temporaryDirectory.appending(path: "Sending") }

    private func write(_ data: Data, as name: String) -> URL? {
        let url = Self.outbox.appending(path: name)
        try? FileManager.default.createDirectory(at: Self.outbox, withIntermediateDirectories: true)
        return (try? data.write(to: url, options: .atomic)) != nil ? url : nil
    }

    /// Every book that has marks to send, with them.
    func marksToSend() async -> [(book: Book, marks: [Mark])] {
        var all: [(book: Book, marks: [Mark])] = []
        for book in await library.books() {
            let out = Sending.marks((try? await marks.marks(for: book.id)) ?? [])
            if !out.isEmpty { all.append((book, out)) }
        }
        return all
    }

    /// One book's marks, ready for the share sheet.
    func ready(_ book: Book) async -> ReadyToSend {
        let all = (try? await marks.marks(for: book.id)) ?? [], out = Sending.marks(all)
        guard !out.isEmpty else { return ReadyToSend() }
        let file = (try? Sending.data(Sending.file([(book, all)], now: .now))).flatMap { write($0, as: Sending.fileName(titles: [book.title])) }
        let note = write(Data(Sending.markdown(book, all).utf8), as: Sending.noteName(book.title))
        return ReadyToSend(file: file, note: note, text: Sending.text(book, all), count: out.count)
    }

    /// Every book's marks as one file.
    func readyAll() async -> (file: URL?, marks: Int, books: Int) {
        let all = await marksToSend()
        guard !all.isEmpty, let data = try? Sending.data(Sending.file(all, now: .now)) else { return (nil, 0, 0) }
        return (write(data, as: Sending.fileName(titles: all.map(\.book.title))), all.reduce(0) { $0 + $1.marks.count }, all.count)
    }

    /// Tells whatever sends marks by itself that marks of this book were kept.
    func kept(in book: Book) async {
        for told in extensions.onKept { await told(self, book) }
    }
}
