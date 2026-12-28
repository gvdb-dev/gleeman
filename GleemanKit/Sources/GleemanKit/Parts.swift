import Foundation

/// One audio file, as far as it is known before it becomes a book or part of one.
public struct Part: Equatable, Sendable {
    public var name: String
    /// The book the file's tags name, if they do.
    public var album: String?
    public var track: Int?

    public init(name: String, album: String? = nil, track: Int? = nil) {
        self.name = name
        self.album = album
        self.track = track
    }
}

/// Which files are parts of one book, in what order, and what their chapters are called.
public enum Parts {
    /// Sorts files into books. Files go together when their tags name the same book, when their names are the same apart from a number,
    /// or (with `leading`) when every loose file left starts with a number. A book of one file is a group of one.
    public static func groups(_ parts: [Part], leading: Bool = true) -> [[Part]] {
        var left = parts.sorted { before($0.name, $1.name) }, books: [[Part]] = []
        func take(_ group: [Part]) {
            books.append(ordered(group))
            left.removeAll { part in group.contains { $0.name == part.name } }
        }
        for group in Dictionary(grouping: left.filter { key($0.album) != nil }, by: { key($0.album)! }).values where group.count > 1 { take(group) }
        for (shape, group) in Dictionary(grouping: left.filter { key($0.album) == nil }, by: { skeleton($0.name) }) where group.count > 1 && shape.contains("#") { take(group) }
        let loose = left.filter { key($0.album) == nil && ($0.name as NSString).pathExtension.lowercased() != "m4b" }
        if leading, loose.count > 1, Set(loose.compactMap { leadingNumber($0.name) }).count == loose.count { take(loose) }
        for part in left { books.append([part]) }
        return books.sorted { before($0[0].name, $1[0].name) }
    }

    /// By track number when every file has its own, else by name, with numbers read as numbers.
    public static func ordered(_ parts: [Part]) -> [Part] {
        let tracks = parts.compactMap(\.track)
        if tracks.count == parts.count, Set(tracks).count == parts.count { return parts.sorted { $0.track! < $1.track! } }
        return parts.sorted { before($0.name, $1.name) }
    }

    /// The file's own title, unless that is only the book's name; else its file name without the number in front.
    public static func chapterTitle(fileName: String, title: String?, album: String?, number: Int) -> String {
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty, key(title) != key(album) { return title }
        let name = stripped(fileName)
        return name.isEmpty ? "Chapter \(number)" : name
    }

    /// A name for a book whose files do not say: its folder, else what its files' names share, else the first file's name.
    public static func title(names: [String], directory: String?) -> String {
        // A folder that holds everything, such as Downloads, names nothing.
        let general = ["documents", "downloads", "inbox", "tmp", "desktop", "audiobooks", "books", "music"]
        if let directory = directory?.trimmingCharacters(in: .whitespaces), !directory.isEmpty, !general.contains(directory.lowercased()) { return directory }
        let stems = names.map { ($0 as NSString).deletingPathExtension }
        guard let first = stems.first else { return "" }
        if stems.count > 1, Set(names.map(skeleton)).count == 1 {
            let shared = first.replacing(/\d+/, with: "").trimmingCharacters(in: CharacterSet(charactersIn: " -_.,()[]"))
            if !shared.isEmpty { return shared }
        }
        return first
    }

    /// One chapter for each file, where it starts in the book. A file with chapters inside keeps them.
    public static func chapters(_ files: [(title: String, duration: Double, chapters: [RawChapter])]) -> [Chapter] {
        var all: [Chapter] = [], start = 0.0
        for file in files {
            let own = file.chapters.count > 1 ? tidy(file.chapters, duration: file.duration, bookTitle: file.title) : [Chapter(title: file.title, start: 0)]
            all += own.map { Chapter(title: $0.title, start: start + $0.start) }
            start += file.duration
        }
        return all
    }

    /// The other one-file books that are parts of the same book as this one, in order with it left out.
    public static func mates(of book: Book, in books: [Book]) -> [Book] {
        guard book.files.count == 1 else { return [] }
        func folder(_ other: Book) -> String? { other.link.map { "\($0.folder)/\(($0.path as NSString).deletingLastPathComponent)" } }
        func shared(_ other: Book) -> String { "\(other.title)\u{1}\(other.author)".lowercased() }
        let place = folder(book), mine = shared(book), shape = skeleton(book.files[0].name)
        // Of a whole library only the ones that could be its parts: this is asked as a menu opens.
        let near = books.filter { $0.files.count == 1 && folder($0) == place && (place != nil || shared($0) == mine || skeleton($0.files[0].name) == shape) }
        // A title counts as the book's name only when another file has it too, whether or not that one could be its part.
        // Not so for "Chapter 1", "Chapter 2": those name the chapters, and another book has them too.
        let numbered = Dictionary(grouping: Set(near.map(shared)), by: skeleton)
        let named = Set(near.map(shared).filter { numbered[skeleton($0)]?.count == 1 })
        var titles = Dictionary(near.map { (shared($0), 1) }, uniquingKeysWith: +).filter { !named.contains($0.key) }
        for other in books where other.files.count == 1 && folder(other) == place {
            let title = shared(other)
            if named.contains(title) { titles[title, default: 0] += 1 }
        }
        let parts = near.map { Part(name: $0.files[0].name, album: (titles[shared($0)] ?? 0) > 1 ? shared($0) : nil) }
        guard let group = groups(parts, leading: book.link != nil).first(where: { $0.contains { $0.name == book.files[0].name } }), group.count > 1 else { return [] }
        return group.compactMap { part in near.first { $0.files[0].name == part.name && $0.id != book.id } }
    }

