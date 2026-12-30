import Foundation

/// A Mac running VoxCarrel, or an Audiobookshelf server, that Gleeman keeps in step with.
public struct Connection: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case voxcarrel, audiobookshelf }
    public var id: UUID
    public var kind: Kind
    /// What the listener sees: "MacBook Pro", or the server's address.
    public var name: String
    /// Where to reach it, tried in order: at home first, then away.
    public var addresses: [URL]
    /// The name Gleeman signs in with.
    public var user: String
    /// The library whose books are listed.
    public var library: String?
    public var books = true
    public var place = true
    public var marks = true
    public var words = true
    public var details = true
    public var inStep: Date?
    public var count: Int?
    /// What is fetched to this phone by itself. Nil means only books that are started.
    public var keep: KeepAhead?
    /// Nil means fetching ahead waits for Wi-Fi.
    public var wifiOnly: Bool?
    /// The networks the listener uses it on where it has no https, and the ones where they said no. See `NetworkHere`.
    public var networks: [String]?
    public var notOn: [String]?
    public var keeping: KeepAhead { keep ?? .started }
    public var onlyOnWiFi: Bool { wifiOnly ?? true }

    public init(id: UUID = UUID(), kind: Kind, name: String, addresses: [URL], user: String) {
        self.id = id
        self.kind = kind
        self.name = name
        self.addresses = addresses
        self.user = user
    }
}

/// The speed and sound a book is played with, as the Mac keeps them for the listener's other devices.
public struct Listening: Codable, Equatable, Sendable {
    public var speed: Double?
    public var sound: Sound?
    public init(speed: Double? = nil, sound: Sound? = nil) {
        self.speed = speed
        self.sound = sound
    }
    public var isNothing: Bool { speed == nil && sound == nil }
}

/// "Finished" as a thing of its own, apart from the place: what it is, and when and where it was set.
public struct FinishedFlag: Equatable, Sendable {
    public var value: Bool
    public var setAt: Date
    public var device: String?
    public init(value: Bool, setAt: Date, device: String? = nil) {
        self.value = value
        self.setAt = setAt
        self.device = device
    }
}

/// What to do about the finished flag at a round: take theirs, or say mine.
public struct FlagStep: Equatable, Sendable {
    public var take: FinishedFlag?
    public var send: Bool
    public init(take: FinishedFlag?, send: Bool) { self.take = take; self.send = send }
}

/// Why a round with a Mac or a server did not finish.
public enum StepTrouble: Error, Equatable, Sendable {
    case unreachable, refused, notServing, noLibrary

    /// What an answer that was not "here you are" means. VoxCarrel says 404 when it is not serving players, 503 when no library is open.
    public init(status: Int) {
        switch status {
        case 401, 403: self = .refused
        case 404: self = .notServing
        case 503: self = .noLibrary
        default: self = .unreachable
        }
    }
}

/// What the code VoxCarrel shows says.
public struct Invitation: Equatable, Sendable {
    public var name: String
    public var addresses: [URL]
    public var device: String
    public var token: String
}

extension Connection {
    /// With no password left in an address, as one saved by an earlier version may have.
    public var plain: Connection {
        var out = self
        out.addresses = addresses.map { URLComponents(url: $0, resolvingAgainstBaseURL: false).flatMap(Connecting.plain) ?? $0 }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        return out
    }
}

