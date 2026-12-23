import Foundation

/// Any JSON, kept as it was, so what this app does not know is written back.
enum JSONValue: Codable, Equatable, Sendable {
    case null, bool(Bool), int(Int), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    /// Deeper than this nothing sensible is, and reading it could end the app.
    static let deepest = 64

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        guard decoder.codingPath.count <= Self.deepest else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "nested too deep") }
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    subscript(_ key: String) -> JSONValue? { if case .object(let o) = self { o[key] } else { nil } }
    var text: String? { if case .string(let s) = self { s } else { nil } }
    var list: [JSONValue]? { if case .array(let a) = self { a } else { nil } }
    var double: Double? {
        switch self {
        case .int(let v): Double(v)
        case .number(let v) where v.isFinite: v
        default: nil
        }
    }
    var whole: Int? { if case .int(let v) = self { v } else { nil } }
    var texts: [String]? { list.map { $0.compactMap(\.text) } }
}

/// `Title.bookmap`: a book's map as it goes between apps. Held as it was read, so fields and kinds this app does not know stay in it.
struct BookmapFile: Sendable {
    static let format = "book-map", version = 1
    var root: [String: JSONValue]

    /// Nil when it is not a book map at all.
    init?(_ data: Data) {
        guard case .object(let o)? = try? JSONDecoder().decode(JSONValue.self, from: data), o["format"]?.text == Self.format else { return nil }
        root = o
    }

    init(root: [String: JSONValue]) { self.root = root }

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(JSONValue.object(root))
    }
}

/// The book a file is for and what its sender wrote, read without the rest, which is most of it.
struct BookmapHead: Decodable, Sendable {
    /// More than this nobody writes by hand.
    static let most = 5_000
    var book: JSONValue?
    var entries: [JSONValue] = []
    /// The fingerprints of the recording.
    var files: [String?] { book?["files"]?.list?.map { $0["fingerprint"]?.text } ?? [] }

    private enum Key: String, CodingKey { case format, version, book, yours }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        guard try c.decode(String.self, forKey: .format) == BookmapFile.format, try c.decode(Int.self, forKey: .version) == BookmapFile.version else { throw CocoaError(.coderInvalidValue) }
        book = try? c.decode(JSONValue.self, forKey: .book)
        // Each is made of everyone on the map, so there are no more of a kind, nor of all they name, than a person would make.
        var room = Self.mostOf, parts = Self.mostParts
        for e in ((try? c.decode([Lossy<JSONValue>].self, forKey: .yours)) ?? []).compactMap(\.value) where entries.count < Self.most && Self.sane(e) {
            let what = e["what"]?.text ?? "", size = e["value"].map(Self.parts) ?? 0
            guard room[what, default: 2_000] > 0, size <= parts else { continue }
            room[what, default: 2_000] -= 1
            parts -= size
            entries.append(e)
        }
    }

    private static let mostOf = ["idea": 1_000, "join": 500, "split": 500, "namedby": 500, "out": 500, "line": 500, "name": 1_000, "kind": 1_000]
    /// The times and names in all their lists together.
    private static let mostParts = 20_000

    private static func parts(_ v: JSONValue) -> Int {
        switch v {
        case .array(let a): a.reduce(a.count) { $0 + parts($1) }
        case .object(let o): o.values.reduce(0) { $0 + parts($1) }
        default: 0
        }
    }

    /// No name or word is as long as a page, and no note as long as a book.
    private static func sane(_ e: JSONValue) -> Bool {
        func fits(_ v: JSONValue, _ most: Int) -> Bool {
            switch v {
            case .string(let s): s.utf8.count <= most
            case .array(let a): a.count <= 1_000 && a.allSatisfy { fits($0, most) }
            case .object(let o): o.allSatisfy { fits($0.value, $0.key == "text" ? 400_000 : most) }
            default: true
            }
        }
        // An id can be made of several names.
        return e["id"]?.text.map { $0.utf8.count <= 8_000 } ?? false && e["value"].map { fits($0, 800) } ?? false
    }
}

/// What an app found in a book: people, places, things and ideas, what they are called, and what they are to each other. Every fact
/// has the moment by which the book has told it. Read entry by entry. Only `MapDoor` reads it.
struct MadeMap: Decodable, Sendable {
    /// When a fact is told: `from`, and the place of each piece of its evidence. Nil where that is missing or makes no sense.
    struct Told: Sendable {
        var places: [Double]?
        /// The last of them.
        var from: Double? { places?.max() }
    }
    struct Name: Decodable, Sendable {
        var name: String
        /// A name, or only a description: "The stranger".
        var proper: Bool
        var told: Told
        var said: [Double]

        init(name: String, proper: Bool, told: Told, said: [Double]) { (self.name, self.proper, self.told, self.said) = (name, proper, told, said) }

