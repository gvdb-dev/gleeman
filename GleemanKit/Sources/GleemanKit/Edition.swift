import Foundation

/// Whether a text is the one a recording reads.
public enum Edition: String, Codable, Equatable, Sendable {
    case same, different, otherLanguage
}

/// Tells whether an EPUB and an audiobook are the same edition, from a few short stretches of the audio.
/// The listener is never asked.
public enum EditionCheck {
    /// Seconds of audio in each stretch.
    public static let sample = 90.0
    /// How far into the book each stretch begins.
    static let places = [0.08, 0.5, 0.85]
    /// A stretch fits when this much of it lines up with the text.
    static let fits = 0.6
    /// With fewer of the heard words than this anywhere in the text, the two are in different languages.
    static let shared = 0.2

    /// The stretches to listen to: three from across the book, or the whole of a book under five minutes.
    public static func stretches(duration: Double) -> [ClosedRange<Double>] {
        guard duration >= 300 else { return [0...max(0, duration)] }
        return places.map { ($0 * duration).rounded()...(($0 * duration).rounded() + sample) }
    }

    /// What the stretches say, each given as the words heard in it, in the order they come in the book.
    public static func verdict(heard: [[TimedWord]], text: BookText) -> Edition {
        let maps = heard.map { TextMap.make(heard: $0, text: text) }
        let fitting = maps.filter { $0.coverage >= fits }.compactMap { $0.anchors.first?.word }
        // One stretch may be credits or music. More than one that does not fit is another text.
        let needed = heard.count > 1 ? heard.count - 1 : 1
        if fitting.count >= needed, zip(fitting, fitting.dropFirst()).allSatisfy({ $0 < $1 }) { return .same }
        let said = heard.joined().flatMap { TextWords.words(of: $0.text) }, written = Set(text.words)
        if fitting.isEmpty, !said.isEmpty, Double(said.filter(written.contains).count) / Double(said.count) < shared { return .otherLanguage }
        return .different
    }

    /// True when the recording reads far less than the text holds between the stretches: an abridged audiobook with the full text.
    /// Read-along still follows what is read. The listener is told that parts of the text are not.
    public static func leavesOut(heard: [[TimedWord]], text: BookText) -> Bool {
        let found = heard.map { TextMap.make(heard: $0, text: text) }.filter { $0.coverage >= fits }.compactMap { map -> (first: TextMap.Anchor, last: TextMap.Anchor)? in
            guard let first = map.anchors.first, let last = map.anchors.last, last.time > first.time else { return nil }
            return (first, last)
        }
        guard let start = found.first, let end = found.last, found.count > 1, end.first.time > start.first.time else { return false }
        // How fast this voice reads, from the stretches themselves.
        let pace = found.map { Double($0.last.word - $0.first.word) / ($0.last.time - $0.first.time) }.reduce(0, +) / Double(found.count)
        let read = pace * (end.first.time - start.first.time), written = Double(end.first.word - start.first.word)
        return written > read * 1.5 + 500
    }
}
