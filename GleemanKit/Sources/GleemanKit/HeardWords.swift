import Foundation
import os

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
    /// True when the listener pressed "Make the words", so the whole book is made, off the charger too. Nil when the making
    /// was started for them (on the charger, or for the book they are listening to): then only what they heard is made on battery.
    public var asked: Bool?
    /// The Mac the words were made on, when they came from VoxCarrel; nil for words made on this phone.
    public var from: String?
    /// The stretches heard so far, one for each piece finished, whether or not it held a word. Nil in a file from before they were kept.
    public private(set) var heard: [ClosedRange<Double>]?
    /// Where the chapters that `done` counts begin, so they can be put right when the book gets others. Nil in words from before this was kept.
    var numbered: [Double]?

    public init(words: [TimedWord] = [], done: Set<Int> = [], paused: Bool = false) {
        self.words = words.sorted { $0.start < $1.start }
        self.done = done
        self.paused = paused
    }

    /// Adds what was heard in a stretch of the book. Anything heard in that stretch before gives way to it.
    public mutating func add(_ more: [TimedWord], from: Double, to: Double) {
        words.removeAll { $0.start >= from && $0.start < to }
        words = (words + more).sorted { $0.start < $1.start }
        if to > from { heard = WordsOrder.merged((heard ?? []) + [from...to]) }
    }

    /// The stretches of the book that have been heard to their end, merged, in book seconds.
    /// That is every chapter that is `done`, every piece finished (`heard`), and, for a file from before pieces were kept,
    /// the 300 s piece of its chapter that each word held outside a finished chapter falls in.
    public func made(chapters: [Chapter], duration: Double) -> [ClosedRange<Double>] {
        let ranges = WordsOrder.chapterRanges(chapters: chapters, duration: duration)
        var found = done.compactMap { ranges.indices.contains($0) ? ranges[$0] : nil } + (heard ?? [])
        let kept = WordsOrder.merged(found)
        let grid = WordsOrder.grid(chapters: chapters, duration: duration)
        for word in words where !kept.contains(where: { $0.contains(word.start) }) {
            if let piece = grid.first(where: { $0.contains(word.start) && word.start < $0.upperBound }) ?? grid.last(where: { $0.lowerBound <= word.start }) { found.append(piece) }
        }
        return WordsOrder.merged(found)
    }

    /// Marks as done every chapter whose whole length has been heard, or that has no length.
    public mutating func close(chapters: [Chapter], duration: Double) {
        let ranges = WordsOrder.chapterRanges(chapters: chapters, duration: duration), kept = made(chapters: chapters, duration: duration)
        for (index, range) in ranges.enumerated() where !done.contains(index) {
            if range.upperBound - range.lowerBound <= 0 || kept.contains(where: { $0.lowerBound <= range.lowerBound + WordsOrder.slack && $0.upperBound >= range.upperBound - WordsOrder.slack }) {
                done.insert(index)
            }
        }
    }

    /// The words of books made into one, in order, each with its own chapters and length. `chapters` and `duration` are the whole's.
    /// Nil when none of them has any.
    public static func joined(_ parts: [(words: HeardWords?, chapters: [Chapter], duration: Double)], chapters: [Chapter], duration: Double) -> HeardWords? {
        let have = parts.compactMap(\.words)
        guard !have.isEmpty else { return nil }
        var out = HeardWords(), start = 0.0, all: [TimedWord] = [], made: [ClosedRange<Double>] = []
        for part in parts {
            if let w = part.words {
                all += w.words.map { var t = $0; t.start += start; t.end += start; return t }
                made += w.made(chapters: part.chapters, duration: part.duration).map { ($0.lowerBound + start)...($0.upperBound + start) }
            }
            start += part.duration
        }
        out.words = all.sorted { $0.start < $1.start }
        out.heard = WordsOrder.merged(made)
        out.paused = have.allSatisfy(\.paused)
        out.asked = have.contains { $0.asked == true } ? true : nil
        // Words made on two machines are from neither.
        out.from = have.count == parts.count && Set(have.map(\.from)).count == 1 ? have[0].from : nil
        out.close(chapters: chapters, duration: duration)
        return out
    }

    /// The words of one part of a book taken apart, from the part's own start. `whole` and `duration` are the book's, `chapters` the part's.
    /// Nil when nothing of it was made.
    public func part(_ range: Range<Double>, of whole: [Chapter], duration: Double, chapters: [Chapter]) -> HeardWords? {
        let made = made(chapters: whole, duration: duration).compactMap { r -> ClosedRange<Double>? in
            let low = max(r.lowerBound, range.lowerBound), high = min(r.upperBound, range.upperBound)
            return low < high ? (low - range.lowerBound)...(high - range.lowerBound) : nil
        }
        guard !made.isEmpty else { return nil }
        var out = HeardWords()
        out.words = words.filter { range.contains($0.start) }.map { var t = $0; t.start -= range.lowerBound; t.end -= range.lowerBound; return t }
        out.heard = made
        out.paused = paused
        out.asked = asked
        out.from = from
        out.close(chapters: chapters, duration: range.upperBound - range.lowerBound)
        return out
    }

    /// The book has other chapters now: those done are noted by their new numbers. False when it is to be tried again.
    static func move(_ url: URL, from old: [Chapter], to new: [Chapter], duration: Double) -> Bool {
        let files = FileManager.default, starts = new.map(\.start)
        guard files.fileExists(atPath: url.path) || files.fileExists(atPath: url.path + RemovedKeep.packed) else { return true }
        guard let data = (try? Data(contentsOf: url)) ?? RemovedKeep.unpacked(url) else { return false }
        // One that makes no sense never will.
        guard var heard = try? JSONDecoder().decode(HeardWords.self, from: data), heard.numbered != starts else { return true }
        heard.renumber(from: old, to: new, duration: duration)
        return (try? heard.write(to: url)) != nil
    }

    /// Counts by the new chapters, from those these words note, else the old ones, and notes the new.
    mutating func renumber(from old: [Chapter], to new: [Chapter], duration: Double) {
        let was = ChapterNumbers.chapters(numbered, else: old)
        if was.map(\.start) != new.map(\.start), let moved = Self.joined([(self, was, duration)], chapters: new, duration: duration) { self = moved }
        goes(by: new)
    }

    /// Notes the chapters these words are counted by: those the book has as they are begun.
    public mutating func goes(by chapters: [Chapter]) { numbered = chapters.map(\.start) }

    public static func read(_ url: URL) -> HeardWords? {
        // Of a removed book they are kept small.
        guard let data = (try? Data(contentsOf: url)) ?? RemovedKeep.unpacked(url) else { return nil }
        return try? JSONDecoder().decode(HeardWords.self, from: data)
    }

    private struct Recent { var path: String, size: Int, changed: Date, words: HeardWords }
    private static let last = OSAllocatedUnfairLock<Recent?>(initialState: nil)

    /// As `read`, but the book read last is held until `forget`: a long book's file takes most of a second to read, and the map, the
    /// card and the sheets all ask for it.
    public static func recent(_ url: URL) -> HeardWords? {
        let files = FileManager.default
        guard let about = (try? files.attributesOfItem(atPath: url.path)) ?? (try? files.attributesOfItem(atPath: url.path + RemovedKeep.packed)), let size = (about[.size] as? NSNumber)?.intValue,
              let changed = about[.modificationDate] as? Date else { return nil }
        if let there = last.withLock({ $0 }), there.path == url.path, there.size == size, there.changed == changed { return there.words }
        guard let words = read(url) else { return nil }
        last.withLock { $0 = Recent(path: url.path, size: size, changed: changed, words: words) }
        return words
    }

    /// Lets go of the words held: the phone wants the memory, or the app is put away.
    public static func forget() {
        last.withLock { $0 = nil }
        MapDoor.forget()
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
