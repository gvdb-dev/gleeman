import Foundation

/// Finds the chapters of books that were added before they could be read: an M4B's in a language that is not the phone's, and an MP3's.
public struct ChapterFinder: Sendable {
    public typealias Read = @Sendable (URL) async throws -> [RawChapter]
    private let library: Library
    private let read: Read

    public init(library: Library, read: @escaping Read) {
        self.library = library
        self.read = read
    }

    /// Reads each book's files that have but one chapter, once. Only books wholly inside Gleeman are looked at: one that is still in its
    /// folder, a cloud or on a server is not fetched, and gets its chapters when it comes. `busy` says which of these books are in use
    /// and must not change now: they are asked another time. Returns the books that got chapters.
    public func run(busy: @Sendable (Set<UUID>) async -> Set<UUID> = { _ in [] }) async -> Set<UUID> {
        var changed: Set<UUID> = [], answers: [UUID: Answer] = [:]
        func note() async {
            let waits = await busy(Set(answers.keys))
            let found = (try? await library.note(chapters: answers.filter { !waits.contains($0.key) })) ?? []
            changed.formUnion(found)
            answers = [:]
            await library.finishMoves(of: Array(found))
        }
        // Those that could not be finished the last time.
        let left = await library.chapterMoves()
        if !left.isEmpty {
            let waits = await busy(Set(left))
            await library.finishMoves(of: left.filter { !waits.contains($0) })
        }
        for book in await library.booksToAskForChapters() {
            guard let answer = await ask(book) else { continue }
            answers[book.id] = answer
            // The library's file is written whole, so once for many books. A run that is cut short loses no more than these.
            if answers.count == 500 { await note() }
        }
        if !answers.isEmpty { await note() }
        return changed
    }

    /// The same for one book, as it is about to be opened. Returns it as the library has it now.
    public func fill(_ book: Book) async -> Book {
        if await library.asksForChapters(book.id), let now = await library.book(book.id), let answer = await ask(now) { _ = try? await library.note(chapters: [book.id: answer]) }
        await library.finishMoves(of: [book.id])
        return await library.book(book.id) ?? book
    }

    /// Nil when it is not all here, or cannot be read now: it is asked again another time.
    private func ask(_ book: Book) async -> Answer? {
        guard library.hasAudio(book) else { return nil }
        let folder = library.folder(for: book.id)
        // A file that starts a chapter and has no other in it.
        var parts: [(chapters: [Chapter], start: Double)] = [], start = 0.0, next = book.chapters[...]
        for file in book.files {
            let inside = next.prefix { $0.start < start + file.duration - 0.001 }
            parts.append((Array(inside), start))
            next = next.dropFirst(inside.count)
            start += file.duration
        }
        var chapters: [Chapter] = []
        for (file, part) in zip(book.files, parts) {
            guard part.chapters.count == 1, abs(part.chapters[0].start - part.start) < 0.001, FileChapters.canHave(file.name) else { chapters += part.chapters; continue }
            guard let raw = try? await read(folder.appending(path: file.name)) else { return nil }
            let own = raw.count > 1 ? tidy(raw, duration: file.duration, bookTitle: part.chapters[0].title) : []
            chapters += own.count > 1 ? own.map { Chapter(title: $0.title, start: part.start + $0.start) } : part.chapters
        }
        return Answer(had: book.chapters, chapters: chapters + next)
    }

    /// The chapters a book had when its files were read, and those it has with what they said.
    struct Answer: Sendable {
        var had: [Chapter]
        var chapters: [Chapter]
    }
}