public enum Connecting {
    /// What the listener typed, as an address. A bare name gets http and the usual port.
    public static func address(_ typed: String, port: Int) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        let bare = !text.contains("://")
        guard var parts = URLComponents(string: bare ? "http://" + text : text), ["http", "https"].contains(parts.scheme ?? ""),
              let host = parts.host, !host.isEmpty else { return nil }
        if bare, parts.port == nil { parts.port = port }
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        // VoxCarrel shows its catalogue's address, which ends in /opds: the Mac's own address is meant.
        for ending in ["/opds2", "/opds"] where parts.path.hasSuffix(ending) {
            parts.path.removeLast(ending.count)
            while parts.path.hasSuffix("/") { parts.path.removeLast() }
            break
        }
        parts.query = nil
        parts.fragment = nil
        return plain(parts)
    }

    /// Without a name and password typed into it: an address is kept and shown in the open, and the sign-in is what is used.
    static func plain(_ address: URLComponents) -> URL? {
        var parts = address
        parts.user = nil
        parts.password = nil
        return parts.url
    }

    /// Where to reach a Mac found on this network: the number it answered at, then its own name, which still finds it when the number changes.
    public static func addresses(ip: URL?, host: String?, port: Int) -> [URL] {
        var name = (host ?? "").trimmingCharacters(in: .whitespaces)
        while name.hasSuffix(".") { name.removeLast() }
        let named = name.isEmpty ? nil : URL(string: "http://\(name):\(port)")
        return [ip, named].compactMap { $0 }.reduce(into: [URL]()) { if !$0.contains($1) { $0.append($1) } }
    }

    /// The connection that is here already for this person at this address, so that signing in again renews it and does not add a second.
    public static func known(at address: URL, user: String, in connections: [Connection]) -> UUID? {
        return connections.first { $0.addresses.contains { place($0) == place(address) } && $0.user.lowercased() == user.lowercased() }?.id
    }

    /// However it was typed: capitals in the name, and http or https, make no other server of it. Another port does.
    private static func place(_ url: URL) -> String { "\(url.host()?.lowercased() ?? ""):\(url.port ?? 0)\(url.path() == "/" ? "" : url.path())" }

    /// The Mac that is here already at one of these addresses.
    public static func known(mac addresses: [URL], in connections: [Connection]) -> UUID? {
        let places = Set(addresses.map(place))
        return connections.first { $0.kind == .voxcarrel && $0.addresses.contains { places.contains(place($0)) } }?.id
    }

    /// Whether what a server lists is what these books came from: of the numbers both have, nearly all are the same books, and most of
    /// these are there to compare. A number alone says nothing, as every Mac begins with one, and two Macs can have some of the same books.
    public static func isSame(_ listed: [ShelfBook], as books: [Book]) -> Bool {
        let there = Dictionary(listed.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let both = books.compactMap { book -> Bool? in
            guard let link = book.link, let one = there[link.path] else { return nil }
            // Its title can have been changed at either end. Its length has not.
            let length = book.duration > 0 ? book.duration : link.seconds ?? 0
            return one.title == book.title || length > 60 && abs(one.duration - length) < 2
        }
        return !both.isEmpty && both.count * 2 >= books.count && both.count { $0 } * 10 >= both.count * 9
    }

    /// The link inside the code VoxCarrel shows for a new device. Nil for any other code.
    public static func invitation(_ text: String) -> Invitation? {
        guard let parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), parts.scheme == "voxcarrel", parts.host == "connect" else { return nil }
        let items = parts.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        let addresses = items.filter { $0.name == "address" }.compactMap { $0.value.flatMap { address($0, port: 0) } }
        guard !addresses.isEmpty, let token = value("token"), !token.isEmpty else { return nil }
        return Invitation(name: value("name") ?? "VoxCarrel", addresses: addresses, device: value("device") ?? "", token: token)
    }
}

/// Where the listener is in a book, as another device left it.
public struct RemotePlace: Equatable, Sendable {
    public var seconds: Double
    public var at: Date
    public var finished: Bool
    /// "ebook" when the place came from reading, not listening.
    public var from: String?
    public var device: String?
    /// The finished flag, from a Mac that keeps one.
    public var flag: FinishedFlag?
    public init(seconds: Double, at: Date, finished: Bool, from: String? = nil, device: String? = nil) {
        self.seconds = seconds
        self.at = at
        self.finished = finished
        self.from = from
        self.device = device
    }
}

/// One audio file of a book on a server.
public struct ShelfFile: Equatable, Sendable {
    public var name: String
    /// What to ask the server for.
    public var path: String
    public var duration: Double
}

