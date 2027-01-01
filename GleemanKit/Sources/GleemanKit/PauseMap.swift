import Foundation

/// The long pauses of a book, found once and kept in its folder: the parts of them that are left out when they are shortened, in book seconds.
public struct PauseCuts: Codable, Equatable, Sendable {
    public static let fileName = "pauses.json"
    /// Goes up when pauses are found another way, so they are found again.
    private static let now = 2
    private var version = Self.now
    private var files: [String]
    public private(set) var cuts: [ClosedRange<Double>]
    /// The parts of the book looked through so far, in order. Nil for the whole of it.
    private var searched: [ClosedRange<Double>]?
    /// Parts that could not be read. Not kept with the rest: they are asked for again the next time the book is opened.
    private var passed: [ClosedRange<Double>] = []
    private enum CodingKeys: CodingKey { case version, files, cuts, searched }
    /// What does not have to be looked through now.
    private var done: [ClosedRange<Double>]? { searched.map { passed.isEmpty ? $0 : Self.joined($0 + passed, touching: 0.05) } }

    public init(files: [BookFile], cuts: [ClosedRange<Double>], searched: [ClosedRange<Double>]? = nil) {
        self.files = files.map(\.fingerprint)
        self.cuts = cuts.sorted { $0.lowerBound < $1.lowerBound }
        self.searched = searched
    }

    // MARK: - Found in parts

    /// Ranges in order, those that touch or overlap made one.
    private static func joined(_ ranges: [ClosedRange<Double>], touching gap: Double = 0) -> [ClosedRange<Double>] {
        var out: [ClosedRange<Double>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = out.last, range.lowerBound <= last.upperBound + gap { out[out.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound) } else { out.append(range) }
        }
        return out
    }

    /// What was found in one more part.
    public mutating func add(_ found: [ClosedRange<Double>], searched part: ClosedRange<Double>) {
        if !found.isEmpty { cuts = Self.joined(cuts + found) }
        searched = searched.map { Self.joined($0 + [part], touching: 0.05) }
    }

    /// A part that could not be read: the search goes on after it.
    public mutating func pass(over part: ClosedRange<Double>) { passed.append(part) }

    /// How many seconds from a place on have been looked through without a break.
    public func ahead(of place: Double) -> Double {
        guard let done else { return .infinity }
        return done.first { $0.lowerBound <= place + 0.05 && $0.upperBound > place }.map { $0.upperBound - place } ?? 0
    }

    public func share(of duration: Double) -> Double {
        guard let done, duration > 0 else { return 1 }
        return min(1, done.reduce(0) { $0 + $1.upperBound - $1.lowerBound } / duration)
    }

    public func isWhole(_ duration: Double) -> Bool { searched == nil || ahead(of: 0) >= duration - 0.1 }

    /// The part to look through next, ten minutes or what is left of a file: from the place on to the end of the book, then from its start.
    /// An MP3 is looked through whole, as only that shows whether it is damaged. Nil when all is done.
    public func next(from place: Double, in files: [BookFile]) -> (file: Int, range: ClosedRange<Double>)? {
        guard let done else { return nil }
        let duration = files.reduce(0) { $0 + $1.duration }
        for start in [min(max(0, place), duration), 0] {
            let at = start + ahead(of: start)
            guard at < duration - 0.1 else { continue }
            var begins = 0.0
            for (index, file) in files.enumerated() {
                let ends = begins + file.duration
                if at < ends - 0.1 {
                    if (file.name as NSString).pathExtension.lowercased() == "mp3" { return (index, begins...ends) }
                    let from = max(at, begins), until = min(ends, done.first { $0.lowerBound > from }?.lowerBound ?? ends)
                    return (index, from...min(until, from + 600))
                }
                begins = ends
            }
        }
        return nil
    }