    static func stripped(_ fileName: String) -> String {
        (fileName as NSString).deletingPathExtension.replacing(/^\s*\d+\s*[-_.:)\s]*/, with: "").trimmingCharacters(in: .whitespaces)
    }

    private static func before(_ a: String, _ b: String) -> Bool { a.compare(b, options: [.numeric, .caseInsensitive]) == .orderedAscending }
    private static func key(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !text.isEmpty else { return nil }
        return text
    }
    private static func skeleton(_ name: String) -> String { name.lowercased().replacing(/\d+/, with: "#") }
    private static func leadingNumber(_ name: String) -> Int? { name.prefixMatch(of: /\s*(\d+)/).flatMap { Int($0.1) } }
}

extension Book {
    /// Where a file starts in the book.
    public func offset(ofFile index: Int) -> Double { files.prefix(index).reduce(0) { $0 + $1.duration } }

    /// The file a place in the book is in, and the place in that file.
    public func locate(_ seconds: Double) -> (file: Int, seconds: Double) {
        var start = 0.0
        for (index, file) in files.enumerated() {
            if seconds < start + file.duration || index == files.count - 1 { return (index, min(max(0, seconds - start), file.duration)) }
            start += file.duration
        }
        return (0, 0)
    }
}

/// Making one book of several, and several of one, for when Gleeman's guess was wrong.
public enum Joining {
    /// One book of these, in this order.
    public static func join(_ books: [Book], id: UUID) -> Book {
        let files = books.flatMap(\.files), first = books[0]
        let same = Set(books.map { $0.title.lowercased() }).count == 1
        let folder = first.link.map { ($0.path as NSString).deletingLastPathComponent as NSString }?.lastPathComponent
        let title = same ? first.title : Parts.title(names: files.map(\.name), directory: folder)
        var chapters: [Chapter] = [], start = 0.0
        for (index, book) in books.enumerated() {
            if book.chapters.count > 1 { chapters += book.chapters.map { Chapter(title: $0.title, start: start + $0.start) } }
            else { chapters.append(Chapter(title: Parts.chapterTitle(fileName: book.files.first?.name ?? "", title: same ? nil : book.title, album: title, number: index + 1), start: start)) }
            start += book.duration
        }
        var joined = Book(id: id, title: title, author: books.map(\.author).first { !$0.isEmpty } ?? "", narrator: books.map(\.narrator).first { !$0.isEmpty } ?? "",
                          series: books.compactMap(\.series).first, seriesNumber: books.compactMap(\.seriesNumber).first, files: files, chapters: chapters,
                          hasCover: books.contains(where: \.hasCover), added: books.map(\.added).min() ?? .now, lastPlayed: books.compactMap(\.lastPlayed).max(),
                          finished: books.allSatisfy(\.finished), speed: books.compactMap(\.speed).first, sound: books.compactMap(\.sound).first)
        joined.keep = books.compactMap(\.keep).first
        joined.firstPlayed = books.compactMap(\.firstPlayed).min()
        joined.numbers = BookNumbers.shared(books.map(\.numbers))
        if var link = first.link {
            let sizes = books.compactMap { $0.link?.size }
            link.size = sizes.count == books.count ? sizes.reduce(0, +) : nil
            link.modified = books.compactMap { $0.link?.modified }.max()
            joined.link = link
        }
        return joined
    }

    /// Where each book starts in the joined one.
    public static func offsets(_ books: [Book]) -> [UUID: Double] {
        var start = 0.0, all: [UUID: Double] = [:]
        for book in books { all[book.id] = start; start += book.duration }
        return all
    }

    /// A book for each file, with the chapters that were in it.
    public static func split(_ book: Book, ids: [UUID]) -> [Book] {
        book.files.enumerated().map { index, file in
            let start = book.offset(ofFile: index), inside = book.chapters.filter { $0.start >= start - 0.001 && $0.start < start + file.duration - 0.001 }
            let name = Parts.stripped(file.name), title = !name.isEmpty ? name : inside.count == 1 ? inside[0].title : "Chapter \(index + 1)"
            var chapters = inside.map { Chapter(title: $0.title, start: max(0, $0.start - start)) }
            if chapters.isEmpty { chapters = [Chapter(title: title, start: 0)] }
            chapters[0].start = 0
            var part = Book(id: ids[index], title: title, author: book.author, narrator: book.narrator, series: book.series, seriesNumber: book.seriesNumber, files: [file],
                            chapters: chapters, hasCover: book.hasCover, added: book.added, lastPlayed: nil, finished: book.finished, speed: book.speed, sound: book.sound)
            part.keep = book.keep
            part.firstPlayed = book.firstPlayed
            if let link = book.link { part.link = BookLink(folder: link.folder, path: file.path ?? link.path) }
            return part
        }
    }

    /// A mark of a joined book, as a mark of the one-file book it was pressed in.
    public static func moved(_ mark: Mark, outOf book: Book, to ids: [UUID]) -> Mark {
        let index = book.locate(max(0, mark.pressed - 0.001)).file, start = book.offset(ofFile: index), length = book.files[index].duration
        var moved = mark
        moved.book = ids[index]
        moved.start = min(max(0, mark.start - start), length)
        moved.end = min(max(0, mark.end - start), length)
        moved.pressed = min(max(0, mark.pressed - start), length)
        return moved
    }

    /// A mark of a one-file book, as a mark of the joined book that file starts at `offset` in.
    public static func moved(_ mark: Mark, into book: UUID, by offset: Double) -> Mark {
        var moved = mark
        moved.book = book
        moved.start += offset
        moved.end += offset
        moved.pressed += offset
        return moved
    }
}
