import Foundation

// Books dropped in a computer's browser on the same Wi-Fi, sent straight to the phone.
// The phone serves one page; each file comes as its own PUT with the code shown on the phone.

/// The first lines of an HTTP request: what is asked for, and its headers.
public struct RequestHead: Equatable, Sendable {
    public let method: String
    public let path: String
    public let query: [String: String]
    private let headers: [String: String]

    /// Reads a head that ends with an empty line. Nil if it is not a request.
    public init?(_ data: Data) {
        guard let end = Self.end(in: data), let text = String(data: data.prefix(end), encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count == 3, first[2].hasPrefix("HTTP/"), let target = URLComponents(string: String(first[1])) else { return nil }
        method = String(first[0])
        path = target.path
        query = Dictionary((target.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        var headers: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { return nil }
            headers[line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        self.headers = headers
    }

    public func header(_ name: String) -> String? { headers[name.lowercased()] }

    /// How many bytes the body has, 0 when it says nothing or something below nothing.
    public var length: Int { max(0, header("content-length").flatMap(Int.init) ?? 0) }

    /// Where the body starts: the count of bytes up to and including the empty line, or nil if the head has not all come yet.
    public static func end(in data: Data) -> Int? {
        data.firstRange(of: Data("\r\n\r\n".utf8)).map { $0.upperBound - data.startIndex }
    }
}

/// A sent file's name, made safe to keep.
public enum DropName {
    /// The last part of the name, without leading dots or spaces, so it can never leave its folder. Nil if nothing is left.
    public static func safe(_ name: String) -> String? {
        let last = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        let seen = String(String.UnicodeScalarView(last.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }))
        let trimmed = seen.trimmingCharacters(in: .whitespacesAndNewlines).drop(while: { $0 == "." })
        return trimmed.isEmpty ? nil : String(trimmed)
    }

    /// Audiobook files the page takes; anything else is turned away.
    public static func isAudio(_ name: String) -> Bool {
        ["m4b", "m4a", "mp3", "aac"].contains((name as NSString).pathExtension.lowercased())
    }
}

/// The four-digit code the page must give, and the door that shuts after ten wrong tries.
public struct DropDoor: Sendable {
    public let code: String
    private var wrong = 0
    public private(set) var closed = false

    public init(code: String = String(format: "%04d", Int.random(in: 0...9999))) { self.code = code }

    public mutating func check(_ given: String?) -> Bool {
        guard !closed else { return false }
        if given == code { return true }
        wrong += 1
        if wrong >= 10 { closed = true }
        return false
    }

    /// The Mac's id and key, sent by an allowed Mac in place of the code. A wrong key counts toward the same ten tries as a wrong code.
    public mutating func check(mac id: String?, key given: String?, allowed: [AllowedMac]) -> AllowedMac? {
        guard !closed else { return nil }
        if let mac = AllowedMac.with(id: id, key: given, in: allowed) { return mac }
        wrong += 1
        if wrong >= 10 { closed = true }
        return nil
    }
}

/// Which file of how many. Nil for one that cannot be: the first is 1, and none is past the last.
public struct DropPart: Equatable, Sendable {
    public let part: Int, count: Int

    public init?(part: String?, of count: String?) {
        guard let part = Int(part ?? "1"), let count = Int(count ?? "1"), (1...5_000).contains(count), (1...count).contains(part) else { return nil }
        self.part = part
        self.count = count
    }
}

/// Whether a file fits, with some room left for the phone itself.
public enum DropRoom {
    static let left: Int64 = 300_000_000

    public static func has(_ length: Int, free: Int64) -> Bool { Int64(length) < free - left }
}

/// Files waiting for the rest of their book. A file on its own is a book at once; a folder's files are one book once all have come.
public struct DropShelf: Sendable {
    private struct Held { var drop: String, count: Int, files: [Int: URL] }
    private var waiting: [String: Held] = [:]

    public init() {}

    /// The names a whole book's files are given, in their order. Two can have the same one, from folders within its folder: then every
    /// file gets its number in front, so none takes the place of another and they are still seen as one book.
    public static func names(_ sent: [String]) -> [String] {
        guard Set(sent.map { $0.lowercased() }).count < sent.count else { return sent }
        return sent.enumerated().map { "\($0 + 1) \($1)" }
    }

    /// The book's files in order once it is whole, or nil while parts are still to come, and the files that no book waits for any longer.
    /// `drop` tells one sending from another: what is left of one that failed is never mixed with a later one of the same name.
    public mutating func arrived(_ file: URL, book: String, part: Int, of count: Int, drop: String = "") -> (whole: [URL]?, left: [URL]) {
        guard !book.isEmpty, count > 1 else { return ([file], []) }
        var held = waiting[book] ?? Held(drop: drop, count: count, files: [:]), left: [URL] = []
        if held.drop != drop || held.count != count {
            left = Array(held.files.values)
            held = Held(drop: drop, count: count, files: [:])
        }
        if let old = held.files.updateValue(file, forKey: part) { left.append(old) }
        waiting[book] = held.files.count < count ? held : nil
        return (held.files.count < count ? nil : held.files.sorted { $0.key < $1.key }.map(\.value), left)
    }

    /// Forgets every book that is not whole, and says which files it held.
    public mutating func emptied() -> [URL] {
        defer { waiting = [:] }
        return waiting.values.flatMap(\.files.values)
    }
}
