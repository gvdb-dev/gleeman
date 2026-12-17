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
        // A few words that happen to stand, once, far off in the text are not where the voice went.
        // The chain is cut where the text leaps further than a voice could read in the time, and a piece of only a run or two is let go,
        // as long as a longer piece is there to be believed instead.
        var parts: [[(heard: Int, text: Int)]] = []
        for link in chain {
            if let before = parts.last?.last, Double(link.text - before.text) <= 50 + 8 * (said[link.heard].time - said[before.heard].time) {
                parts[parts.count - 1].append(link)
            } else {
                parts.append([link])
            }
        }
        if parts.contains(where: { $0.count >= 3 }) { chain = parts.filter { $0.count >= 3 }.flatMap { $0 } }
        guard let final = chain.last else { return TextMap(seconds: seconds) }
        // The last run reaches five words further than where it starts.
        chain.append((final.heard + run - 1, final.text + run - 1))
        var anchors: [Anchor] = []
        // Every matched word keeps its own moment, so the page can show the word being spoken.
        for link in chain {
            let anchor = Anchor(time: said[link.heard].time, word: link.text)
            if let kept = anchors.last, anchor.time <= kept.time || anchor.word <= kept.word { continue }
            anchors.append(anchor)
        }
        var map = TextMap(anchors: anchors, seconds: seconds)
        map.covered = map.trusted()
        return map
    }

    private func isClose(_ one: Anchor, _ two: Anchor) -> Bool { two.time - one.time <= Self.longestSilence && two.word - one.word <= Self.longestStretch }

    func trusted() -> Double {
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

    /// The word of the text nearest the voice: the one being spoken, else the last one known before this moment,
    /// else the first known after it. Nil only when no word is known at all.
    public func nearestWord(atTime time: Double) -> Int? {
        if let word = word(atTime: time) { return word }
        guard let index = last(where: { $0.time <= time }) else { return anchors.first?.word }
        return anchors[index].word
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
        // The anchors inside, found without going through them all: a long book has a hundred thousand.
        let from = (last { $0.time < times.lowerBound }).map { $0 + 1 } ?? 0, to = last { $0.time <= times.upperBound } ?? -1
        let inside = from <= to ? (first: anchors[from].word, last: anchors[to].word) : nil
        guard let first = word(atTime: times.lowerBound) ?? inside?.first, let last = word(atTime: times.upperBound) ?? inside?.last, first <= last else { return nil }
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
