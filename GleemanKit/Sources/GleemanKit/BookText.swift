import Foundation

/// Words as they are compared between a book's text and what was heard of it: lower case, letters and digits only,
/// an apostrophe inside a word dropped ("don't" and "dont" are one word).
public enum TextWords {
    private static let apostrophes: Set<Unicode.Scalar> = ["'", "\u{2019}", "\u{02BC}"]
    /// Marks a printer puts inside a word that are not part of it: a soft hyphen, breaks and joiners of no width.
    static let unseen: Set<Unicode.Scalar> = ["\u{00AD}", "\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}"]

    /// The words of a text, each with where it begins and ends, counted in UTF-16 units.
    public static func tokens(of text: String) -> [(word: String, start: Int, end: Int)] {
        var found: [(word: String, start: Int, end: Int)] = [], word = String.UnicodeScalarView(), start = 0, at = 0
        let scalars = Array(text.unicodeScalars)
        func isWord(_ scalar: Unicode.Scalar) -> Bool { scalar.properties.isAlphabetic || scalar.properties.numericType != nil }
        for (index, scalar) in scalars.enumerated() {
            let inside = !word.isEmpty && apostrophes.contains(scalar) && index + 1 < scalars.count && isWord(scalars[index + 1])
            if unseen.contains(scalar) {
                // Counted in the place, left out of the word, and no end to it.
            } else if isWord(scalar) {
                if word.isEmpty { start = at }
                word.append(scalar)
            } else if !inside, !word.isEmpty {
                found.append((String(word).lowercased(), start, at))
                word = String.UnicodeScalarView()
            }
            at += scalar.utf16.count
        }
        if !word.isEmpty { found.append((String(word).lowercased(), start, at)) }
        return found
    }

    public static func words(of text: String) -> [String] { tokens(of: text).map(\.word) }
}

/// Why a book's text could not be read, in words for the listener.
public struct BookTextFailure: Error, Equatable, CustomStringConvertible {
    public var description: String

    public init(_ description: String) { self.description = description }
}

/// A book's text in reading order: its words, where each is, and its sentences, paragraphs and chapters.
public struct BookText: Sendable {
    /// An entry of the book's contents and the word it begins at.
    public struct Chapter: Equatable, Sendable {
        public var title: String
        public var word: Int

        public init(title: String, word: Int) {
            self.title = title
            self.word = word
        }
    }

    /// The whole text, a line break between paragraphs.
    public let text: String
    /// The words, as `TextWords` writes them.
    public let words: [String]
    /// Where each word begins and ends in `text`, in UTF-16 units.
    public let ranges: [Range<Int>]
    public let chapters: [Chapter]
    /// Each sentence, as a range of words. Every word is in one sentence.
    public let sentences: [Range<Int>]
    /// Each paragraph, as a range of sentences.
    public let paragraphs: [Range<Int>]
    /// Where each sentence's own characters begin and end in `text`, its punctuation included and the space before it left out.
    private let spans: [Range<Int>]

    private static let titles: Set<String> = ["mr", "mrs", "ms", "dr", "st", "prof", "capt", "col", "gen", "rev", "hon", "jr", "sr", "vs", "etc", "no", "vol", "messrs", "mme", "mlle"]

