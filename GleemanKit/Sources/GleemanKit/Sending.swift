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
    /// The marks of a book that go out: every one that says something, new or kept, in the book's order. Binned marks stay.
    public static func marks(_ marks: [Mark]) -> [Mark] {
        marks.filter { $0.binned == nil && !(clean($0.text).isEmpty && clean($0.note).isEmpty) }.sorted { $0.start < $1.start }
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
        var name = parts.joined(separator: " ")
        // A file's name is 255 bytes at most, and an ending is put on this one.
        while name.utf8.count > 220 { name.removeLast() }
        return clean(name)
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

    /// Says the day of a mark: 3 Dec 2026. One for a whole list, as making it takes far longer than using it.
    static func days(_ zone: TimeZone) -> DateFormatter {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_GB_POSIX")
        format.timeZone = zone
        format.dateFormat = "d MMM yyyy"
        return format
    }

    /// One book's marks as a Markdown note, laid out as VoxCarrel lays out a book's highlights, with chapters as headings.
    public static func markdown(_ book: Book, _ all: [Mark], zone: TimeZone = .current) -> String {
        let out = marks(all), names = authors(book.author), days = days(zone)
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
            lines.append([chapter.isEmpty ? clockWords(mark.pressed) : "\(chapter), \(clockWords(mark.pressed))", "Gleeman", days.string(from: mark.made)].joined(separator: " \u{00B7} "))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func noteName(_ title: String) -> String { "\(safe(title)) highlights.md" }

    /// What each book's note in the folder is called. Of books with one title the first added has the plain name, and the others
    /// say whose they are too: with one name between them, each would write over the other's marks.
    /// `before` is what they were called the last time, those of books no longer here too: a name once given is never another book's,
    /// so the marks of one never take the place of what the listener wrote under the other's.
    public static func noteNames(_ books: [Book], before: [UUID: String] = [:]) -> [UUID: String] {
        var names = before, used = Set(before.values.map { $0.lowercased() })
        for book in books { if let old = before[book.id], !old.hasPrefix(safe(book.title)) { names[book.id] = nil; used.remove(old.lowercased()) } }
        for (index, book) in books.filter({ names[$0.id] == nil }).sorted(by: { ($0.added, $0.id.uuidString) < ($1.added, $1.id.uuidString) }).enumerated() {
            let ways = [book.title, "\(book.title) (\(book.author))", "\(book.title) (\(book.author), \(book.narrator))"].map(noteName)
            let name = ways.first { !used.contains($0.lowercased()) } ?? noteName("\(book.title) \(index + 1) \(book.id.uuidString.prefix(4))")
            used.insert(name.lowercased())
            names[book.id] = name
        }
        return names
    }

    /// What is in a book's note in the folder before it is written.
    public enum NoteOnDisk: Equatable, Sendable {
        case none
        case text(String)
        /// Another app's, or the listener's own: Gleeman's line is not in it.
        case others
        /// There, but not readable now (in iCloud and not on this phone): it must not be written over.
        case unreadable
    }

    /// Where a note goes when its name is taken by one that is not Gleeman's, such as VoxCarrel's in the same folder.
    public static func otherName(_ name: String) -> String {
        name.replacingOccurrences(of: " highlights.md", with: " Gleeman highlights.md", options: [.backwards, .anchored])
    }

    /// What a note there says, by whose it is.
    public static func onDisk(_ text: String) -> NoteOnDisk {
        text.contains(line) || text.allSatisfy(\.isWhitespace) ? .text(text) : .others
    }

    /// The note to write, or nil when the old one could not be read or is not Gleeman's, so what the listener wrote in it is never lost.
    public static func note(_ fresh: String, over old: NoteOnDisk) -> String? {
        switch old {
        case .none: kept(fresh, over: nil)
        case .text(let text): kept(fresh, over: text)
        case .unreadable, .others: nil
        }
    }

    /// A note as it is kept in a folder: the marks, the line, then whatever the listener wrote below the line before.
    public static func kept(_ fresh: String, over old: String?) -> String {
        // Whatever follows the line, on the same line too, and whichever way the line ends: another editor may have saved it.
        var own = old.flatMap { $0.range(of: line).map { String(old![$0.upperBound...]) } } ?? ""
        if own.first?.isNewline == true { own.removeFirst() }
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
    /// One that starts as a sum does gets an apostrophe first, as Excel has it, so it is shown and not worked out.
    static func cell(_ said: String) -> String {
        let text = said.first.map("=+-@".contains) == true ? "'" + said : said
        return text.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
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

    /// A mark as it was last said to Readwise, which leaves a highlight it has alone when it is sent again.
    public struct Said: Codable, Equatable, Sendable {
        public var text: String
        public var note: String
        public var location: Int
        public init(_ mark: Mark) {
            text = String(Sending.clean(mark.text).prefix(longest))
            note = String(Sending.clean(mark.note).prefix(longest))
            location = Int(max(0, mark.start))
        }
    }

    /// Marks that went and were given a note, another text or other ends since. One sent before this was kept track of is not known to have changed.
    public static func changed(_ marks: [Mark], said: [UUID: Said]) -> [Mark] {
        Sending.marks(marks).filter { mark in !Sending.clean(mark.text).isEmpty && said[mark.id].map { $0 != Said(mark) } == true }
    }

    /// Asks for the highlights made in the second a mark was made.
    public static func find(key: ReadwiseKey, _ mark: Mark) -> URLRequest {
        let stamp = ISO8601DateFormatter(), made = Date(timeIntervalSince1970: mark.made.timeIntervalSince1970.rounded(.down))
        var address = URLComponents(string: "https://readwise.io/api/v2/highlights/")!
        address.queryItems = [.init(name: "highlighted_at__gt", value: stamp.string(from: made - 1)), .init(name: "highlighted_at__lt", value: stamp.string(from: made + 1))]
        var request = URLRequest(url: address.url!)
        request.setValue(key.header, forHTTPHeaderField: "Authorization")
        return request
    }

    /// The highlight a mark became, or nil when the listener has deleted it there, or it cannot be told from another.
    public static func found(_ answer: Data, said: Said) -> Int? {
        struct Page: Decodable { struct One: Decodable { var id: Int; var location: Int? }; var results: [One] }
        guard let page = try? JSONDecoder().decode(Page.self, from: answer) else { return nil }
        let fits = page.results.filter { $0.location == said.location }
        return fits.count == 1 ? fits[0].id : nil
    }

    /// Says only what changed, so that what the listener changed there is left alone.
    public static func update(key: ReadwiseKey, _ id: Int, from old: Said, to new: Said) throws -> URLRequest {
        var fields: [String: String] = [:]
        if new.text != old.text { fields["text"] = new.text }
        if new.note != old.note { fields["note"] = new.note }
        if new.location != old.location { fields["location"] = String(new.location) }
        var request = URLRequest(url: URL(string: "https://readwise.io/api/v2/highlights/\(id)/")!)
        request.httpMethod = "PATCH"
        request.setValue(key.header, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(fields)
        return request
    }

    public static func highlights(_ book: Book, _ marks: [Mark]) -> [Highlight] {
        let stamp = ISO8601DateFormatter()
        return marks.map { mark in
            let note = Sending.clean(mark.note)
            return Highlight(text: String(Sending.clean(mark.text).prefix(longest)), title: book.title, author: Sending.clean(book.author).isEmpty ? nil : book.author,
                             note: note.isEmpty ? nil : String(note.prefix(longest)), location: Int(max(0, mark.start)), highlighted_at: stamp.string(from: mark.made))
        }
    }

    public static func request(key: ReadwiseKey, _ highlights: [Highlight]) throws -> URLRequest {
        var request = URLRequest(url: URL(string: "https://readwise.io/api/v2/highlights/")!)
        request.httpMethod = "POST"
        request.setValue(key.header, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["highlights": highlights])
        return request
    }

    /// Asks Readwise whether a key is good: it answers 204 when it is.
    public static func check(key: ReadwiseKey) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://readwise.io/api/v2/auth/")!)
        request.setValue(key.header, forHTTPHeaderField: "Authorization")
        return request
    }
}

/// Which marks have gone where, so that nothing is sent twice. One small file.
public actor SentStore {
    private let file: URL
    private var all: [String: Set<UUID>] = [:]
    /// What Readwise was told of each mark, in a file of its own, as earlier versions read the first one.
    private let words: URL
    private var said: [UUID: Readwise.Said] = [:]
    private var read = false

    public init(folder: URL) {
        words = folder.appending(path: "sent-words.json")
        file = folder.appending(path: "sent.json")
    }

    /// Reads both files, once. While one is there and cannot be read nothing is known to have gone, so nothing may be sent or written:
    /// every mark would go again.
    private func load() throws {
        guard !read else { return }
        let gone = SavedFile.read([String: Set<UUID>].self, from: file), told = SavedFile.read([UUID: Readwise.Said].self, from: words)
        if case .unreadable = gone { throw SavedFileUnreadable(file) }
        if case .unreadable = told { throw SavedFileUnreadable(words) }
        if case .kept(let value) = gone { all = value }
        if case .kept(let value) = told { said = value }
        read = true
    }

    public func sent(to place: String) throws -> Set<UUID> { try load(); return all[place] ?? [] }

    public func remember(_ marks: [UUID], to place: String) throws {
        try load()
        all[place, default: []].formUnion(marks)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(all).write(to: file, options: .atomic)
    }

    public func told() throws -> [UUID: Readwise.Said] { try load(); return said }

    public func tell(_ marks: [Mark]) throws {
        guard !marks.isEmpty else { return }
        try load()
        for mark in marks { said[mark.id] = Readwise.Said(mark) }
        try FileManager.default.createDirectory(at: words.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(said).write(to: words, options: .atomic)
    }
}
