import Foundation

/// Finds the series of books that were added before their tags could be read.
public struct SeriesFinder: Sendable {
    public typealias Read = @Sendable (URL) async throws -> (name: String?, number: Double?)
    private let library: Library
    private let read: Read

    public init(library: Library, read: @escaping Read) {
        self.library = library
        self.read = read
    }

    /// Reads the first file of each book with no series, once. Only files inside Gleeman are looked at: a book that is still in its folder,
    /// a cloud or on a server is not fetched, and says its series when it comes. Returns how many books got one.
    public func run() async -> Int {
        var found = 0, answers: [UUID: Answer] = [:]
        for book in await library.booksToAskForSeries() {
            guard let file = book.files.first, !file.name.isEmpty else { continue }
            let url = library.folder(for: book.id).appending(path: file.name)
            // One that cannot be read now is asked again another time.
            guard FileManager.default.fileExists(atPath: url.path), let said = try? await read(url) else { continue }
            answers[book.id] = Answer(name: said.name, number: said.number)
            // The library's file is written whole, so once for many books. A run that is cut short loses no more than these.
            if answers.count == 500 {
                found += (try? await library.note(series: answers)) ?? 0
                answers = [:]
            }
        }
        if !answers.isEmpty { found += (try? await library.note(series: answers)) ?? 0 }
        return found
    }

    /// What a book's file said of its series: nothing, when it has none.
    struct Answer: Sendable {
        var name: String?
        var number: Double?
    }
}
