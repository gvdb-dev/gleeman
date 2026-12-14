import Foundation

/// The words of a book as they were heard in its audio, kept in the book's folder while they are made and after.
/// They are a text of their own: not the book's, and names and rare words can be wrong.
public struct HeardWords: Codable, Equatable, Sendable {
    public static let fileName = "heard.json"
    /// In the order they are spoken, timed from the start of the book.
    public private(set) var words: [TimedWord]
    /// The chapters that have been heard to their end.
    public var done: Set<Int>
    /// True when the listener asked for the making to wait.
    public var paused: Bool
    /// The Mac the words were made on, when they came from VoxCarrel; nil for words made on this phone.
    public var from: String?

    public init(words: [TimedWord] = [], done: Set<Int> = [], paused: Bool = false) {
        self.words = words.sorted { $0.start < $1.start }
        self.done = done
        self.paused = paused
    }

    /// Adds what was heard in a stretch of the book. Anything heard in that stretch before gives way to it.
    public mutating func add(_ more: [TimedWord], from: Double, to: Double) {
        words.removeAll { $0.start >= from && $0.start < to }
        words = (words + more).sorted { $0.start < $1.start }
    }

    public static func read(_ url: URL) -> HeardWords? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(HeardWords.self, from: data)
    }

    public func write(to url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

extension BookText {
    /// A pause this long after the end of a sentence is taken as the end of a paragraph.
    static let paragraphPause = 0.9

    /// A text made of the words heard in the audio, in the order they were spoken.
    /// `chapters` name the moment each of the audiobook's chapters begins.
    public init(heard: [TimedWord], chapters: [(title: String, start: Double)] = []) {
        var text = "", offsets: [(title: String, offset: Int)] = [], next = 0, length = 0
        let chapters = chapters.sorted { $0.start < $1.start }
        for (index, word) in heard.enumerated() {
            var opens = false
            while next < chapters.count, chapters[next].start <= word.start + 0.001 {
                opens = true
                next += 1
            }
            if index > 0 {
                let before = heard[index - 1]
                let ended = before.text.last.map { ".!?\u{2026}\"\u{201D}".contains($0) } ?? false
                let breaks = opens || (ended && word.start - before.end >= Self.paragraphPause)
                text += breaks ? "\n" : " "
                length += 1
            }
            if opens { offsets.append((chapters[next - 1].title, length)) }
            text += word.text
            length += word.text.utf16.count
        }
        self.init(text: text, chapters: offsets)
    }
}

extension TextMap {
    /// The map for a text made from these same heard words: every word is at the moment it was heard.
    public init(exact heard: [TimedWord]) {
        var anchors: [Anchor] = [], word = 0
        for said in heard {
            let made = TextWords.words(of: said.text).count
            if made > 0, anchors.last.map({ said.start > $0.time }) ?? true { anchors.append(Anchor(time: said.start, word: word)) }
            word += made
        }
        if let last = heard.last, let end = anchors.last, word - 1 > end.word, last.end > end.time { anchors.append(Anchor(time: last.end, word: word - 1)) }
        self.init(anchors: anchors, seconds: heard.isEmpty ? 0 : max(0, heard[heard.count - 1].end - heard[0].start))
        covered = trusted()
    }
}
