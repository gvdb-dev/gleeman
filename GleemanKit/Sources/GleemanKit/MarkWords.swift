import Foundation

/// A word and when it is spoken, in seconds from the start of the book.
public struct TimedWord: Codable, Equatable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double

    public init(text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

/// Where a mark should begin: the start of the last sentence that begins `length` seconds or more before the press.
/// With no sentence that early, the first word; with no words, `length` seconds back.
public func markStart(pressed: Double, words: [TimedWord], length: Double = 30) -> Double {
    guard let first = words.first else { return max(0, pressed - length) }
    let target = pressed - length
    let starts = words.indices.filter { $0 == 0 || endsASentence(words[$0 - 1].text) }.map { words[$0].start }
    return starts.last { $0 <= target } ?? first.start
}

/// Where a mark should end: the end of the sentence being spoken at the press, so a mark never stops mid-sentence.
/// A sentence running on more than `longest` seconds past the press is cut at its next comma; with neither, the press.
public func markEnd(pressed: Double, words: [TimedWord], longest: Double = 20) -> Double {
    guard let at = words.lastIndex(where: { $0.start <= pressed }) else { return pressed }
    let ahead = words[at...].prefix { $0.start <= pressed + longest }
    if let last = ahead.first(where: { endsASentence($0.text) }) { return last.end }
    if let comma = ahead.first(where: { $0.text.hasSuffix(",") || $0.text.hasSuffix(";") }) { return comma.end }
    return pressed
}

/// The words spoken between two places, as one line.
public func text(of words: [TimedWord], from: Double, to: Double) -> String {
    words.filter { $0.start >= from && $0.start <= to }.map(\.text).joined(separator: " ")
}

private func endsASentence(_ word: String) -> Bool {
    let closers: Set<Character> = ["\"", "'", "\u{201D}", "\u{2019}", ")", "]"]
    guard let last = word.last(where: { !closers.contains($0) }) else { return false }
    return last == "." || last == "?" || last == "!"
}
