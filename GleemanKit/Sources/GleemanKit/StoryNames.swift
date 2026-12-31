import Foundation
import NaturalLanguage

/// A name found in a book's words, with the start time of the line it is in.
public struct NameHit: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case person, place, organisation }

    public var name: String
    public var at: Double
    public var kind: Kind

    public init(name: String, at: Double, kind: Kind) {
        self.name = name
        self.at = at
        self.kind = kind
    }
}

public enum StoryNames {
    public typealias Line = (text: String, start: Double, end: Double)

    /// The words as lines, broken only where the next word comes `BookText.paragraphPause` or more later.
/// Sentence ends are not breaks: on a real book that split names after "Mr." and "Dr." and found no more people.
    public static func lines(_ words: [TimedWord]) -> [Line] {
        var lines: [Line] = []
        var current: [TimedWord] = []
        func close() {
            guard let first = current.first, let last = current.last else { return }
            lines.append((current.map(\.text).joined(separator: " "), first.start, last.end))
            current = []
        }
        for (i, word) in words.enumerated() {
            current.append(word)
            let paused = i + 1 < words.count && words[i + 1].start - word.end >= BookText.paragraphPause
            if paused { close() }
        }
        close()
        return lines
    }

    /// The people, places and organisations named in each line, at the line's start time.
    public static func hits(in lines: [Line]) -> [NameHit] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        var hits: [NameHit] = []
        for line in lines {
            StoryWork.current?.breathe()
            tagger.string = line.text
            // Short lines are often misread as another language, which loses the names.
            tagger.setLanguage(.english, range: line.text.startIndex..<line.text.endIndex)
            tagger.enumerateTags(in: line.text.startIndex..<line.text.endIndex, unit: .word, scheme: .nameType, options: [.omitPunctuation, .omitWhitespace, .joinNames]) { tag, range in
                let kind: NameHit.Kind?
                switch tag {
                case .some(.personalName): kind = .person
                case .some(.placeName): kind = .place
                case .some(.organizationName): kind = .organisation
                default: kind = nil
                }
                if let kind { hits.append(NameHit(name: String(line.text[range]), at: line.start, kind: kind)) }
                return true
            }
        }
        return hits
    }
}

/// Fetches the name model if it is not on the device yet, and answers whether names can be found.
/// Gives up after a minute, so a stuck download cannot hold anything up.
public func prepareNames() async -> Bool {
    await withCheckedContinuation { continuation in
        let once = Once(continuation)
        NLTagger.requestAssets(for: .english, tagScheme: .nameType) { result, _ in
            once.resume(result == .available)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60) { once.resume(false) }
    }
}

/// Resumes a continuation the first time it is asked, and ignores the rest.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?

    init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }

    func resume(_ value: Bool) {
        lock.lock()
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(returning: value)
    }
}
