import Foundation

extension MarkStore {
    /// Every book's marks that are not in the bin, the newest made first. A file that cannot be read is passed over.
    public func all() -> [Mark] {
        allBooks().flatMap { (try? marks(for: $0)) ?? [] }.sorted { $0.made > $1.made }
    }
}

/// Finding marks by their words, their note, or their book's title or author.
public enum MarkSearch {
    public static func find(_ query: String, in marks: [Mark], books: [UUID: Book]) -> [Mark] {
        let words = fold(query).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return marks }
        return marks.filter { mark in
            let book = books[mark.book]
            let haystack = fold([mark.text, mark.note, book?.title ?? "", book?.author ?? ""].joined(separator: " "))
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    /// Lower case, without accents, so "Château" is found as "chateau".
    public static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en")).trimmingCharacters(in: .whitespaces)
    }
}

/// When a mark was made, in words: today, yesterday, the day of this week, last week, then the month.
public enum MarkDays {
    public static func label(_ made: Date, now: Date, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: made), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ..<1: return "Today"
        case 1: return "Yesterday"
        case 2...6: return format(made, "EEEE", calendar)
        case 7...13: return "Last week"
        default:
            let same = calendar.component(.year, from: made) == calendar.component(.year, from: now)
            return format(made, same ? "MMMM" : "MMMM yyyy", calendar)
        }
    }

    /// Marks in the order given, cut where the label changes.
    public static func group(_ marks: [Mark], now: Date, calendar: Calendar = .current) -> [(label: String, marks: [Mark])] {
        var groups: [(label: String, marks: [Mark])] = []
        for mark in marks {
            let label = label(mark.made, now: now, calendar: calendar)
            if groups.last?.label == label { groups[groups.count - 1].marks.append(mark) } else { groups.append((label, [mark])) }
        }
        return groups
    }

    private static func format(_ date: Date, _ pattern: String, _ calendar: Calendar) -> String {
        let format = DateFormatter()
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.locale = Locale(identifier: "en_GB")
        format.dateFormat = pattern
        return format.string(from: date)
    }
}

/// Marks gathered under their books, the book marked most recently first.
public enum MarkShelf {
    public struct Entry: Equatable, Sendable {
        public var book: UUID
        public var count: Int
        public var newest: Mark
    }

    public static func byBook(_ marks: [Mark]) -> [Entry] {
        Dictionary(grouping: marks, by: \.book).compactMap { book, marks in
            marks.max { $0.made < $1.made }.map { Entry(book: book, count: marks.count, newest: $0) }
        }
        .sorted { $0.newest.made > $1.newest.made }
    }
}

extension Sending {
    /// Several books' marks as one Markdown note: a heading for each book, its chapters under it. Books with nothing to send are left out.
    public static func markdown(all books: [(book: Book, marks: [Mark])], zone: TimeZone = .current) -> String {
        let out = books.map { ($0.book, marks($0.marks)) }.filter { !$0.1.isEmpty }
        var lines = ["---", "title: \"Gleeman marks\"", "books: \(out.count)", "highlights: \(out.reduce(0) { $0 + $1.1.count })", "---"]
        for (book, marks) in out {
            let names = authors(book.author)
            lines += ["", "# " + book.title]
            if !names.isEmpty { lines += ["", names.joined(separator: ", ")] }
            var heading: String?
            for mark in marks {
                let chapter = chapter(book, at: mark.pressed - 0.001), text = clean(mark.text), note = clean(mark.note)
                if chapter != heading, !chapter.isEmpty { lines += ["", "## " + chapter]; heading = chapter }
                lines.append("")
                if !text.isEmpty { lines += [text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n"), ""] }
                if !note.isEmpty { lines += ["**Note:** " + note.replacingOccurrences(of: "\n", with: "\n\n"), ""] }
                lines.append([chapter.isEmpty ? clockWords(mark.pressed) : "\(chapter), \(clockWords(mark.pressed))", "Gleeman", day(mark.made, zone: zone)].joined(separator: " \u{00B7} "))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Several books' marks as plain text, each book's as it would go alone.
    public static func text(all books: [(book: Book, marks: [Mark])]) -> String {
        books.filter { !marks($0.marks).isEmpty }.map { text($0.book, $0.marks) }.joined(separator: "\n")
    }
}
