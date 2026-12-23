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
    /// How many times the file was written, for the tests.
    private(set) var saves = 0

    private struct Kept: Codable {
        var books: [Book] = []
        /// The ID each removed book had, by its file's fingerprint, so its marks join up if it comes back.
        var removed: [String: UUID] = [:]
        /// Missing in a library file from before folders could be linked.
        var folders: [LinkedFolder]?
        /// Linked books the listener removed, by fingerprint, so they are not listed again.
        var hidden: [String]?
        /// Books whose file was asked for its series, so each is read once.
        var askedSeries: Set<UUID>?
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

    /// The books with no series whose file was not asked for one.
    func booksToAskForSeries() -> [Book] {
        kept.books.filter { !$0.hasSeries && kept.askedSeries?.contains($0.id) != true }
    }

    /// Notes what the files of many books say of their series, with one save. A series that is there stays. Returns how many books got one.
    func note(series answers: [UUID: SeriesFinder.Answer]) throws -> Int {
        var next = kept, found = 0
        for index in next.books.indices {
            guard !next.books[index].hasSeries, let name = answers[next.books[index].id]?.name else { continue }
            (next.books[index].series, next.books[index].seriesNumber) = (name, answers[next.books[index].id]?.number)
            found += 1
        }
        next.askedSeries = (kept.askedSeries ?? []).union(answers.keys).intersection(next.books.map(\.id))
        try save(next)
        return found
    }

    /// Notes the numbers of many books with one save, and none when nothing is new.
    public func note(_ numbers: [UUID: BookNumbers]) throws {
        var next = kept
        for index in next.books.indices { if let found = numbers[next.books[index].id] { next.books[index].numbers = found } }
        if next.books != kept.books { try save(next) }
    }

    /// Deletes the book's audio and cover. Its marks and its place are kept.
    public func remove(_ id: UUID) throws {
        guard let book = book(id) else { return }
        var next = kept
        next.books.removeAll { $0.id == id }
        for file in book.files { next.removed[file.fingerprint] = id }
        if book.link != nil { next.hidden = (kept.hidden ?? []) + book.files.map(\.fingerprint) }
        try save(next)
        try? FileManager.default.removeItem(at: folder(for: id))
    }

    public func folders() -> [LinkedFolder] { kept.folders ?? [] }

    public func hidden() -> Set<String> { Set(kept.hidden ?? []) }

    public func link(_ folder: LinkedFolder) throws {
        var next = kept
        next.folders = (kept.folders ?? []).filter { $0.id != folder.id } + [folder]
        // Linking a folder again brings back the books removed from it.
        next.hidden = kept.hidden?.filter { !$0.hasPrefix(Linking.fingerprint(folder: folder.name, path: "")) }
        try save(next)
    }

    /// Takes a folder's books off the list and frees their copies. Their marks and places are kept, and the folder is not touched.
    public func unlink(_ id: UUID) throws {
        var next = kept
        let gone = kept.books.filter { $0.link?.folder == id }
        next.books.removeAll { $0.link?.folder == id }
        for book in gone { for file in book.files { next.removed[file.fingerprint] = book.id } }
        next.folders = (kept.folders ?? []).filter { $0.id != id }
        try save(next)
        for book in gone { try? FileManager.default.removeItem(at: folder(for: book.id)) }
    }

    /// Whether the book's audio is on this phone, inside Gleeman: every file of it.
    public nonisolated func hasAudio(_ book: Book) -> Bool {
        // A book listed by a server has one file with no name until it is fetched: that is not a file that is here.
        !book.files.isEmpty && book.files.allSatisfy { !$0.name.isEmpty && FileManager.default.fileExists(atPath: folder(for: book.id).appending(path: $0.name).path) }
    }

    /// Deletes Gleeman's copy of a linked book's audio. The cover and everything known about the book stay.
    public nonisolated func free(_ book: Book) {
        guard book.link != nil else { return }
        for file in book.files where !file.name.isEmpty { try? FileManager.default.removeItem(at: folder(for: book.id).appending(path: file.name)) }
    }

    /// Puts these books in the place of those, in one step: for joining and splitting. No file is touched, and nothing is hidden.
    public func replace(_ old: [UUID], with new: [Book]) throws {
        var next = kept
        for book in kept.books where old.contains(book.id) { for file in book.files { next.removed[file.fingerprint] = book.id } }
        next.books.removeAll { old.contains($0.id) || new.map(\.id).contains($0.id) }
        next.books += new
        try save(next)
    }

    /// Where a book's audio and cover are kept.
    public nonisolated func folder(for id: UUID) -> URL { root.appending(path: "Books").appending(path: id.uuidString) }

    private func save(_ next: Kept) throws {
        try Self.encoder.encode(next).write(to: file, options: .atomic)
        saves += 1
        kept = next
    }

    private static let decoder = JSONDecoder()
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()
}
