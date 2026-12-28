import Foundation
import os

/// A name a map made elsewhere gives someone, once the book has told it. Never kept in the story's file.
public struct MadeName: Equatable, Sendable {
    /// The spelling it is found by, and how it is written.
    var spelling: String
    var name: String
    /// A name, or only a description: "The stranger".
    var proper: Bool
    /// When the book told it.
    var from: Double
    /// For a description: when the book gave them a name.
    var until: Double?
}

/// A link a map made elsewhere gives two, each by a spelling.
struct MadeTie: Equatable, Sendable {
    var a: String
    var b: String
    /// What `a` is to `b`, before b's name.
    var word: String?
    var back: String?
    var kind: CastTieKind?

    /// What it is known by when the listener takes it away.
    var key: String { word ?? kind?.rawValue ?? "" }

    /// Read from the side of `a`, or of `b`. `turned`: only a's side is known, so it goes before b's own name.
    func read(fromA: Bool) -> (label: String, kind: CastTieKind?, turned: Bool)? {
        if fromA { return (word ?? kind?.label).map { ($0, kind, false) } }
        if let label = back ?? kind?.other.label { return (label, kind?.other, false) }
        return word.map { ($0, nil, true) }
    }
}

/// The only way to a book's story for anything that shows it: what may be known at a place, from what was heard.
/// With a map from the Mac or one someone sent for this very recording, that map as far as it was heard; else the phone's own story.
/// Nothing else reads such a map, which can know the whole book.
public struct MapDoor: Sendable {
    /// The Mac's map, beside the listener's edits.
    static let fileName = "made.bookmap"
    /// Parts passed over, this long or shorter together, count as heard for what the book told in them: a press of skip, not a jump.
    /// Once that much is passed over, no more counts until as much was listened to in one go.
    static let skip = 60.0

    var book: Book
    public var id: UUID { book.id }
    /// Where the book's story, words and audio are, and the file of the listener's edits.
    public let folder: URL
    public let map: URL

    public init(_ book: Book, folder: URL, map: URL) {
        self.book = book
        self.folder = folder
        self.map = map
    }

    public init(_ book: Book, in library: Library) { self.init(book, folder: library.home(for: book.id), map: library.map(for: book.id)) }

    /// There is a map made elsewhere for this recording.
    public var isMade: Bool { made != nil }
    /// And it is one someone sent, not the Mac's.
    public var isSent: Bool { made?.sent == true }

    /// Whether people show by themselves: always in a map made for the book, else the phone's own rule. Nil with neither.
    public var kind: CastShown? { isMade ? .on : Story.kind(at: folder.appending(path: Story.fileName)) }

    /// The story as far as it was heard. Nil when there is none.
    public func story(listened: Listened, place: Double, words: [TimedWord]?) -> Story? {
        let own = Story.read(folder.appending(path: Story.fileName))
        guard isMade, let made = whole(own, heard: Heard(stretches: listened.upTo(place), place: place), listened: listened, words: words, finding: book.showCast ?? (own?.kind == .on)) else {
            return own?.asHeard(listened, place: place, words: words)
        }
        return made.story(listened: listened, place: place, end: isDone(at: place), own: own)
    }

    /// The book is finished and the listener at its end: there is nothing left to give away.
    func isDone(at place: Double) -> Bool {
        book.finished && BookPageButton(away: false, queued: false, arrived: nil, finished: true, seconds: place, duration: book.duration, playing: false) == .again
    }

    /// The map made elsewhere, gone on with by the phone's own story where it was made from less of the book than was heard.
    /// With none, the phone's own as such a map. Nil with neither.
    func whole(_ own: Story?, heard: Heard, listened: Listened, words: [TimedWord]?, finding: Bool, sure: Bool = false) -> MadeMap? {
        let made = made?.map
        guard let own, let read = made == nil ? -1 : made?.read, read + 1 < heard.place else { return made }
        return (made ?? MadeMap()).extended(by: own.asHeard(listened, place: heard.place, words: words), after: read, heard: heard, finding: finding, sure: sure)
    }

    // MARK: The file