    /// `chapters` name where each begins in `text`, in UTF-16 units.
    public init(text: String, chapters: [(title: String, offset: Int)] = []) {
        let tokens = TextWords.tokens(of: text), units = Array(text.utf16)
        self.text = text
        words = tokens.map(\.word)
        ranges = tokens.map { $0.start..<$0.end }
        var sentences: [Range<Int>] = [], paragraphs: [Range<Int>] = [], spans: [Range<Int>] = []
        var first = 0, firstSentence = 0, spanStart = 0
        for index in tokens.indices {
            let gapEnd = index + 1 < tokens.count ? tokens[index + 1].start : units.count
            let gap = units[tokens[index].end..<gapEnd]
            let breaks = gap.contains(0x0A) || index + 1 == tokens.count
            var ends = breaks
            if !ends, let mark = gap.first(where: { [0x2E, 0x21, 0x3F, 0x2026].contains($0) }) {
                let next = Unicode.Scalar(units[tokens[index + 1].start]), raw = units[tokens[index].start..<tokens[index].end]
                let starts = next.map { $0.properties.isUppercase || $0.properties.numericType != nil } ?? true
                let short = mark == 0x2E && (Self.titles.contains(tokens[index].word) || (raw.count == 1 && Unicode.Scalar(raw[raw.startIndex])?.properties.isUppercase == true && tokens[index].word != "i"))
                ends = starts && !short
            }
            guard ends else { continue }
            // The sentence keeps what follows its last word up to the first space: its full stop and any closing quote.
            let close = gap.firstIndex { $0 == 0x20 || $0 == 0x0A || $0 == 0x09 } ?? gapEnd
            sentences.append(first..<index + 1)
            // Without the space or line end before it.
            var from = spanStart
            while from < close, [0x20, 0x0A, 0x09].contains(units[from]) { from += 1 }
            spans.append(from..<close)
            spanStart = close
            first = index + 1
            if breaks {
                paragraphs.append(firstSentence..<sentences.count)
                firstSentence = sentences.count
            }
        }
        self.sentences = sentences
        self.paragraphs = paragraphs
        self.spans = spans
        var seen = Set<Int>()
        self.chapters = chapters.sorted { $0.offset < $1.offset }.compactMap { chapter in
            // The first word at or after where the chapter begins.
            var low = 0, high = tokens.count
            while low < high {
                let middle = (low + high) / 2
                if tokens[middle].start < chapter.offset { low = middle + 1 } else { high = middle }
            }
            guard low < tokens.count, seen.insert(low).inserted else { return nil }
            return Chapter(title: chapter.title, word: low)
        }
    }

