import Foundation

/// Marks on their way out of Gleeman, as one file that another app can read. VoxCarrel reads it.
public struct MarksFile: Codable, Equatable, Sendable {
    public struct SentMark: Codable, Equatable, Sendable {
        public var id: UUID
        /// Seconds from the start of the book.
        public var start: Double
        public var end: Double
        public var pressed: Double
        public var text: String
        public var note: String
        public var chapter: String
        public var made: Date
        public var changed: Date
    }

    public struct SentBook: Codable, Equatable, Sendable {
        public var id: UUID
        public var title: String
        public var authors: [String]
        public var narrator: String
        public var series: String?
        /// The whole book's length in seconds, so a reader can tell two recordings apart.
        public var duration: Double
        public var marks: [SentMark]
    }

    public var format = "gleeman-marks"
    public var version = 1
    public var exported: Date
    public var books: [SentBook]
}

/// What leaves Gleeman, and in what form: a file for VoxCarrel, a Markdown note, plain text.
public enum Sending {
    /// The marks of a book that go out: kept ones that say something, in the book's order. New and binned marks stay.
    public static func marks(_ marks: [Mark]) -> [Mark] {
        marks.filter { $0.reviewed && $0.binned == nil && !(clean($0.text).isEmpty && clean($0.note).isEmpty) }.sorted { $0.start < $1.start }
    }

    static func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func chapter(_ book: Book, at seconds: Double) -> String {
        book.chapters.last { $0.start <= seconds }?.title ?? book.chapters.first?.title ?? ""
    }

    /// "Jane Roe, John Doe & Ann Poe" as three names.
    public static func authors(_ said: String) -> [String] {
        said.replacingOccurrences(of: " & ", with: ",").replacingOccurrences(of: " and ", with: ",").replacingOccurrences(of: ";", with: ",")
            .split(separator: ",").map { clean(String($0)) }.filter { !$0.isEmpty }
    }

    // MARK: The file

    public static func file(_ books: [(book: Book, marks: [Mark])], now: Date) -> MarksFile {
        MarksFile(exported: now, books: books.compactMap { book, all in
            let out = marks(all)
            guard !out.isEmpty else { return nil }
            return MarksFile.SentBook(id: book.id, title: book.title, authors: authors(book.author), narrator: book.narrator, series: book.series, duration: book.duration,
                                      marks: out.map { MarksFile.SentMark(id: $0.id, start: $0.start, end: $0.end, pressed: $0.pressed, text: clean($0.text), note: clean($0.note),
                                                                          chapter: chapter(book, at: $0.pressed - 0.001), made: $0.made, changed: $0.changed) })
        })
    }

