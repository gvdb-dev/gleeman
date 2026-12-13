import Foundation

/// The map between a moment in an audiobook and a word of its text, made from what was heard and what is written:
/// runs of words that occur once in each, kept where they come in the same order in both.
/// Between two such runs the place is taken to move evenly.
public struct TextMap: Codable, Equatable, Sendable {
    public struct Anchor: Codable, Equatable, Sendable {
        /// Seconds from the start of the book.
        public var time: Double
        public var word: Int

        public init(time: Double, word: Int) {
            self.time = time
            self.word = word
        }
    }

    /// In order, in time and in the text alike.
    public var anchors: [Anchor]
    /// How long the voice was heard for, and how much of that lies between anchors close enough to trust.
    public var seconds: Double
    public var covered: Double

    /// How many words make a run.
    public static let run = 6
    /// How long the voice may go between anchors and still be mapped, and how far the text may.
    public static let longestSilence = 120.0
    public static let longestStretch = 500
    /// Anchors closer together than this are thinned out: the place moves evenly between them anyway.
    static let apart = 1.5
    /// For this long after the last anchor of a stretch, the voice is taken to be finishing its last words.
    static let tail = 2.0

    public init(anchors: [Anchor] = [], seconds: Double = 0, covered: Double = 0) {
        self.anchors = anchors
        self.seconds = seconds
        self.covered = covered
    }

    /// How much of what was heard is mapped, 0 to 1.
    public var coverage: Double { seconds > 0 ? min(1, covered / seconds) : 0 }

    /// Lines what was heard up with the text, or with the part of it between two words.
    public static func make(heard: [TimedWord], text: BookText, within words: Range<Int>? = nil) -> TextMap {
        let part = (words ?? 0..<text.words.count).clamped(to: 0..<text.words.count)
        guard let first = heard.first, let last = heard.last else { return TextMap() }
        let seconds = max(0, last.end - first.start)
        // One heard word can be two of the text's: "shirt-sleeves".
        var said: [(word: String, time: Double)] = []
        for word in heard { said += TextWords.words(of: word.text).map { ($0, word.start) } }
        guard said.count >= run, part.count >= run else { return TextMap(seconds: seconds) }
        func runs(_ count: Int, _ word: (Int) -> String) -> [String: Int] {
            var found: [String: Int] = [:]
            for start in 0...(count - run) {
                let key = (start..<start + run).map(word).joined(separator: " ")
                found[key] = found[key] == nil ? start : -1
            }
            return found
        }
        let written = runs(part.count) { text.words[part.lowerBound + $0] }
        let pairs = runs(said.count) { said[$0].word }.compactMap { key, at -> (heard: Int, text: Int)? in
            guard at >= 0, let place = written[key], place >= 0 else { return nil }
            return (at, part.lowerBound + place)
        }.sorted { $0.heard < $1.heard }
        // The longest chain of runs that also come in the same order in the text.
        var ends: [Int] = [], endsAt: [Int] = [], before = [Int](repeating: -1, count: pairs.count)
        for (index, pair) in pairs.enumerated() {
            var low = 0, high = ends.count
            while low < high {
                let middle = (low + high) / 2
                if ends[middle] < pair.text { low = middle + 1 } else { high = middle }
            }
            if low == ends.count {
                ends.append(pair.text)
                endsAt.append(index)
            } else {
                ends[low] = pair.text
                endsAt[low] = index
            }
            before[index] = low > 0 ? endsAt[low - 1] : -1
        }
        var chain: [(heard: Int, text: Int)] = [], at = endsAt.last ?? -1
        while at >= 0 {
            chain.append(pairs[at])
            at = before[at]
        }
        chain.reverse()
        guard let final = chain.last else { return TextMap(seconds: seconds) }
        // The last run reaches five words further than where it starts.
        chain.append((final.heard + run - 1, final.text + run - 1))
        var anchors: [Anchor] = []
        for (index, link) in chain.enumerated() {
            let anchor = Anchor(time: said[link.heard].time, word: link.text)
            if let kept = anchors.last {
                guard anchor.time > kept.time, anchor.word > kept.word else { continue }
                let next = index + 1 < chain.count ? chain[index + 1] : nil
                // Thinned out, but never across a gap: the anchor before a jump is kept.
                let jumps = next.map { said[$0.heard].time - anchor.time > apart * 2 || $0.text - anchor.word > 12 } ?? true
                if anchor.time - kept.time < apart, !jumps { continue }
            }
            anchors.append(anchor)
        }
        var map = TextMap(anchors: anchors, seconds: seconds)
        map.covered = map.trusted()
        return map
    }

    private func isClose(_ one: Anchor, _ two: Anchor) -> Bool { two.time - one.time <= Self.longestSilence && two.word - one.word <= Self.longestStretch }

    private func trusted() -> Double {
        zip(anchors, anchors.dropFirst()).reduce(0) { $0 + (isClose($1.0, $1.1) ? $1.1.time - $1.0.time : 0) }
    }

    /// The last anchor at or before a value, by time or by word.
    private func last(where fits: (Anchor) -> Bool) -> Int? {
        var low = 0, high = anchors.count
        while low < high {
            let middle = (low + high) / 2
            if fits(anchors[middle]) { low = middle + 1 } else { high = middle }
        }
        return low > 0 ? low - 1 : nil
    }

    /// The word of the text spoken at this moment. Nil where nothing of the text is known to be spoken:
    /// before it begins, after it ends, or across a long stretch with nothing matched, such as credits.
    public func word(atTime time: Double) -> Int? {
        guard let index = last(where: { $0.time <= time }) else { return nil }
        let from = anchors[index]
        guard index + 1 < anchors.count, isClose(from, anchors[index + 1]) else { return time - from.time <= Self.tail ? from.word : nil }
        let to = anchors[index + 1]
        return from.word + Int(Double(to.word - from.word) * (time - from.time) / (to.time - from.time))
    }

    /// The moment this word of the text is spoken. Nil where it is not known to be.
    public func time(atWord word: Int) -> Double? {
        guard let index = last(where: { $0.word <= word }) else { return nil }
        let from = anchors[index]
        if from.word == word { return from.time }
        guard index + 1 < anchors.count, isClose(from, anchors[index + 1]) else { return nil }
        let to = anchors[index + 1]
        return from.time + (to.time - from.time) * Double(word - from.word) / Double(to.word - from.word)
    }

    /// The words spoken between two moments, as far as the map knows them. Nil when it knows none of them.
    public func words(between times: ClosedRange<Double>) -> ClosedRange<Int>? {
        let inside = anchors.filter { times.contains($0.time) }
        guard let first = word(atTime: times.lowerBound) ?? inside.first?.word, let last = word(atTime: times.upperBound) ?? inside.last?.word, first <= last else { return nil }
        return first...last
    }

    /// Two maps of different parts of the same book, as one. Anchors that would run backwards in the text are dropped.
    public func merged(with other: TextMap) -> TextMap {
        var all: [Anchor] = []
        for anchor in (anchors + other.anchors).sorted(by: { $0.time < $1.time }) where all.last.map({ anchor.time > $0.time && anchor.word > $0.word }) ?? true {
            all.append(anchor)
        }
        return TextMap(anchors: all, seconds: seconds + other.seconds, covered: covered + other.covered)
    }
}
