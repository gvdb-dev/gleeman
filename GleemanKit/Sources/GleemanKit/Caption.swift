import Foundation

/// The line shown over the cover: what of it has been said, and from the word being said on.
public struct Caption: Equatable, Sendable {
    public let said: String, toSay: String
    public var whole: String { said + toSay }
}

extension BookText {
    /// About three lines on an iPhone.
    static let captionLength = 84
    private static let scrap = 24

    /// The line a word is in: its sentence, or a piece of one that is too long, cut after a comma if it can be.
    public func caption(atWord word: Int) -> Caption? {
        guard let sentence = sentence(atWord: word) else { return nil }
        let span = range(ofSentence: sentence), string = text as NSString
        let cut = { (from: Int, to: Int) in string.substring(with: NSRange(location: from, length: to - from)) }
        // Where a line could end: before each word but the first.
        let breaks = sentences[sentence].dropFirst().map { ranges[$0].lowerBound }
        var start = span.lowerBound, end = span.upperBound
        while end - start > Self.captionLength {
            // Room is left for the last piece to be worth reading.
            let fits = breaks.filter { $0 > start && $0 - 1 - start <= Self.captionLength && span.upperBound - $0 >= Self.scrap }
            let pauses = fits.filter { $0 - start >= Self.captionLength / 3 && [",", ";", ":", "\u{2014}"].contains(cut($0 - 2, $0 - 1)) }
            guard let next = pauses.last ?? fits.last ?? breaks.first(where: { $0 > start }) else { break }
            if ranges[word].lowerBound < next { end = next; break }
            start = next
        }
        let from = max(start, min(ranges[word].lowerBound, end))
        // An opening quote belongs to the word after it.
        let said = from == ranges[sentences[sentence].lowerBound].lowerBound ? start : from
        return Caption(said: cut(start, said), toSay: cut(said, end).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
