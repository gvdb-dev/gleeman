import Foundation

/// How far a mark may reach: two minutes either side of where Mark was pressed, and never out of the file it was pressed in.
public func trimLimits(pressed: Double, fileStart: Double, fileEnd: Double, reach: Double = 120) -> ClosedRange<Double> {
    let low = max(fileStart, pressed - reach)
    return low...max(low, min(fileEnd, pressed + reach))
}

/// A mark open for trimming by the word: the words around it, and which of them are kept.
public struct WordTrim: Equatable, Sendable {
    public private(set) var words: [TimedWord]
    /// The first and last words kept.
    public private(set) var first: Int
    public private(set) var last: Int
    /// The stretch the mark covered when it was opened.
    private let was: ClosedRange<Double>

    /// Nil when none of the words fall inside the mark.
    public init?(words: [TimedWord], start: Double, end: Double) {
        guard let kept = Self.kept(words, start, end) else { return nil }
        self.words = words
        (first, last) = kept
        was = words[first].start...max(words[first].start, words[last].start)
    }

    /// A word is in a mark if it starts inside it. A little is allowed at the start, since the same word is not heard
    /// at quite the same moment twice, and a word that starts just as the mark ends is the next word, not this one.
    private static func kept(_ words: [TimedWord], _ start: Double, _ end: Double) -> (Int, Int)? {
        guard let first = words.firstIndex(where: { $0.start >= start - 0.25 }),
              let last = words.lastIndex(where: { $0.start < end - 0.05 }), first <= last else { return nil }
        return (first, last)
    }

    public var start: Double { words[first].start }
    public var end: Double { words[last].end }
    public var length: Double { end - start }
    public var text: String { words[first...last].map(\.text).joined(separator: " ") }

    /// Whether the mark is no longer as it was opened.
    public var changed: Bool { words[first].start != was.lowerBound || words[last].start != was.upperBound }

    public func isKept(_ index: Int) -> Bool { index >= first && index <= last }

    /// A word the mark held when it was opened and has since let go.
    public func wasKept(_ index: Int) -> Bool {
        words.indices.contains(index) && !isKept(index) && was.contains(words[index].start)
    }

    public mutating func moveStart(to index: Int) { first = min(max(0, index), last) }

    public mutating func moveEnd(to index: Int) { last = max(min(words.count - 1, index), first) }

    /// A tap on a word moves the nearer end to it. Half way between, it is the end that moves.
    public mutating func tap(_ index: Int) {
        if index < first || (index <= last && index - first < last - index) { moveStart(to: index) } else { moveEnd(to: index) }
    }

    /// Takes words written out for a wider stretch, keeping the same words kept.
    public mutating func widen(to more: [TimedWord]) {
        guard let kept = Self.kept(more, start, end) else { return }
        words = more
        (first, last) = kept
    }

    /// The mark as trimmed. The words become what this phone heard, and a trimmed mark has been looked at.
    public func applied(to mark: Mark) -> Mark {
        var mark = mark
        mark.start = start
        mark.end = end
        if mark.textFrom != .edited {
            mark.text = text
            mark.textFrom = .phone
        }
        mark.reviewed = true
        mark.trimmed = true
        return mark
    }
}

/// A mark open for trimming by the second: one with no words to snap to, or whose words the listener corrected.
public struct SecondTrim: Equatable, Sendable {
    public private(set) var start: Double
    public private(set) var end: Double
    public let limits: ClosedRange<Double>
    private let was: ClosedRange<Double>

    public init(mark: Mark, limits: ClosedRange<Double>) {
        start = mark.start
        end = max(mark.end, mark.start + 1)
        was = mark.start...max(mark.start, mark.end)
        self.limits = min(limits.lowerBound, start)...max(limits.upperBound, end)
    }

    public var length: Double { end - start }
    public var changed: Bool { start != was.lowerBound || end != was.upperBound }

    /// A mark is at least a second long.
    public mutating func moveStart(to seconds: Double) { start = min(max(limits.lowerBound, seconds), end - 1) }

    public mutating func moveEnd(to seconds: Double) { end = max(min(limits.upperBound, seconds), start + 1) }

    /// The mark as trimmed. Its words, if it has any, are left as they are.
    public func applied(to mark: Mark) -> Mark {
        var mark = mark
        mark.start = start
        mark.end = end
        mark.reviewed = true
        mark.trimmed = true
        return mark
    }
}