    private struct Recent { var path: String, size: Int, changed: Date, made: MadeMap? }
    /// The last few read, the newest last.
    private static let last = OSAllocatedUnfairLock<[Recent]>(initialState: [])

    /// The map made elsewhere that was made from more of the book: the Mac's, or of as much, or one someone sent.
    private var made: (map: MadeMap, sent: Bool)? {
        let mac = read(Self.fileName)
        var theirs = read(Self.sentName).flatMap { $0.things.isEmpty ? nil : $0 }
        // One sent that does not say how much of the book it was made from never stands for all of it.
        if theirs?.read == nil { theirs?.read = 0 }
        guard let theirs, (theirs.read ?? .infinity) > mac.map({ $0.read ?? .infinity }) ?? -1 else { return mac.map { ($0, false) } }
        return (theirs, true)
    }

    /// One of the two, when it is one this app understands and its times belong to this recording.
    private func read(_ name: String) -> MadeMap? {
        let url = map.deletingLastPathComponent().appending(path: name)
        guard let about = try? FileManager.default.attributesOfItem(atPath: url.path), let size = (about[.size] as? NSNumber)?.intValue,
              let changed = about[.modificationDate] as? Date else { return nil }
        let found: MadeMap?
        if let there = Self.last.withLock({ $0.last { $0.path == url.path } }), there.size == size, there.changed == changed {
            found = there.made
        } else {
            guard let data = try? Data(contentsOf: url) else { return nil }
            found = try? JSONDecoder().decode(MadeMap.self, from: data)
            let recent = Recent(path: url.path, size: size, changed: changed, made: found)
            Self.last.withLock { $0 = ($0.filter { $0.path != recent.path } + [recent]).suffix(2) }
        }
        guard let found, !found.files.isEmpty, found.files == prints else { return nil }
        return found
    }

    /// Lets go of the map held.
    public static func forget() {
        last.withLock { $0 = [] }
        lastSenders.withLock { $0 = nil }
    }

    /// Reads which recordings the books of the phone's own are that came from a server, while their files are here: so those files are
    /// known again after the phone was restored from a backup, which leaves them out.
    @concurrent public static func knowKept(in library: Library) async {
        for book in await library.books() where book.link == nil && book.files.contains(where: { standsIn($0.fingerprint) }) && library.hasAudio(book) { MapDoor(book, in: library).know() }
    }

    static func standsIn(_ print: String) -> Bool { print.hasPrefix("link:") || print.hasPrefix("shelf:") }

    private struct Read: Codable { var names: [String], prints: [String], stamps: [String]? }

    /// The size and date of each of the recording's files. Nil when one is not here.
    private var stamps: [String]? {
        var out: [String] = []
        for file in book.files where !file.name.isEmpty {
            guard let about = try? FileManager.default.attributesOfItem(atPath: folder.appending(path: file.name).path),
                  let changed = about[.modificationDate] as? Date else { return nil }
            out.append("\((about[.size] as? NSNumber)?.int64Value ?? 0) \(changed.timeIntervalSince1970)")
        }
        return out.count == book.files.count ? out : nil
    }

    /// The fingerprints of the recording's files. A book from a folder or a server only has stand-ins for them, so its files are read
    /// the first time they are here, and what they said is kept until other files take their place.
    var prints: [String] {
        let known = book.files.map(\.fingerprint)
        guard known.contains(where: Self.standsIn) else { return known }
        let kept = map.deletingLastPathComponent().appending(path: "recording.json"), names = book.files.map { "\($0.name) \(Int($0.duration))" }, stamps = stamps
        if let data = try? Data(contentsOf: kept), let read = try? JSONDecoder().decode(Read.self, from: data), read.names == names,
           stamps == nil || stamps == read.stamps { return read.prints }
        guard !book.files.contains(where: { $0.name.isEmpty }), let prints = try? book.files.map({ try fingerprint(of: folder.appending(path: $0.name)) }) else { return known }
        // A book with nothing on its map has no folder there yet.
        try? FileManager.default.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(Read(names: names, prints: prints, stamps: stamps)).write(to: kept, options: .atomic)
        return prints
    }
}

