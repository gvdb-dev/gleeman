import Compression
import Foundation

/// A book's words as VoxCarrel sends them: made on the Mac from the same audio, timed from the start of the book.
public struct MacWords: Equatable, Sendable {
    /// One of the book's audio files as the Mac has it: its id there and its length.
    public struct File: Equatable, Sendable {
        public var ino: String
        public var duration: Double
    }

    public var engine: String
    public var locale: String
    public var madeAt: Date
    public var files: [File]
    public var words: [TimedWord]

    /// Reads what VoxCarrel sends. Throws for anything else, or a version Gleeman does not know.
    public static func read(_ data: Data) throws -> MacWords {
        let unreadable = BookTextFailure("The words from the Mac could not be read.")
        guard let json = try? unpacked(data),
            let packed = try? JSONDecoder().decode(Packed.self, from: json), packed.v == 1,
            packed.t.count == packed.s.count, packed.t.count == packed.d.count
        else { throw unreadable }
        var words: [TimedWord] = []
        for index in packed.t.indices {
            // The Mac keeps each word's space and punctuation with it; here a word is only itself.
            let text = packed.t[index].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let start = Double(packed.s[index]) / 100
            words.append(TimedWord(text: text, start: start, end: start + Double(packed.d[index]) / 100))
        }
        return MacWords(
            engine: packed.engine, locale: packed.locale, madeAt: Date(timeIntervalSince1970: packed.madeAt),
            files: packed.files.map { File(ino: $0.ino, duration: $0.duration) }, words: words.sorted { $0.start < $1.start })
    }

    /// The most the words may unpack to: ten times those of a very long book. A few bytes can be made to unpack to more than the phone has.
    static let largest = 200_000_000

    static func unpacked(_ data: Data, largest: Int = largest) throws -> Data {
        var out = Data()
        let filter = try OutputFilter(.decompress, using: .zlib) { piece in
            guard let piece else { return }
            guard out.count + piece.count <= largest else { throw BookTextFailure("The words from the Mac are too large.") }
            out.append(piece)
        }
        // In pieces, so that it stops at the limit and not after it.
        var rest = data[...]
        while !rest.isEmpty {
            try filter.write(rest.prefix(16_384))
            rest = rest.dropFirst(16_384)
        }
        try filter.finalize()
        return out
    }

    /// What VoxCarrel sends, version 1: three arrays for the words, times in hundredths of a second.
    private struct Packed: Decodable {
        struct One: Decodable {
            var ino: String
            var duration: Double
        }
        var v: Int
        var engine: String
        var locale: String
        var madeAt: Double
        var files: [One]
        var t: [String]
        var s: [Int]
        var d: [Int]
    }

    /// Whether these words fit a book on this phone: one fetched from that Mac always does; any other only when
    /// it has the same files, each within half a second of the Mac's.
    public func fits(_ book: Book, fromThisMac: Bool) -> Bool {
        if fromThisMac { return true }
        return book.files.count == files.count && zip(book.files, files).allSatisfy { abs($0.duration - $1.duration) <= 0.5 }
    }
}

extension HeardWords {
    /// Words made on the Mac, for a whole book: every chapter is done.
    public init(mac: MacWords, chapters: Int) {
        self.init(words: mac.words, done: Set(0..<max(chapters, 1)))
    }
}