/// A book as a server lists it.
public struct ShelfBook: Equatable, Sendable {
    public var id: String
    public var title: String
    public var author: String
    public var narrator: String
    public var series: String?
    public var seriesNumber: Double?
    public var duration: Double
    public var size: Int64?
    public var files: [ShelfFile] = []
    public var chapters: [Chapter] = []
    public var place: RemotePlace?
    public var numbers: BookNumbers?
    /// What the book is about, as the server says it, the plainest first. Not tidied yet: that takes seconds for a large library.
    public var descriptions: [String] = []
    /// The same in plain words.
    public var about: String? { BookAbout.tidy(all: descriptions) }
}

public enum ShelfError: Error, Equatable { case notUnderstood }

/// Reading what an Audiobookshelf server says. VoxCarrel answers the same way.
public enum Shelf {
    private static func object(_ data: Data) throws -> [String: Any] {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw ShelfError.notUnderstood }
        return object
    }
    /// Nil for a number no book, place or date has: a whole number could not be made of it.
    private static func number(_ value: Any?) -> Double? {
        let said: Double?
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { said = number.doubleValue } else { said = (value as? String).flatMap(Double.init) }
        return said.flatMap { abs($0) < 1e15 ? $0 : nil }
    }
    /// A place in its series. As in the tags of a file.
    private static func seriesNumber(_ value: Any?) -> Double? { number(value).flatMap { abs($0) < 1e9 ? $0 : nil } }
    private static func text(_ value: Any?) -> String { (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    private static func date(_ value: Any?) -> Date? { number(value).map { Date(timeIntervalSince1970: $0 / 1_000) } }

    /// "Epic Cycle #2" as a name and a number.
    static func series(_ said: String) -> (String?, Double?) {
        let first = said.components(separatedBy: ", ").first ?? said
        guard !first.isEmpty else { return (nil, nil) }
        if let hash = first.range(of: " #", options: .backwards), Double(first[hash.upperBound...]) != nil { return (String(first[..<hash.lowerBound]), seriesNumber(String(first[hash.upperBound...]))) }
        return (first, nil)
    }

    private static func book(_ item: [String: Any]) -> ShelfBook? {
        guard let id = item["id"] as? String, let media = item["media"] as? [String: Any] else { return nil }
        let metadata = media["metadata"] as? [String: Any] ?? [:]
        var author = text(metadata["authorName"]), narrator = text(metadata["narratorName"])
        if let authors = metadata["authors"] as? [[String: Any]] { author = authors.map { text($0["name"]) }.filter { !$0.isEmpty }.joined(separator: ", ") }
        if let narrators = metadata["narrators"] as? [String] { narrator = narrators.joined(separator: ", ") }
        var (series, number) = Shelf.series(text(metadata["seriesName"]))
        if let all = metadata["series"] as? [[String: Any]], let first = all.first, !text(first["name"]).isEmpty { (series, number) = (text(first["name"]), seriesNumber(first["sequence"])) }
        return ShelfBook(id: id, title: text(metadata["title"]), author: author, narrator: narrator, series: series, seriesNumber: number,
                         duration: Shelf.number(media["duration"]) ?? 0, size: Shelf.number(media["size"]).flatMap { $0 < 1e13 ? Int64($0) : nil },
                         numbers: BookNumbers(isbn: metadata["isbn"] as? String, asin: metadata["asin"] as? String),
                         descriptions: ["descriptionPlain", "description"].compactMap { metadata[$0] as? String })
    }

    /// The audiobooks in a library's list. Books with no audio are left out.
    public static func books(inList data: Data) throws -> [ShelfBook] {
        guard let results = try object(data)["results"] as? [[String: Any]] else { throw ShelfError.notUnderstood }
        return results.compactMap { item in
            guard let media = item["media"] as? [String: Any], (number(media["numTracks"]) ?? number(media["numAudioFiles"]) ?? 0) > 0 || (number(media["duration"]) ?? 0) > 0 else { return nil }
            return book(item)
        }
    }

    /// The same, off the main thread: a large library's list takes a while to read.
    @concurrent public static func listed(_ data: Data) async throws -> [ShelfBook] { try books(inList: data) }

    private static let audio: Set<String> = ["m4b", "m4a", "mp4", "mp3", "aac", "flac", "alac", "ogg", "oga", "opus", "wav", "aif", "aiff", "caf", "wma", "webma", "mka", "awb", "mpeg", "mpg"]

    /// One book in full: its files in order, its chapters, and where the listener is if the server says.
    public static func book(inItem data: Data) throws -> ShelfBook {
        let item = try object(data)
        guard var book = book(item), let media = item["media"] as? [String: Any] else { throw ShelfError.notUnderstood }
        let tracks = (media["tracks"] as? [[String: Any]] ?? []).sorted { (number($0["index"]) ?? 0) < (number($1["index"]) ?? 0) }
        var used: Set<String> = []
        for (index, track) in tracks.enumerated() {
            guard var path = track["contentUrl"] as? String else { continue }
            // It is put behind the server's address, where "@elsewhere.example/a" would name another server.
            if !path.hasPrefix("/") { path = "/" + path }
            // Only the last part of a name is used, so a file can never land outside the book's own folder.
            // And only an audio file's name: another could take the place of what Gleeman keeps there.
            var name = ((text((track["metadata"] as? [String: Any])?["filename"]) as NSString).lastPathComponent)
            if !audio.contains((name as NSString).pathExtension.lowercased()) || name.contains("/") || name.utf8.count > 200 { name = "\(index + 1).m4a" }
            while used.contains(name.lowercased()) { name = "\(index + 1) \(name)" }
            used.insert(name.lowercased())
            book.files.append(ShelfFile(name: name, path: path, duration: number(track["duration"]) ?? 0))
        }
        book.chapters = (media["chapters"] as? [[String: Any]] ?? []).compactMap { chapter in number(chapter["start"]).map { Chapter(title: text(chapter["title"]), start: $0) } }
        book.place = (item["userMediaProgress"] as? [String: Any]).flatMap(place)
        return book
    }

    private static func place(_ said: [String: Any]) -> RemotePlace? {
        guard let seconds = number(said["currentTime"]) else { return nil }
        let from = said["voxcarrelSource"] as? String, device = said["voxcarrelDevice"] as? String
        var place = RemotePlace(seconds: seconds, at: date(said["lastUpdate"]) ?? .distantPast, finished: said["isFinished"] as? Bool == true, from: from, device: device)
        if let flag = said["voxcarrelFinished"] as? [String: Any], let value = flag["value"] as? Bool, let setAt = date(flag["setAt"]) {
            place.flag = FinishedFlag(value: value, setAt: setAt, device: flag["device"] as? String)
        }
        return place
    }

    /// The place an Audiobookshelf server keeps of one book, asked for by itself.
    public static func place(inProgress data: Data) throws -> RemotePlace {
        guard let place = place(try object(data)) else { throw ShelfError.notUnderstood }
        return place
    }

    /// Whether an answer at VoxCarrel's own address is VoxCarrel's. That something answered there is not enough.
    public static func isVoxCarrel(about data: Data) -> Bool { (try? object(data))?["app"] as? String == "voxcarrel" }

    /// What a Mac says it offers, in its answer about itself. Empty for one that says nothing.
    public static func capabilities(inAbout data: Data) -> Set<String> {
        Set(((try? object(data))?["capabilities"] as? [String]) ?? [])
    }

    /// Every place the server keeps, by the book's id there. Read from a sign-in's answer or from "me".
    public static func places(inSignIn data: Data) throws -> [String: RemotePlace] {
        let said = try object(data), user = said["user"] as? [String: Any] ?? said
        var places: [String: RemotePlace] = [:]
        for one in user["mediaProgress"] as? [[String: Any]] ?? [] {
            if let id = one["libraryItemId"] as? String, let place = place(one) { places[id] = place }
        }
        return places
    }

    /// The pass a sign-in's answer gives, or a renewal's, and the library to list.
    public static func signIn(_ data: Data) throws -> (pass: ShelfPass, library: String?) {
        let said = try object(data), user = said["user"] as? [String: Any] ?? [:]
        guard let token = (user["accessToken"] as? String) ?? (user["token"] as? String), !token.isEmpty else { throw ShelfError.notUnderstood }
        let renewal = (user["refreshToken"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return (ShelfPass(access: token, renewal: renewal), said["userDefaultLibraryId"] as? String)
    }

    static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }
    }
    static func names(_ author: String) -> Set<String> {
        Set(author.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split { !$0.isLetter }.map(String.init).filter { $0.count > 1 })
    }

    /// The server's copy of a book that is already on this phone: the same title, the same author whichever way round the name is written,
    /// and the same length to within half a percent. Nil when none fits, or more than one does.
    public static func twin(of book: Book, in listed: [ShelfBook]) -> ShelfBook? {
        guard book.duration > 0 else { return nil }
        let fits = listed.filter { other in
            key(other.title) == key(book.title) && !key(book.title).isEmpty && names(other.author) == names(book.author)
                && abs(other.duration - book.duration) <= max(5, book.duration * 0.005)
        }
        return fits.count == 1 ? fits[0] : nil
    }

    /// The same for many books at once, each listed one given to one book only. The listed ones are laid out by title first, so a
    /// large library against a large server does not compare every book with every other. Runs off the main thread.
    @concurrent public static func twins(of books: [Book], in listed: [ShelfBook]) async -> [UUID: String] {
        let byTitle = Dictionary(grouping: listed) { key($0.title) }
        var taken: Set<String> = [], found: [UUID: String] = [:]
        for book in books {
            guard let twin = twin(of: book, in: (byTitle[key(book.title)] ?? []).filter { !taken.contains($0.id) }) else { continue }
            found[book.id] = twin.id
            taken.insert(twin.id)
        }
        return found
    }

    /// Stands in for a fingerprint, which needs the file itself.
    public static func fingerprint(connection: UUID, item: String) -> String { "shelf:\(connection.uuidString)/\(item)" }

    /// A book for one the server lists, before its files are here.
    public static func book(for listed: ShelfBook, connection: UUID, id: UUID) -> Book {
        let title = listed.title.isEmpty ? "Untitled" : listed.title
        var book = Book(id: id, title: title, author: listed.author, narrator: listed.narrator, series: listed.series, seriesNumber: listed.seriesNumber,
                        files: [BookFile(name: "", duration: 0, fingerprint: fingerprint(connection: connection, item: listed.id))],
                        chapters: [Chapter(title: title, start: 0)], hasCover: false)
        book.link = BookLink(folder: connection, path: listed.id)
        book.link?.size = listed.size
        book.link?.seconds = listed.duration > 0 ? listed.duration : nil
        book.numbers = listed.numbers
        return book
    }

    /// The files of a book about to be fetched. Until they are here and read, the lengths known before stand where they are the same
    /// files. Where they are not there are none, and the book is not taken for one that is here.
    public static func files(_ theirs: [ShelfFile], connection: UUID, item: String, known: [BookFile]) -> [BookFile] {
        let first = fingerprint(connection: connection, item: item)
        let same = known.map(\.name) == theirs.map(\.name)
        return theirs.enumerated().map { BookFile(name: $1.name, duration: same ? known[$0].duration : 0, fingerprint: $0 == 0 ? first : "\(first)/\($0 + 1)", path: $1.path) }
    }

    /// The listed books that the library does not have yet, leaving out ones the listener removed.
    public static func new(_ listed: [ShelfBook], connection: UUID, books: [Book], hidden: Set<String>) -> [ShelfBook] {
        let known = Set(books.filter { $0.link?.folder == connection }.compactMap { $0.link?.path })
        return listed.filter { !known.contains($0.id) && !hidden.contains(fingerprint(connection: connection, item: $0.id)) }
    }
}

/// A mark as the Mac holds it.
public struct RemoteMark: Codable, Equatable, Sendable {
    public var id: UUID
    public var text: String
    /// True when the words are the book's own, not what was heard.
    public var fromBook: Bool
    public var note: String
    public init(id: UUID, text: String, fromBook: Bool, note: String) {
        self.id = id
        self.text = text
        self.fromBook = fromBook
        self.note = note
    }
}

public struct Settled<Value: Equatable & Sendable>: Equatable, Sendable {
    public var value: Value?
    public var send: Bool
    public init(value: Value?, send: Bool) {
        self.value = value
        self.send = send
    }
}

/// The rules for keeping in step: what to offer, what to take, what to send.
/// What to do about "finished" at a round: take it from the server, or say it there.
public struct Finishing: Equatable, Sendable {
    public var take: Bool
    public var send: Bool
    public init(take: Bool, send: Bool) { self.take = take; self.send = send }
}

public enum Step {
    /// Whether an answer about a book's words means "not just now": VoxCarrel says 503 when the drive with its library is away.
    /// The words are still there, so they are asked for again later. A 404 means the book has none.
    public static func wordsAway(status: Int) -> Bool { status == 503 }

    /// The other place, when it is worth asking about: later than mine, and more than half a minute further on.
    /// Behind is never offered, nor my own place coming back, nor one already turned down.
    public static func offer(mine: Double, saved: Date, theirs: RemotePlace, lastSent: Double? = nil, declined: Date? = nil) -> RemotePlace? {
        // A book begun here less than a minute ago has no place of its own yet, however new its saved time.
        guard theirs.at > saved || mine < 60, theirs.seconds > mine + 30 else { return nil }
        if let lastSent, abs(lastSent - theirs.seconds) < 2 { return nil }
        if let declined, theirs.at <= declined { return nil }
        return theirs
    }

    /// What to go on holding of the other place, asked before the listener has moved. Nil for the one this phone said last, and for one
    /// older than a place they already have here: going back to the start later makes neither a place elsewhere.
    public static func held(_ theirs: RemotePlace, mine: Double, saved: Date, lastSent: Double?) -> RemotePlace? {
        if let lastSent, abs(lastSent - theirs.seconds) < 2 { return nil }
        return mine >= 60 && theirs.at <= saved ? nil : theirs
    }

    /// `mine` is given when both sides moved and the other may be further back.
    public static func title(_ place: RemotePlace, mine: Double? = nil) -> String {
        if let mine, place.seconds <= mine { return "You also listened elsewhere" }
        return place.from == "ebook" ? "You are further on in the ebook" : "You are further on elsewhere"
    }

    /// "The Ponds, 6 min in · KOReader, an hour ago"
    public static func detail(_ place: RemotePlace, chapters: [Chapter], now: Date) -> String {
        let ago = Int(told(now.timeIntervalSince(place.at)))
        let when = ago < 60 ? "just now" : ago < 3600 ? "\(ago / 60) min ago" : ago < 7200 ? "an hour ago" : ago < 86400 ? "\(ago / 3600) hours ago" : ago < 172_800 ? "yesterday" : "\(ago / 86400) days ago"
        return spot(place.seconds, chapters: chapters) + " \u{00B7} " + [place.device, when].compactMap { $0 }.joined(separator: ", ")
    }

    /// "The Ponds, 6 min in"
    public static func spot(_ seconds: Double, chapters: [Chapter]) -> String {
        let chapter = chapters.last { $0.start <= seconds } ?? chapters.first
        let into = Int(told(seconds - (chapter?.start ?? 0)))
        let length = into < 60 ? "\(into) s in" : into < 3600 ? "\(into / 60) min in" : "\(into / 3600) h \(into % 3600 / 60) min in"
        return [chapter?.title, length].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// A place, said the way Audiobookshelf takes one.
    /// With a flag, "finished" is also said as a thing of its own, which only a Mac that keeps one reads.
    /// `finished` is left out when nil.
    public static func body(seconds: Double, duration: Double, finished: Bool?, at: Date, flag: FinishedFlag? = nil) throws -> Data {
        func ms(_ date: Date) -> Int { Int((min(1e12, max(-1e12, date.timeIntervalSince1970)) * 1_000).rounded()) }
        // JSON has no word for a number that is none.
        let seconds = seconds.isFinite ? seconds : 0, duration = duration.isFinite ? duration : 0
        var said: [String: Any] = [
            "currentTime": seconds, "duration": duration, "progress": duration > 0 ? min(1, max(0, seconds / duration)) : 0,
            "lastUpdate": ms(at),
        ]
        if let finished { said["isFinished"] = finished }
        if let flag {
            var inner: [String: Any] = ["value": flag.value, "setAt": ms(flag.setAt)]
            if let device = flag.device { inner["device"] = device }
            said["voxcarrelFinished"] = inner
        }
        return try JSONSerialization.data(withJSONObject: said)
    }

    /// The finished flag, with a Mac that keeps one: the side that set it last wins, and at the same moment the Mac does.
    /// `sent` is the time of the flag last said, so one the Mac has not answered with yet is not said again.
    public static func finished(mine: Bool, mineAt: Date?, theirs: FinishedFlag?, sent: Date?) -> FlagStep {
        guard let theirs else { return FlagStep(take: nil, send: mineAt != nil && mineAt != sent) }
        guard theirs.value != mine else { return FlagStep(take: nil, send: false) }
        if let mineAt, mineAt > theirs.setAt { return FlagStep(take: nil, send: true) }
        return FlagStep(take: theirs, send: false)
    }

    /// Speed and sound are settled apart, so a change to one here does not lose a change to the other elsewhere.
    public static func settle(base: Listening, mine: Listening, theirs: Listening) -> (value: Listening, send: Bool) {
        // No player goes slower or faster than these.
        let speed = settle(base: base.speed, mine: mine.speed, theirs: theirs.speed.map { min(3.5, max(0.5, $0)) }), sound = settle(base: base.sound, mine: mine.sound, theirs: theirs.sound)
        return (Listening(speed: speed.value, sound: sound.value), speed.send || sound.send)
    }

    /// Why a round did not finish, in words for the listener.
    public static func trouble(mac: Bool, problem: StepTrouble, at address: URL? = nil) -> String {
        let address = address.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }.flatMap(Connecting.plain)
        guard mac else { return problem == .refused ? "The server has signed Gleeman out. Add it again\(address.map { " as \($0.absoluteString)" } ?? ""): nothing here is lost." : "The server cannot be reached just now. Check that it is running, and that this iPhone is on a network that reaches it." }
        switch problem {
        case .refused: return "VoxCarrel no longer knows this iPhone. Add it there again, then connect with the new code. Do not disconnect first: books that are not on this iPhone would lose their marks."
        case .notServing: return "VoxCarrel on your Mac is not serving players just now."
        case .noLibrary: return "No library is open in VoxCarrel on your Mac."
        case .unreachable: return "Your Mac cannot be reached just now. Check that it is awake and that VoxCarrel is open."
        }
    }

    /// One value kept on both sides. `base` is what both had when last in step.
    /// What I changed wins and is sent; what only they changed is taken.
    public static func settle<Value: Equatable & Sendable>(base: Value?, mine: Value?, theirs: Value?) -> Settled<Value> {
        mine != base ? Settled(value: mine, send: mine != theirs) : Settled(value: theirs, send: false)
    }

    /// "Finished" only ever travels as yes. `base` is what this book was here at the last round, `heard` what the
    /// server said then. Finishing here is said once, though a server that goes by the place may go on saying no.
    /// Finishing elsewhere is taken when it is news, so a book unmarked here is not marked again by old news.
    public static func finished(mine: Bool, base: Bool?, theirs: Bool?, heard: Bool?) -> Finishing {
        Finishing(take: !mine && theirs == true && base != true && heard != true, send: mine && base != true)
    }

    /// My marks as they should now be, given what the Mac holds: only the ones that change.
    /// The book's own words replace heard ones, never words the listener corrected.
    /// A note changed on the Mac since it was last sent comes back, unless it was changed here too.
    public static func merge(_ mine: [Mark], with theirs: [RemoteMark], sentNotes: [UUID: String], words: Bool = true, now: Date) -> [Mark] {
        mine.compactMap { mark in
            guard let other = theirs.first(where: { $0.id == mark.id }) else { return nil }
            var next = mark
            if words, other.fromBook, mark.textFrom != .edited, !other.text.isEmpty, other.text != mark.text {
                next.text = other.text
                next.textFrom = .book
            }
            // A note that was never sent has nothing on the Mac to lose to.
            if let sent = sentNotes[mark.id], let note = settle(base: sent, mine: mark.note, theirs: other.note).value { next.note = note }
            guard next != mark else { return nil }
            // The listener wrote the note. The book's own words are nobody's change, or they would win over a real one on another device.
            if next.note != mark.note { next.changed = now }
            return next
        }
    }

    /// The marks in what the Mac answers.
    public static func marks(inAnswer data: Data) throws -> [RemoteMark] {
        guard let said = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let marks = said["marks"] as? [[String: Any]] else { throw ShelfError.notUnderstood }
        return marks.compactMap { one in
            guard let id = (one["id"] as? String).flatMap(UUID.init(uuidString:)) else { return nil }
            return RemoteMark(id: id, text: one["text"] as? String ?? "", fromBook: one["fromBook"] as? Bool == true, note: one["note"] as? String ?? "")
        }
    }

    /// A book's marks, said the way the Mac takes them: as in the file Gleeman makes of its marks.
    public static func body(marks: [Mark]) throws -> Data {
        let dates = ISO8601DateFormatter()
        return try JSONSerialization.data(withJSONObject: ["marks": marks.map { mark in
            ["id": mark.id.uuidString, "start": mark.start, "end": mark.end, "pressed": mark.pressed, "text": mark.text, "note": mark.note,
             "made": dates.string(from: mark.made), "changed": dates.string(from: mark.changed)] as [String: Any]
        }], options: [.sortedKeys])
    }

    /// What a mark is called as an Audiobookshelf bookmark, which has only a title: the note, else the words.
    public static func bookmarkTitle(_ mark: Mark) -> String {
        let note = mark.note.trimmingCharacters(in: .whitespacesAndNewlines), text = mark.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = note.isEmpty ? text : note
        return title.isEmpty ? "Mark" : String(title.prefix(200))
    }
}

/// A place that has not reached the other side yet.
public struct WaitingPlace: Codable, Equatable, Sendable {
    public var book: UUID
    public var seconds: Double
    public var finished: Bool
    public var at: Date
    public init(book: UUID, seconds: Double, finished: Bool, at: Date) {
        self.book = book
        self.seconds = seconds
        self.finished = finished
        self.at = at
    }
}

/// Places waiting for the Mac or the server to be reachable: the latest of each book, kept on disk.
public actor WaitingStore {
    private let file: URL
    private var waiting: [UUID: WaitingPlace]
    /// The file was there but could not be read: it is not written over until it can be, and then what it held is kept too.
    private var unreadable: Bool

    public init(folder: URL) {
        file = folder.appending(path: "waiting.json")
        switch SavedFile.read([UUID: WaitingPlace].self, from: file) {
        case .kept(let kept): waiting = kept; unreadable = false
        case .missing: waiting = [:]; unreadable = false
        case .unreadable: waiting = [:]; unreadable = true
        }
    }
    public func places() -> [WaitingPlace] { waiting.values.sorted { $0.at < $1.at } }
    public func wait(_ place: WaitingPlace) throws {
        waiting[place.book] = place
        try save()
    }
    /// Notes that the place said at this moment has arrived. A later one still waits.
    public func sent(_ book: UUID, at: Date) throws {
        guard let kept = waiting[book], kept.at <= at else { return }
        waiting[book] = nil
        try save()
    }
    public func forget(_ book: UUID) throws {
        waiting[book] = nil
        try save()
    }
    private func save() throws {
        if unreadable {
            switch SavedFile.read([UUID: WaitingPlace].self, from: file) {
            case .kept(let kept): waiting = kept.merging(waiting) { $0.at > $1.at ? $0 : $1 }; unreadable = false
            case .missing: unreadable = false
            case .unreadable: throw SavedFileUnreadable(file)
            }
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(waiting).write(to: file, options: .atomic)
    }
}