    /// The sentence a word is in. Nil for a word the text does not have.
    public func sentence(atWord word: Int) -> Int? {
        guard word >= 0, word < words.count else { return nil }
        var low = 0, high = sentences.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if sentences[middle].lowerBound <= word { low = middle } else { high = middle - 1 }
        }
        return low
    }

    /// Where a sentence is in `text`, in UTF-16 units, without the space before it.
    public func range(ofSentence index: Int) -> Range<Int> { spans[index] }

    /// Some sentences, widened to take in the whole of the paragraphs they begin and end in.
    public func wholeParagraphs(around some: ClosedRange<Int>) -> ClosedRange<Int> {
        let first = paragraphs.first { $0.contains(some.lowerBound) }?.lowerBound ?? some.lowerBound
        let last = paragraphs.first { $0.contains(some.upperBound) }.map { $0.upperBound - 1 } ?? some.upperBound
        return first...max(first, last)
    }

    /// A sentence as the book writes it.
    public func string(ofSentence index: Int) -> String {
        let span = spans[index]
        return (text as NSString).substring(with: NSRange(location: span.lowerBound, length: span.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - From an EPUB

extension BookText {
    /// Reads an EPUB's text. The file is only read.
    public init(epub url: URL) throws { try self.init(epub: url, most: 24_000_000) }

    /// `most` is the longest text taken for a book, in UTF-16 units. The longest novels are a seventh of the usual limit.
    init(epub url: URL, most: Int) throws {
        let unreadable = BookTextFailure("This file is not an EPUB Gleeman can read.")
        let zip: ZipFile
        do { zip = try ZipFile(url) } catch let failure as ZipFailure where failure.description.contains("locked") {
            throw BookTextFailure("This book is locked, so Gleeman cannot read its text.")
        } catch { throw unreadable }
        guard let container = try? zip.data("META-INF/container.xml") else { throw unreadable }
        guard let package = Markup.events(in: container).lazy.compactMap({ event -> String? in
            if case let .open(name, attributes) = event, name == "rootfile" { attributes["full-path"] } else { nil }
        }).first, let opf = try? zip.data(package) else { throw unreadable }
        let folder = package.split(separator: "/").dropLast().joined(separator: "/")
        var items: [String: (path: String, properties: String, type: String)] = [:], spine: [String] = []
        for case let .open(name, attributes) in Markup.events(in: opf) {
            if name == "item", let id = attributes["id"], let href = attributes["href"] {
                items[id] = (Markup.path(href, from: folder).path, attributes["properties"] ?? "", attributes["media-type"] ?? "")
            } else if name == "itemref", let id = attributes["idref"] {
                spine.append(id)
            }
        }
        let contents = items.values.first { $0.properties.split(separator: " ").contains("nav") }
        let pages = spine.compactMap { items[$0] }.filter { $0.path != contents?.path }.map(\.path)
        guard !pages.isEmpty else { throw unreadable }
        if let locks = try? zip.data("META-INF/encryption.xml") {
            let locked = Markup.events(in: locks).contains { event in
                if case let .open(name, attributes) = event, name == "cipherreference", let path = attributes["uri"] { pages.contains(Markup.path(path, from: "").path) } else { false }
            }
            if locked { throw BookTextFailure("This book is locked, so Gleeman cannot read its text.") }
        }
        var text = "", length = 0, places: [String: Int] = [:]
        var read = Set<String>()
        for page in pages {
            // A page named twice is read once, and a book that goes on past any book is not one.
            guard read.insert(page).inserted, let data = try? zip.data(page) else { continue }
            guard length <= most else { throw BookTextFailure("This file has far more text than a book, so Gleeman has not read it.") }
            if !text.isEmpty, !text.hasSuffix("\n") {
                text += "\n"
                length += 1
            }
            places[page] = length
            Markup.read(data, into: &text, length: &length) { places["\(page)#\($0)"] = $1 }
        }
        guard !text.isEmpty else { throw unreadable }
        // The contents: the EPUB 3 page of links, or the older list.
        var links: [(title: String, href: String, from: String)] = []
        if let contents, let data = try? zip.data(contents.path) {
            links = Markup.links(in: data).map { ($0.title, $0.href, Markup.folder(of: contents.path)) }
        } else if let list = items.values.first(where: { $0.type == "application/x-dtbncx+xml" }), let data = try? zip.data(list.path) {
            links = Markup.points(in: data).map { ($0.title, $0.href, Markup.folder(of: list.path)) }
        }
        let chapters = links.compactMap { link -> (title: String, offset: Int)? in
            let target = Markup.path(link.href, from: link.from)
            guard let offset = target.fragment.flatMap({ places["\(target.path)#\($0)"] }) ?? places[target.path], !link.title.isEmpty else { return nil }
            return (link.title, offset)
        }
        self.init(text: text, chapters: chapters)
    }
}

/// Just enough reading of XML and HTML for an EPUB. It forgives pages that are not well formed.
enum Markup {
    enum Event {
        case open(String, [String: String])
        case close(String)
        case text(String)
    }

    private static let hidden: Set<String> = ["script", "style", "head", "nav", "svg", "rt", "rp"]
    private static let blocks: Set<String> = ["p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "li", "blockquote", "br", "tr", "section", "article", "pre", "dd", "dt", "hr", "table", "ul", "ol", "body", "figcaption", "aside", "header", "footer"]
    private static let named: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "mdash": "\u{2014}", "ndash": "\u{2013}", "lsquo": "\u{2018}", "rsquo": "\u{2019}", "ldquo": "\u{201C}", "rdquo": "\u{201D}", "hellip": "\u{2026}", "shy": "", "eacute": "é", "egrave": "è", "agrave": "à", "ccedil": "ç", "ouml": "ö", "uuml": "ü", "auml": "ä", "aelig": "æ", "oelig": "œ"]

    /// Tags and the text between them, in order. Names are in lower case with any prefix left off.
    static func events(in data: Data) -> [Event] {
        let bytes = [UInt8](data)
        var events: [Event] = [], at = 0
        func string(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }
        func find(_ pattern: [UInt8], from: Int) -> Int? {
            guard !pattern.isEmpty, from + pattern.count <= bytes.count else { return nil }
            return (from...bytes.count - pattern.count).first { start in pattern.indices.allSatisfy { bytes[start + $0] == pattern[$0] } }
        }
        while at < bytes.count {
            guard bytes[at] == 0x3C else {
                let end = bytes[at...].firstIndex(of: 0x3C) ?? bytes.count
                events.append(.text(decode(string(at..<end))))
                at = end
                continue
            }
            if bytes[at...].starts(with: Array("<!--".utf8)) {
                at = find(Array("-->".utf8), from: at + 4).map { $0 + 3 } ?? bytes.count
            } else if bytes[at...].starts(with: Array("<![CDATA[".utf8)) {
                let end = find(Array("]]>".utf8), from: at + 9) ?? bytes.count
                events.append(.text(string(at + 9..<end)))
                at = min(bytes.count, end + 3)
            } else {
                // To the closing bracket, which a quoted value may contain.
                var end = at + 1, quote: UInt8?
                while end < bytes.count, quote != nil || bytes[end] != 0x3E {
                    if let open = quote { if bytes[end] == open { quote = nil } } else if bytes[end] == 0x22 || bytes[end] == 0x27 { quote = bytes[end] }
                    end += 1
                }
                let inside = string(at + 1..<min(end, bytes.count))
                at = min(bytes.count, end + 1)
                guard let lead = inside.first, lead != "!", lead != "?" else { continue }
                if lead == "/" {
                    events.append(.close(name(String(inside.dropFirst()))))
                } else {
                    let tag = name(inside)
                    events.append(.open(tag, attributes(inside)))
                    if inside.hasSuffix("/") { events.append(.close(tag)) }
                }
            }
        }
        return events
    }

    private static func name(_ inside: String) -> String {
        let whole = inside.prefix { !$0.isWhitespace && $0 != "/" }
        return String(whole.split(separator: ":").last ?? whole).lowercased()
    }

    private static func attributes(_ inside: String) -> [String: String] {
        var found: [String: String] = [:]
        var rest = inside.drop { !$0.isWhitespace }
        while true {
            rest = rest.drop { $0.isWhitespace || $0 == "/" }
            guard !rest.isEmpty else { break }
            let key = rest.prefix { $0 != "=" && !$0.isWhitespace && $0 != "/" }
            rest = rest.dropFirst(key.count).drop { $0.isWhitespace }
            var value = Substring()
            if rest.first == "=" {
                rest = rest.dropFirst().drop { $0.isWhitespace }
                if let quote = rest.first, quote == "\"" || quote == "'" {
                    value = rest.dropFirst().prefix { $0 != quote }
                    rest = rest.dropFirst(value.count + 2)
                } else {
                    value = rest.prefix { !$0.isWhitespace }
                    rest = rest.dropFirst(value.count)
                }
            }
            if key.isEmpty { rest = rest.dropFirst() } else { found[String(key.split(separator: ":").last ?? key).lowercased()] = decode(String(value)) }
        }
        return found
    }

    /// "&amp;", "&#8217;" and the like, as the characters they stand for.
    static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = "", rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let after = rest[rest.index(after: amp)...]
            // Looked for only as far as a name can reach, or a page of stray ampersands takes for ever.
            guard let semi = after.prefix(11).firstIndex(of: ";") else {
                out += "&"
                rest = after
                continue
            }
            let body = after[..<semi]
            if body.hasPrefix("#"), let code = body.dropFirst().lowercased().hasPrefix("x") ? UInt32(body.dropFirst(2), radix: 16) : UInt32(body.dropFirst()), let scalar = Unicode.Scalar(code) {
                out.unicodeScalars.append(scalar)
            } else if let known = named[String(body)] {
                out += known
            } else {
                out += "&\(body);"
            }
            rest = after[after.index(after: semi)...]
        }
        return out + rest
    }

    /// Adds a page's words to `text`, a line break between its blocks, and says where each named place begins.
    /// True for what marks a note in running text and is never read aloud: "1", "[12]", "*".
    static func isNoteMark(_ words: String) -> Bool {
        let inside = words.unicodeScalars.filter { !$0.properties.isWhitespace }
        return !inside.isEmpty && inside.count <= 6 && inside.allSatisfy { $0.properties.numericType != nil || "*\u{2020}\u{2021}\u{00A7}[]()".unicodeScalars.contains($0) }
    }

    static func read(_ data: Data, into text: inout String, length: inout Int, place: (String, Int) -> Void) {
        text.makeContiguousUTF8()
        var skipping: [String] = []
        // Tags that may turn out to hold only a note's mark, with how long the text was when each opened.
        var marks: [(name: String, from: Int, at: Int, always: Bool)] = []
        func breakLine() {
            guard !text.isEmpty, !text.hasSuffix("\n") else { return }
            if text.hasSuffix(" ") {
                text.removeLast()
                length -= 1
            }
            text += "\n"
            length += 1
        }
        for event in events(in: data) {
            switch event {
            case let .open(name, attributes):
                let kind = (attributes["type"] ?? "") + " " + (attributes["role"] ?? "")
                // A note set in the middle of a chapter is not part of what is read.
                if hidden.contains(name) || (skipping.isEmpty && (name == "aside" || name == "div" || name == "section") && ["footnote", "endnote", "rearnote"].contains { kind.contains($0) }) { skipping.append(name) }
                else if !skipping.isEmpty, skipping.last == name, !hidden.contains(name) { skipping.append(name) }
                guard skipping.isEmpty else { continue }
                if blocks.contains(name) { breakLine() }
                if let id = attributes["id"] { place(id, length) }
                if name == "sup" { marks.append((name, length, text.utf8.count, false)) } else if name == "a", kind.contains("noteref") { marks.append((name, length, text.utf8.count, true)) }
            case let .close(name):
                if skipping.last == name { skipping.removeLast(); continue }
                guard skipping.isEmpty else { continue }
                if let mark = marks.last, mark.name == name {
                    marks.removeLast()
                    // Only the end of the text is touched: a book can have thousands of these.
                    let start = text.utf8.index(text.startIndex, offsetBy: min(mark.at, text.utf8.count))
                    if length > mark.from, mark.always || isNoteMark(String(text[start...])) {
                        text.removeSubrange(start...)
                        length = mark.from
                    }
                }
                if blocks.contains(name) { breakLine() }
            case let .text(words):
                guard skipping.isEmpty else { continue }
                let words = words.unicodeScalars.contains(where: TextWords.unseen.contains) ? String(String.UnicodeScalarView(words.unicodeScalars.filter { !TextWords.unseen.contains($0) })) : words
                for (index, piece) in words.split(omittingEmptySubsequences: false, whereSeparator: { $0.isWhitespace || $0 == "\u{00A0}" }).enumerated() {
                    // Any run of spaces and line ends inside a block is one space.
                    if index > 0, !text.isEmpty, !text.hasSuffix(" "), !text.hasSuffix("\n") {
                        text += " "
                        length += 1
                    }
                    text += piece
                    length += piece.utf16.count
                }
            }
        }
        breakLine()
    }

    /// The links of a contents page, in order.
    static func links(in data: Data) -> [(title: String, href: String)] {
        var found: [(title: String, href: String)] = [], href: String?, title = "", inside = false
        for event in events(in: data) {
            switch event {
            case let .open(name, attributes):
                if name == "nav" { inside = true }
                if name == "a", inside {
                    href = attributes["href"]
                    title = ""
                }
            case let .close(name):
                if name == "nav" { inside = false }
                if name == "a", let link = href {
                    found.append((title.split(whereSeparator: \.isWhitespace).joined(separator: " "), link))
                    href = nil
                }
            case let .text(words): if href != nil { title += words }
            }
        }
        return found
    }

    /// The entries of the older kind of contents list, in order.
    static func points(in data: Data) -> [(title: String, href: String)] {
        var found: [(title: String, href: String)] = [], title = "", reading = false
        for event in events(in: data) {
            switch event {
            case let .open(name, attributes):
                if name == "text" {
                    reading = true
                    title = ""
                }
                if name == "content", let source = attributes["src"] { found.append((title.split(whereSeparator: \.isWhitespace).joined(separator: " "), source)) }
            case let .close(name): if name == "text" { reading = false }
            case let .text(words): if reading { title += words }
            }
        }
        return found
    }

    static func folder(of path: String) -> String { path.split(separator: "/").dropLast().joined(separator: "/") }

    /// A link as a path inside the archive, with the place it names on that page.
    static func path(_ href: String, from folder: String) -> (path: String, fragment: String?) {
        let pieces = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let file = String(pieces.first ?? "").removingPercentEncoding ?? String(pieces.first ?? "")
        var parts = file.hasPrefix("/") ? [] : folder.split(separator: "/").map(String.init)
        for part in file.split(separator: "/") {
            if part == ".." { _ = parts.popLast() } else if part != "." { parts.append(String(part)) }
        }
        return (parts.joined(separator: "/"), pieces.count > 1 ? String(pieces[1]) : nil)
    }
}