    /// Whether the book is to be laid out again with these, over those it is laid out with now. That may be heard as a short stop, so it is done when
    /// what is laid is about to run out and there is a good stretch more, and else only while the book is paused.
    public func isWanted(over laid: PauseCuts?, at place: Double, of duration: Double, playing: Bool) -> Bool {
        let left = duration - place - 1, has = laid?.ahead(of: place) ?? 0
        guard has < min(120, left) && ahead(of: place) >= min(600, left) || !playing && isWhole(duration) else { return false }
        return cuts != (laid?.cuts ?? [])
    }

    /// Those kept for a book. Nil when there are none, or they are of other files or an older way of finding them.
    public static func read(_ folder: URL, files: [BookFile]) -> PauseCuts? {
        guard let data = try? Data(contentsOf: folder.appending(path: fileName)), let kept = try? JSONDecoder().decode(PauseCuts.self, from: data),
              kept.version == now, kept.files == files.map(\.fingerprint) else { return nil }
        return kept
    }

    /// Before a book's files are replaced. The stand-in for the fingerprint of a linked or a server's file is only its name, and stays the same.
    public static func forget(_ folder: URL) { try? FileManager.default.removeItem(at: folder.appending(path: fileName)) }

    public func write(_ folder: URL) throws { try JSONEncoder().encode(self).write(to: folder.appending(path: Self.fileName), options: .atomic) }

    /// What is left of a stretch of the book when these are taken out.
    public func kept(of range: ClosedRange<Double>) -> [ClosedRange<Double>] {
        var out: [ClosedRange<Double>] = [], at = range.lowerBound
        for cut in cuts where cut.upperBound > at && cut.lowerBound < range.upperBound {
            if cut.lowerBound > at { out.append(at...cut.lowerBound) }
            at = max(at, cut.upperBound)
        }
        if at < range.upperBound { out.append(at...range.upperBound) }
        return out
    }
}

/// How the player's seconds and the book's go together when long pauses are shortened. Everything but the player goes by the book's.
public struct PauseMap: Equatable, Sendable {
    private var pieces: [(book: Double, played: Double, length: Double)] = []
    /// The parts of the book that could not be read: left out too, and not heard.
    private var missing: [ClosedRange<Double>] = []

    public init() {}

    public static func == (a: PauseMap, b: PauseMap) -> Bool { a.pieces.elementsEqual(b.pieces) { $0 == $1 } }

    /// The next piece laid down: where it is in the book, and how long. They come in order.
    public mutating func add(book: Double, length: Double) {
        guard length > 0 else { return }
        pieces.append((book, pieces.last.map { $0.played + $0.length } ?? 0, length))
    }

    /// A part of the book that could not be read.
    public mutating func miss(_ part: ClosedRange<Double>) { missing.append(part) }

    /// How much of the way from one place to a later one was pauses that were shortened.
    public func shortened(from: Double, to: Double) -> Double {
        guard to > from else { return 0 }
        let unheard = missing.reduce(0) { $0 + max(0, min(to, $1.upperBound) - max(from, $1.lowerBound)) }
        return max(0, to - from - (played(to) - played(from)) - unheard)
    }

    /// The seconds left out, all in all.
    public var saved: Double {
        zip(pieces, pieces.dropFirst()).reduce(0) { $0 + max(0, $1.1.book - $1.0.book - $1.0.length) }
    }

    /// The last piece for which `starts` is true.
    private func piece(_ starts: ((book: Double, played: Double, length: Double)) -> Bool) -> (book: Double, played: Double, length: Double)? {
        var low = 0, high = pieces.count
        while low < high { let middle = (low + high) / 2; if starts(pieces[middle]) { low = middle + 1 } else { high = middle } }
        return low > 0 ? pieces[low - 1] : pieces.first
    }

    /// The place in the book the player is at.
    public func book(_ played: Double) -> Double {
        guard let piece = piece({ $0.played <= played }) else { return played }
        return piece.book + max(0, min(piece.length, played - piece.played))
    }

    /// Where the player goes for a place in the book. For one in a part left out, the moment after it.
    public func played(_ book: Double) -> Double {
        guard let piece = piece({ $0.book <= book }) else { return book }
        return piece.played + max(0, min(piece.length, book - piece.book))
    }
}
