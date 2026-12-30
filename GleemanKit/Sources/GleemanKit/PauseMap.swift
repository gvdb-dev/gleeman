import Foundation

/// The long pauses of a book, found once and kept in its folder: the parts of them that are left out when they are shortened, in book seconds.
public struct PauseCuts: Codable, Equatable, Sendable {
    public static let fileName = "pauses.json"
    /// Goes up when pauses are found another way, so they are found again.
    private static let now = 1
    private var version = Self.now
    private var files: [String]
    public private(set) var cuts: [ClosedRange<Double>]

    public init(files: [BookFile], cuts: [ClosedRange<Double>]) {
        self.files = files.map(\.fingerprint)
        self.cuts = cuts.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// Those kept for a book. Nil when there are none, or they are of other files or an older way of finding them.
    public static func read(_ folder: URL, files: [BookFile]) -> PauseCuts? {
        guard let data = try? Data(contentsOf: folder.appending(path: fileName)), let kept = try? JSONDecoder().decode(PauseCuts.self, from: data),
              kept.version == now, kept.files == files.map(\.fingerprint) else { return nil }
        return kept
    }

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

    public init() {}

    public static func == (a: PauseMap, b: PauseMap) -> Bool { a.pieces.elementsEqual(b.pieces) { $0 == $1 } }

    /// The next piece laid down: where it is in the book, and how long. They come in order.
    public mutating func add(book: Double, length: Double) {
        guard length > 0 else { return }
        pieces.append((book, pieces.last.map { $0.played + $0.length } ?? 0, length))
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
