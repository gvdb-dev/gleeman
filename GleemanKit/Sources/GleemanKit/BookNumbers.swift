import Foundation

/// The numbers a book is known by in shops and catalogues. Never both missing.
public struct BookNumbers: Codable, Equatable, Hashable, Sendable {
    /// Always 13 digits.
    public let isbn: String?
    public let asin: String?

    /// Nil when neither is a number a book can have.
    public init?(isbn: String?, asin: String?) {
        self.isbn = isbn.flatMap(Self.isbn13)
        self.asin = asin.flatMap(Self.tidy)
        if self.isbn == nil, self.asin == nil { return nil }
    }

    public func shares(with other: BookNumbers) -> Bool {
        (isbn != nil && isbn == other.isbn) || (asin != nil && asin == other.asin)
    }

    /// The one these agree on. Nil when they do not, as with files that are not parts of the same book.
    static func shared(_ all: [BookNumbers?]) -> BookNumbers? {
        let some = Set(all.compactMap { $0 })
        return some.count == 1 ? some.first : nil
    }

    private static func tidy(_ asin: String) -> String? {
        let text = asin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return text.wholeMatch(of: /[A-Z0-9]{10}/) != nil && text.contains { $0 != "0" } ? text : nil
    }

    /// The last digit of an ISBN checks the others, so a mistyped one is found out.
    private static func isbn13(_ text: String) -> String? {
        let last = text.split(separator: ":").last.map(String.init) ?? text
        let signs = last.uppercased().filter { !$0.isWhitespace && $0 != "-" && $0 != "\u{2010}" && $0 != "\u{2013}" }
        if signs.wholeMatch(of: /97[89][0-9]{10}/) != nil { return check(signs.prefix(12)) == signs.last ? signs : nil }
        guard signs.wholeMatch(of: /[0-9]{9}[0-9X]/) != nil, signs.contains(where: { $0 != "0" }) else { return nil }
        let sum = signs.enumerated().reduce(0) { $0 + (10 - $1.offset) * ($1.element == "X" ? 10 : $1.element.wholeNumberValue ?? 0) }
        let start = "978" + signs.prefix(9)
        return sum % 11 == 0 ? start + String(check(start[...])) : nil
    }

    private static func check(_ twelve: Substring) -> Character {
        let sum = twelve.enumerated().reduce(0) { $0 + ($1.offset % 2 == 0 ? 1 : 3) * ($1.element.wholeNumberValue ?? 0) }
        return Character(String((10 - sum % 10) % 10))
    }
}
