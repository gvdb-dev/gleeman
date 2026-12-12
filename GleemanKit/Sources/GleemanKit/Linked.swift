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
        let known = Set(books.compactMap { $0.link?.folder == folder.id ? $0.link?.path : nil })
        return found.filter { !known.contains($0.path) && !hidden.contains(fingerprint(folder: folder.name, path: $0.path)) }
    }

    /// A book for a file that has not been read yet: named after the file, with no length.
    public static func book(for file: FoundFile, in folder: LinkedFolder, id: UUID) -> Book {
        let name = (file.path as NSString).lastPathComponent, title = (name as NSString).deletingPathExtension
        var book = Book(id: id, title: title, author: "", narrator: "",
                        files: [BookFile(name: name, duration: 0, fingerprint: fingerprint(folder: folder.name, path: file.path))],
                        chapters: [Chapter(title: title, start: 0)], hasCover: false)
        book.link = BookLink(folder: folder.id, path: file.path)
        return book
    }

    /// Whether the file is no longer the one Gleeman copied: another size, or a later date.
    public static func changed(_ book: Book, found: FoundFile) -> Bool {
        guard let link = book.link, let size = link.size else { return false }
        if size != found.size { return true }
        guard let then = link.modified, let now = found.modified else { return false }
        return now.timeIntervalSince(then) > 1
    }
}

public enum Keeping {
    /// Whether a book's file should be on this phone, inside Gleeman.
    public static func wants(_ book: Book, started: Bool, open: Bool, keepsStarted: Bool, freesFinished: Bool) -> Bool {
        if book.link == nil || open { return true }
        if let keep = book.keep { return keep }
        return keepsStarted && started && !(book.finished && freesFinished)
    }
}
