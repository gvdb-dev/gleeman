import Foundation

/// A title without what is written differently from one file to the next: brackets, "The", the subtitle.
public struct BookTitle: Sendable {
    /// All of it, and the part before a subtitle.
    public let whole: String, main: String
    /// The numbers in it, also those in brackets: "(1 of 5)" is not "(2 of 5)".
    public let numbers: [String]

    public init(_ full: String) {
        // A title out of a file can be any length, and looking for brackets takes long in a very long one.
        let title = String(full.prefix(300))
        whole = Self.key(title)
        // Looked for in plain text first: most titles have neither, and a library has thousands.
        let isLong = title.contains { ":;-–".contains($0) }
        main = isLong ? Self.key(title.firstRange(of: #/[:;]| [-–] /#).map { String(title[..<$0.lowerBound]) } ?? title) : whole
        numbers = Self.words(full).filter { $0.allSatisfy(\.isNumber) }
    }

    /// A subtitle can be missing on one side. With two different ones they are two books.
    public func fits(_ other: BookTitle) -> Bool {
        !whole.isEmpty && !other.whole.isEmpty && (whole == other.whole || main == other.whole || whole == other.main)
            && (numbers.isEmpty || other.numbers.isEmpty || numbers == other.numbers)
    }

    /// Who wrote it, whichever way round the name is written.
    public static func names(_ author: String) -> Set<String> { Set(words(author).filter { $0.count > 2 && $0 != "author" && $0 != "various" }) }

    private static func key(_ title: String) -> String {
        let all = words(title.contains { "([".contains($0) } ? title.replacing(/\([^)]*\)|\[[^\]]*\]/, with: " ") : title), own = all.filter { !small.contains($0) }
        return (own.isEmpty ? all : own).joined(separator: " ")
    }
    private static let small: Set<String> = ["the", "a", "an", "of", "and", "in", "to", "unabridged", "audiobook", "novel", "book", "by"]

    private static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).filter { $0 != "'" && $0 != "’" }
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}