extension MadeMap {
    /// What the book has told by `place`, of what was listened to. `end`: the book is finished and nothing is left to give away.
    /// `own` is the phone's story, for its scenes and its music.
    func story(listened: Listened, place: Double, end: Bool, own: Story?) -> Story {
        let heard = Heard(stretches: listened.upTo(place), place: place)
        let near = heard.near
        func told(_ t: Told) -> Bool { end || (t.places?.allSatisfy(near.has) ?? false) }

        // Each thing with the names told of it. One spelling is one thing's: the first that had it.
        let shown: [(kind: MapKind, names: [Name])] = things.map { t in
            guard let kind = MapKind(rawValue: t.kind), kind != .idea else { return (.person, []) }
            return (kind, t.names.filter { told($0.told) })
        }
        var owner: [String: Int] = [:], twice = Set<String>()
        for (i, t) in things.enumerated() { for n in t.names { if let other = owner[n.name], other != i { twice.insert(n.name) } else { owner[n.name] = i } } }
        var holder: [String: Int] = [:]
        for (_, i, name) in shown.enumerated().flatMap({ i, t in t.names.map { ($0.told.from ?? .infinity, i, $0.name) } }).sorted(by: { ($0.0, $0.1) < ($1.0, $1.1) }) where holder[name] == nil { holder[name] = i }
        let mine = shown.indices.map { i in shown[i].names.filter { holder[$0.name] == i } }
        func thing(_ name: String) -> Int? { twice.contains(name) ? nil : owner[name].flatMap { mine[$0].isEmpty ? nil : $0 } }

        // Those told to be one, joined in the order the book tells it, and when each of them was given a name.
        var root = Array(things.indices), parts = things.indices.map { [$0] }, named = [Double?](repeating: nil, count: things.count)
        var events: [(at: Double, names: Int?, join: (Int, Int)?)] = []
        for i in mine.indices { if let at = mine[i].filter(\.proper).map({ $0.told.from ?? 0 }).min() { events.append((at, i, nil)) } }
        for s in same where told(s.told) { if let a = thing(s.a), let b = thing(s.b), a != b, let at = Optional(s.told.from ?? 0) { events.append((at, nil, (a, b))) } }
        for event in events.sorted(by: { ($0.at, $0.join == nil ? 0 : 1) < ($1.at, $1.join == nil ? 0 : 1) }) {
            let here: Int
            var known = event.names != nil
            if let (a, b) = event.join {
                let x = root[a], y = root[b]
                // Together no more names than one thing may have.
                guard x != y, (parts[x] + parts[y]).reduce(0, { $0 + mine[$1].count }) <= Self.mostNames else { continue }
                known = parts[x].contains { named[$0] != nil } || parts[y].contains { named[$0] != nil }
                for p in parts[y] { root[p] = x }
                parts[x] += parts[y]
                parts[y] = []
                here = x
            } else {
                here = root[event.names!]
            }
            if known { for p in parts[here] where named[p] == nil { named[p] = event.at } }
        }

        // What the two of a link are called does not matter, only that both are there.
        var people: [Person] = []
        for group in parts where group.contains(where: { !mine[$0].isEmpty }) {
            let names = group.flatMap { i in mine[i].map { (thing: i, name: $0) } }
            // The kind it was first known as.
            let first = names.min { ($0.name.told.from ?? .infinity, $0.thing) < ($1.name.told.from ?? .infinity, $1.thing) }!
            let said = names.flatMap { n in n.name.said.filter(heard.has).map { ($0, n.name.name) } }.sorted { $0 < $1 }
            let times = said.reduce(into: [String: Int]()) { $0[$1.1, default: 0] += 1 }
            let counts = Dictionary(names.map { n in (n.name.name, max(1, times[n.name.name] ?? 0)) }, uniquingKeysWith: +)
            var p = Person(id: 0, name: "", spellings: counts, mentions: said.map(\.0), narrator: false, narrated: [], mentionSpellings: said.map(\.1))
            p.madeNames = names.map { n in
                let from = n.name.told.from ?? 0, until = n.name.proper ? nil : named[n.thing].flatMap { $0 > from ? $0 : nil }
                return MadeName(spelling: n.name.name, name: n.name.name, proper: n.name.proper, from: from, until: until)
            }
            p.kind = shown[first.thing].kind
            p.madeKind = p.kind
            p.name = heardName(p, [])
            people.append(p)
        }
        people = people.sorted { (-$0.mentions.count, $0.mentions.first ?? .infinity, $0.name) < (-$1.mentions.count, $1.mentions.first ?? .infinity, $1.name) }
        for i in people.indices { people[i].id = i + 1 }

        var scenes = scenes(with: own, before: place)
        scenes = Story.peopled(scenes, by: people)
        var out = Story(people: people, scenes: scenes, links: Story.links(scenes), kind: .on, madeFrom: own?.madeFrom ?? 0, music: own?.music ?? false, musicMeasured: own?.musicMeasured ?? false)
        out.isMade = true
        // Of two links told of the same two, the newer.
        out.madeTies = links.filter { told($0.told) && ($0.word ?? $0.kind?.rawValue) != nil }.sorted { ($0.told.from ?? 0) < ($1.told.from ?? 0) }.compactMap { l in
            guard let a = thing(l.a), let b = thing(l.b), root[a] != root[b], let x = mine[a].first?.name, let y = mine[b].first?.name else { return nil }
            return MadeTie(a: x, b: y, word: l.word, back: l.back, kind: l.kind)
        }
        return out
    }
}