    public static func data(_ file: MarksFile) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(file)
    }

    public static func read(_ data: Data) throws -> MarksFile {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(MarksFile.self, from: data)
    }

    /// A name without what a file's name cannot hold.
    static func safe(_ name: String) -> String {
        let parts = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|#^[]")).map { clean($0) }.filter { !$0.isEmpty }
        return parts.joined(separator: " ")
    }

    public static func fileName(titles: [String]) -> String {
        titles.count == 1 ? "\(safe(titles[0])) marks.gleeman.json" : "Gleeman marks, \(titles.count) books.gleeman.json"
    }

    // MARK: The note

    /// The line a kept note is rewritten down to. What the listener writes below it is theirs.
    public static let line = "%% Gleeman writes the marks above this line. What you write below it is kept. %%"

    static func quoted(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func day(_ date: Date, zone: TimeZone) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_GB_POSIX")
        format.timeZone = zone
        format.dateFormat = "d MMM yyyy"
        return format.string(from: date)
    }

    /// One book's marks as a Markdown note, laid out as VoxCarrel lays out a book's highlights, with chapters as headings.
    public static func markdown(_ book: Book, _ all: [Mark], zone: TimeZone = .current) -> String {
        let out = marks(all), names = authors(book.author)
        var lines = ["---", "title: " + quoted(book.title)]
        if !names.isEmpty { lines.append("author: [" + names.map(quoted).joined(separator: ", ") + "]") }
        if let series = book.series, !clean(series).isEmpty { lines.append("series: " + quoted(series)) }
        lines += ["highlights: \(out.count)", "---", "", "# " + book.title]
        if !names.isEmpty { lines += ["", names.joined(separator: ", ")] }
        lines += ["", "## Highlights"]
        var heading: String?
        for mark in out {
            let chapter = chapter(book, at: mark.pressed - 0.001), text = clean(mark.text), note = clean(mark.note)
            if chapter != heading, !chapter.isEmpty { lines += ["", "### " + chapter]; heading = chapter }
            lines.append("")
            if !text.isEmpty { lines += [text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n"), ""] }
            if !note.isEmpty { lines += ["**Note:** " + note.replacingOccurrences(of: "\n", with: "\n\n"), ""] }
            lines.append([chapter.isEmpty ? clockWords(mark.pressed) : "\(chapter), \(clockWords(mark.pressed))", "Gleeman", day(mark.made, zone: zone)].joined(separator: " \u{00B7} "))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func noteName(_ title: String) -> String { "\(safe(title)) highlights.md" }

    /// What is in a book's note in the folder before it is written.
    public enum NoteOnDisk: Equatable, Sendable {
        case none
        case text(String)
        /// There, but not readable now (in iCloud and not on this phone): it must not be written over.
        case unreadable
    }

    /// The note to write, or nil when the old one could not be read, so what the listener wrote in it is never lost.
    public static func note(_ fresh: String, over old: NoteOnDisk) -> String? {
        switch old {
        case .none: kept(fresh, over: nil)
        case .text(let text): kept(fresh, over: text)
        case .unreadable: nil
        }
    }

    /// A note as it is kept in a folder: the marks, the line, then whatever the listener wrote below the line before.
    public static func kept(_ fresh: String, over old: String?) -> String {
        let own = old.flatMap { $0.range(of: line + "\n").map { String(old![$0.upperBound...]) } } ?? ""
        return fresh + line + "\n" + own
    }

    /// One book's marks as plain text, for pasting anywhere.
    public static func text(_ book: Book, _ all: [Mark]) -> String {
        var lines = [[book.title, book.author].filter { !clean($0).isEmpty }.joined(separator: ", ")]
        for mark in marks(all) {
            let chapter = chapter(book, at: mark.pressed - 0.001), text = clean(mark.text), note = clean(mark.note)
            lines.append("")
            if !text.isEmpty { lines.append("\u{201C}\(text)\u{201D}") }
            if !note.isEmpty { lines.append(note) }
            lines.append(chapter.isEmpty ? clockWords(mark.pressed) : "\(chapter), \(clockWords(mark.pressed))")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

extension Sending {
    /// Kept marks as a spreadsheet: one row a mark, under a header, for Numbers, Excel or Notion.
    public static func spreadsheet(_ books: [(book: Book, marks: [Mark])], zone: TimeZone = .current) -> String {
        let made = DateFormatter()
        made.locale = Locale(identifier: "en_US_POSIX")
        made.timeZone = zone
        made.dateFormat = "yyyy-MM-dd"
        var rows = [["Book", "Author", "Chapter", "Time", "Words", "Note", "Made"]]
        for (book, all) in books {
            for mark in marks(all) {
                rows.append([book.title, book.author, chapter(book, at: mark.pressed - 0.001), clock(mark.pressed), clean(mark.text), clean(mark.note), made.string(from: mark.made)])
            }
        }
        return rows.map { $0.map(cell).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    public static func spreadsheetName(titles: [String]) -> String {
        titles.count == 1 ? "\(safe(titles[0])) marks.csv" : "Gleeman marks, \(titles.count) books.csv"
    }

    /// A place in the book as hours, minutes and seconds, as a spreadsheet reads a time.
    static func clock(_ seconds: Double) -> String {
        let whole = Int(max(0, seconds))
        return String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60)
    }

    /// One cell, in quotes when it holds a comma, a quote or a line break.
    static func cell(_ text: String) -> String {
        text.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
    }
}

/// Marks as Readwise takes highlights.
public enum Readwise {
    public struct Highlight: Codable, Equatable, Sendable {
        public var text: String
        public var title: String
        public var author: String?
        public var note: String?
        public var source_type = "gleeman"
        public var category = "books"
        /// Seconds from the start of the book.
        public var location: Int
        public var location_type = "time_offset"
        public var highlighted_at: String
    }

    /// The longest text Readwise takes for one highlight.
    static let longest = 8_191

    /// The marks still to send: kept ones with words that have not gone before.
    public static func waiting(_ marks: [Mark], sent: Set<UUID>) -> [Mark] {
        Sending.marks(marks).filter { !Sending.clean($0.text).isEmpty && !sent.contains($0.id) }
    }

    public static func highlights(_ book: Book, _ marks: [Mark]) -> [Highlight] {
        let stamp = ISO8601DateFormatter()
        return marks.map { mark in
            let note = Sending.clean(mark.note)
            return Highlight(text: String(Sending.clean(mark.text).prefix(longest)), title: book.title, author: Sending.clean(book.author).isEmpty ? nil : book.author,
                             note: note.isEmpty ? nil : String(note.prefix(longest)), location: Int(max(0, mark.start)), highlighted_at: stamp.string(from: mark.made))
        }
    }

    public static func request(token: String, _ highlights: [Highlight]) throws -> URLRequest {
        var request = URLRequest(url: URL(string: "https://readwise.io/api/v2/highlights/")!)
        request.httpMethod = "POST"
        request.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["highlights": highlights])
        return request
    }

    /// Asks Readwise whether a token is good: it answers 204 when it is.
    public static func check(token: String) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://readwise.io/api/v2/auth/")!)
        request.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
        return request
    }
}

/// Which marks have gone where, so that nothing is sent twice. One small file.
public actor SentStore {
    private let file: URL
    private var all: [String: Set<UUID>]

    public init(folder: URL) {
        file = folder.appending(path: "sent.json")
        all = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Set<UUID>].self, from: $0) } ?? [:]
    }

    public func sent(to place: String) -> Set<UUID> { all[place] ?? [] }

    public func remember(_ marks: [UUID], to place: String) throws {
        all[place, default: []].formUnion(marks)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(all).write(to: file, options: .atomic)
    }
}
