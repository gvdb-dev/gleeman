import Foundation

public enum LibraryError: Error, Equatable {
    case unreadable
    /// Another book already has this file.
    case alreadyHere(UUID)
}

/// The books on this phone. Kept in one file, written whole each time and swapped in.
public actor Library {
    public nonisolated let root: URL
    private let file: URL
    private var kept: Kept

    private struct Kept: Codable {
        var books: [Book] = []
        /// The ID each removed book had, by its file's fingerprint, so its marks join up if it comes back.
        var removed: [String: UUID] = [:]
    }

    /// Throws `.unreadable` if there is a library file that cannot be read. It is left as it is.
    public init(folder: URL) throws {
        root = folder
        file = folder.appending(path: "library.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var books = folder.appending(path: "Books")
        try FileManager.default.createDirectory(at: books, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? books.setResourceValues(values)
        if FileManager.default.fileExists(atPath: file.path) {
            guard let data = try? Data(contentsOf: file), let kept = try? Self.decoder.decode(Kept.self, from: data) else { throw LibraryError.unreadable }
            self.kept = kept
        } else {
            kept = Kept()
        }
    }

    public func books() -> [Book] { kept.books }

    public func book(_ id: UUID) -> Book? { kept.books.first { $0.id == id } }

    /// The book played most recently, else the one added most recently.
    public func latest() -> Book? {
        kept.books.filter { $0.lastPlayed != nil }.max { $0.lastPlayed! < $1.lastPlayed! } ?? kept.books.max { $0.added < $1.added }
    }

    /// The ID a removed book with this file had, else a new one.
    public func id(forFingerprint fingerprint: String) -> UUID { kept.removed[fingerprint] ?? UUID() }

    /// Adds a book, or replaces the one with the same ID. Refuses a file that another book already has.
    public func add(_ book: Book) throws {
        let prints = Set(book.files.map(\.fingerprint))
        if let twin = kept.books.first(where: { other in other.id != book.id && other.files.contains { prints.contains($0.fingerprint) } }) {
            throw LibraryError.alreadyHere(twin.id)
        }
        var next = kept
        next.books.removeAll { $0.id == book.id }
        next.books.append(book)
        for file in book.files { next.removed[file.fingerprint] = nil }
        try save(next)
    }

    public func update(_ id: UUID, _ change: @Sendable (inout Book) -> Void) throws {
        guard let index = kept.books.firstIndex(where: { $0.id == id }) else { return }
        var next = kept
        change(&next.books[index])
        try save(next)
    }

    /// Deletes the book's audio and cover. Its marks and its place are kept.
    public func remove(_ id: UUID) throws {
        guard let book = book(id) else { return }
        var next = kept
        next.books.removeAll { $0.id == id }
        for file in book.files { next.removed[file.fingerprint] = id }
        try save(next)
        try? FileManager.default.removeItem(at: folder(for: id))
    }

    /// Where a book's audio and cover are kept.
    public nonisolated func folder(for id: UUID) -> URL { root.appending(path: "Books").appending(path: id.uuidString) }

    private func save(_ next: Kept) throws {
        try Self.encoder.encode(next).write(to: file, options: .atomic)
        kept = next
    }

    private static let decoder = JSONDecoder()
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()
}
