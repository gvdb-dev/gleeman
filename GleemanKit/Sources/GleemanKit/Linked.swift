import Foundation

/// A folder the listener linked. Its books stay in it, and Gleeman lists them.
public struct LinkedFolder: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// How the phone finds the folder again.
    public var bookmark: Data
    public var added: Date
    /// Whether the folder is in iCloud Drive, as far as could be told when it was linked.
    public var inCloud: Bool?

    public init(id: UUID = UUID(), name: String, bookmark: Data, added: Date = .now) {
        self.id = id
        self.name = name
        self.bookmark = bookmark
        self.added = added
    }
}

/// Where a linked book's file is, and what it was when Gleeman last copied it.
public struct BookLink: Codable, Equatable, Sendable {
    public var folder: UUID
    /// The file's path inside the folder.
    public var path: String
    /// Nil until the file has been copied once.
    public var size: Int64?
    public var modified: Date?
    /// How long a server says the book is, before its files are here.
    public var seconds: Double?

    public init(folder: UUID, path: String, size: Int64? = nil, modified: Date? = nil) {
        self.folder = folder
        self.path = path
        self.size = size
        self.modified = modified
    }
}

/// A file seen in a linked folder.
public struct FoundFile: Equatable, Sendable {
    public var path: String
    public var size: Int64
    public var modified: Date?

    public init(path: String, size: Int64, modified: Date?) {
        self.path = path
        self.size = size
        self.modified = modified
    }
}

public enum Linking {
    /// A file that iCloud has not fetched can be listed as ".Name.m4b.icloud".
    public static func realName(_ name: String) -> String {
        guard name.hasPrefix("."), name.hasSuffix(".icloud") else { return name }
        return String(name.dropFirst().dropLast(7))
    }

    public static func isBook(_ name: String) -> Bool {
        !name.hasPrefix(".") && ["m4b", "m4a", "mp3"].contains((name as NSString).pathExtension.lowercased())
    }

    /// Stands in for a fingerprint, which needs the file itself. The same for the same file if the folder is linked again.
    public static func fingerprint(folder: String, path: String) -> String { "link:\(folder)/\(path)" }

    /// The files that no book of this folder has yet, leaving out books the listener removed.
    public static func new(_ found: [FoundFile], in folder: LinkedFolder, books: [Book], hidden: Set<String>) -> [FoundFile] {
        let known = Set(books.filter { $0.link?.folder == folder.id }.flatMap(paths))
        return found.filter { !known.contains($0.path) && !hidden.contains(fingerprint(folder: folder.name, path: $0.path)) }
    }

    /// Sorts files into books: numbered parts in the same folder are one book.
    public static func groups(_ found: [FoundFile]) -> [[FoundFile]] {
        var books: [[FoundFile]] = []
        for (directory, files) in Dictionary(grouping: found, by: { ($0.path as NSString).deletingLastPathComponent }) {
            let named = Dictionary(files.map { (($0.path as NSString).lastPathComponent, $0) }) { first, _ in first }
            for group in Parts.groups(files.map { Part(name: ($0.path as NSString).lastPathComponent) }) {
                books.append(group.compactMap { named[$0.name] })
            }
        }
        return books.filter { !$0.isEmpty }.sorted { $0[0].path < $1[0].path }
    }

    /// A book for files that have not been read yet: named after the file or its folder, with no length.
    public static func book(for files: [FoundFile], in folder: LinkedFolder, id: UUID) -> Book {
        let names = files.map { ($0.path as NSString).lastPathComponent }, directory = ((files.first?.path ?? "") as NSString).deletingLastPathComponent
        let title = files.count == 1 ? (names[0] as NSString).deletingPathExtension : Parts.title(names: names, directory: (directory as NSString).lastPathComponent)
        var book = Book(id: id, title: title, author: "", narrator: "",
                        files: zip(files, names).map { BookFile(name: $1, duration: 0, fingerprint: fingerprint(folder: folder.name, path: $0.path), path: $0.path) },
                        chapters: [Chapter(title: title, start: 0)], hasCover: false)
        book.link = BookLink(folder: folder.id, path: files.first?.path ?? "")
        return book
    }

    /// The paths of a linked book's files inside its folder.
    public static func paths(_ book: Book) -> [String] {
        guard let link = book.link else { return [] }
        return book.files.count == 1 ? [book.files[0].path ?? link.path] : book.files.compactMap(\.path)
    }

    /// Whether the book's files are no longer the ones Gleeman copied: another size, or a later date. `found` is what its folder lists now.
    public static func changed(_ book: Book, found: [FoundFile]) -> Bool {
        changed(book, files: paths(book).compactMap { path in found.first { $0.path == path } })
    }

    /// The same, with the book's own files as its folder lists them now.
    public static func changed(_ book: Book, files mine: [FoundFile]) -> Bool {
        guard let link = book.link, let size = link.size else { return false }
        guard mine.count == book.files.count, !mine.isEmpty else { return false }
        if size != mine.reduce(0, { $0 + $1.size }) { return true }
        guard let then = link.modified, let now = mine.compactMap(\.modified).max() else { return false }
        return now.timeIntervalSince(then) > 1
    }
}

public enum Keeping {
    /// Whether a book's file should be on this phone, inside Gleeman.
    /// `ahead` is true for a book that is fetched by itself, such as every book of a Mac.
    public static func wants(_ book: Book, started: Bool, open: Bool, keepsStarted: Bool, freesFinished: Bool, ahead: Bool = false) -> Bool {
        if book.link == nil || open { return true }
        if let keep = book.keep { return keep }
        if ahead, !(book.finished && freesFinished) { return true }
        return keepsStarted && started && !(book.finished && freesFinished)
    }
}