extension Story {
    /// The map's link between each two of these people, by where they are in the list, the lower first, and whether the link is told
    /// from the side of that first one. Of two links, the newer.
    func madeTies(among people: [Person]) -> [[Int]: (tie: MadeTie, fromFirst: Bool)] {
        guard !madeTies.isEmpty else { return [:] }
        var holders: [String: Set<Int>] = [:]
        for (i, p) in people.enumerated() {
            for s in p.spellings.keys { holders[s, default: []].insert(i) }
            // Found by a spelling of the listener's own, it is still the one the map means.
            for n in p.madeNames where n.name != n.spelling && p.spellings[n.spelling] != nil { holders[n.name, default: []].insert(i) }
        }
        var out: [[Int]: (tie: MadeTie, fromFirst: Bool)] = [:]
        var room = Story.mostPairs
        for t in madeTies {
            for a in holders[t.a] ?? [] {
                for b in holders[t.b] ?? [] where a != b {
                    guard room > 0 else { return out }
                    room -= 1
                    out[[min(a, b), max(a, b)]] = (t, a < b)
                }
            }
        }
        return out
    }
}

extension Person {
    /// The name of a map made elsewhere to show for these spellings: a proper name by the book's own rule, else the description said most.
    /// Nil where the map gives them none.
    func madeName(_ said: [String: Int]) -> String? {
        let mine = madeNames.filter { spellings[$0.spelling] != nil && (nameFrom?.contains($0.spelling) ?? true) }
        func most(_ some: [MadeName]) -> MadeName? { some.min { (-said[$0.spelling, default: 0], $0.from, $0.spelling) < (-said[$1.spelling, default: 0], $1.from, $1.spelling) } }
        let proper = mine.filter(\.proper)
        guard let best = most(proper.isEmpty ? mine : proper) else { return nil }
        if kind == .person, !proper.isEmpty { return displayName(Dictionary(proper.map { ($0.name, max(1, said[$0.spelling, default: 0])) }, uniquingKeysWith: +)) }
        return best.name.prefix(1).uppercased() + best.name.dropFirst()
    }

    /// What they were called before the book gave them a name, and when it did. Not under a name the listener typed.
    func earlier(_ said: [String: Int]) -> CastEarlier? {
        guard !typedName, madeNames.contains(where: { $0.proper && spellings[$0.spelling] != nil }) else { return nil }
        let old = madeNames.filter { $0.until != nil && spellings[$0.spelling] != nil }.min { (-said[$0.spelling, default: 0], $0.from) < (-said[$1.spelling, default: 0], $1.from) }
        return old.flatMap { o in o.until.map { CastEarlier(name: o.name.prefix(1).uppercased() + o.name.dropFirst(), until: $0) } }
    }
}

/// What someone was called until the book gave them a name.
public struct CastEarlier: Equatable, Sendable {
    public var name: String
    public var until: Double
}