        enum Key: String, CodingKey { case name, type, from, evidence, said }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            name = try c.decode(String.self, forKey: .name).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            // An idea's key is not a name, and a page of text is not either.
            guard !name.isEmpty, name.count <= 200, !name.hasPrefix("idea:") else { throw CocoaError(.coderInvalidValue) }
            proper = (try? c.decode(String.self, forKey: .type)) != "description"
            told = MadeMap.told(c, .from, .evidence)
            said = ((try? c.decode([Lossy<Double>].self, forKey: .said)) ?? []).compactMap(\.value).filter { $0 >= 0 && $0 <= MadeMap.latest }.sorted()
        }
    }
    struct Thing: Decodable, Sendable {
        var kind: String
        var names: [Name]

        init(kind: String, names: [Name]) { (self.kind, self.names) = (kind, names) }

        enum Key: String, CodingKey { case kind, names }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            kind = try c.decode(String.self, forKey: .kind)
            names = Array(try c.decode([Lossy<Name>].self, forKey: .names).compactMap(\.value).prefix(MadeMap.mostNames))
        }
    }
    struct Link: Decodable, Sendable {
        var a: String, b: String
        /// What `a` is to `b`, before b's name: "brother of". And the other way round, where the maker said.
        var word: String?, back: String?
        var kind: CastTieKind?
        var told: Told

        enum Key: String, CodingKey { case a, b, word, back, kind, from, evidence }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            func text(_ k: Key) -> String? { (try? c.decode(String.self, forKey: k)).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty || $0.utf8.count > 800 ? nil : $0 } }
            a = try c.decode(String.self, forKey: .a)
            b = try c.decode(String.self, forKey: .b)
            word = text(.word)
            back = text(.back)
            kind = text(.kind).flatMap(CastTieKind.init)
            told = MadeMap.told(c, .from, .evidence)
        }
    }
    struct Same: Decodable, Sendable {
        var a: String, b: String
        var told: Told

        enum Key: String, CodingKey { case a, b, from, evidence }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            a = try c.decode(String.self, forKey: .a)
            b = try c.decode(String.self, forKey: .b)
            told = MadeMap.told(c, .from, .evidence)
        }
    }
    struct Span: Decodable, Sendable { var from: Double, to: Double }
    struct File: Decodable, Sendable { var fingerprint: String }

    /// More than any book has. A map someone sent can claim any number.
    static let mostNames = 500, mostThings = 3_000, mostScenes = 5_000, mostLinks = 20_000
    /// The names of all things together, and the times they are said.
    static let mostSpellings = 10_000, mostSaid = 200_000
    /// The last moment a book can have, in seconds: thirty years in.
    static let latest = 1e9

    var things: [Thing] = []
    var links: [Link] = []
    var same: [Same] = []
    var scenes: [Span] = []
    /// The fingerprints of the recording its times belong to, in order.
    var files: [String] = []
    /// How far into the book it was made from. Nil for all of it.
    var read: Double?

    init() {}

    private struct By: Decodable { var read: Double? }
    private enum Key: String, CodingKey { case format, version, book, made }
    private enum BookKey: String, CodingKey { case files }
    private enum MadeKey: String, CodingKey { case things, links, same, scenes, by }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        guard try c.decode(String.self, forKey: .format) == BookmapFile.format, try c.decode(Int.self, forKey: .version) == BookmapFile.version else { throw CocoaError(.coderInvalidValue) }
        let made = try c.nestedContainer(keyedBy: MadeKey.self, forKey: .made)
        func list<T: Decodable & Sendable>(_ key: MadeKey) -> [T] { ((try? made.decode([Lossy<T>].self, forKey: key)) ?? []).compactMap(\.value) }
        things = Array(list(.things).prefix(Self.mostThings))
        // All of them together, too: a few hundred names each, said a few thousand times each, is more than any book.
        var names = Self.mostSpellings, said = Self.mostSaid
        for t in things.indices {
            things[t].names = Array(things[t].names.prefix(max(0, names)))
            names -= things[t].names.count
            for n in things[t].names.indices {
                things[t].names[n].said = Array(things[t].names[n].said.prefix(max(0, said)))
                said -= things[t].names[n].said.count
            }
        }
        links = Array(list(.links).prefix(Self.mostLinks))
        read = (try? made.decode(By.self, forKey: .by))?.read
        same = Array(list(.same).prefix(Self.mostLinks))
        scenes = Array(list(.scenes).filter { $0.from >= 0 && $0.to >= $0.from && $0.to <= Self.latest }.prefix(Self.mostScenes))
        let all = (try? c.nestedContainer(keyedBy: BookKey.self, forKey: .book).decode([Lossy<File>].self, forKey: .files)) ?? []
        // One that does not read, and which recording it is cannot be told.
        files = all.contains { $0.value == nil } ? [] : all.compactMap { $0.value?.fingerprint }
    }

    fileprivate static func told<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ from: K, _ evidence: K) -> Told {
        guard let at = try? c.decode(Double.self, forKey: from), at >= 0, at <= latest else { return Told() }
        guard c.contains(evidence), (try? c.decodeNil(forKey: evidence)) != true else { return Told(places: [at]) }
        guard let more = try? c.decode([Double].self, forKey: evidence), more.allSatisfy({ $0 >= 0 && $0 <= latest }) else { return Told() }
        return Told(places: more + [at])
    }
}

/// An entry that may make no sense, so the others are still read.
struct Lossy<T: Decodable & Sendable>: Decodable, Sendable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}
