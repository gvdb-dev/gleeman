import Foundation

/// Which book on another device is which book here. Two that fit are none: a place or a mark in the wrong book is worse than one that waits.
public struct CloudTwins: Equatable, Sendable {
    public struct Twin: Equatable, Sendable {
        /// Its record there, or several when the same files are there twice. The one played last comes first.
        public var records: [String]
    }

    /// At most one for each other device.
    public var found: [UUID: [Twin]] = [:]
    /// The book here for each record a mark can call its home. Only where the two run at the same time throughout.
    public var homes: [String: UUID] = [:]
    /// The titles of those here that more than one fits, for Settings.
    public var doubtful: [String] = []

    /// `mine` are this device's books as they are now. Among `theirs` can be records this device wrote for books it no longer has.
    @concurrent public static func find(_ mine: [CloudBook], among theirs: [CloudBook], device: String) async -> CloudTwins {
        var out = CloudTwins(), doubtful: Set<String> = []
        let here = mine.map(One.init), current = Set(mine.map(\.id)), index = Index(here)
        for book in mine { out.homes[book.id] = book.book }

        let others = theirs.filter { !current.contains($0.id) && $0.book != nil }
        let live = Dictionary(grouping: others.filter { $0.removed == nil && $0.device != device }, by: \.device)
        for (_, records) in live.sorted(by: { $0.key < $1.key }) {
            // The same files twice on one device are one book.
            var groups: [[String]: [CloudBook]] = [:]
            for record in records { groups[record.prints.isEmpty ? [record.id] : record.prints, default: []].append(record) }
            var there = groups.values.map { $0.sorted { ($0.saved, $0.id) > ($1.saved, $1.id) } }.sorted { $0[0].id < $1[0].id }
            var free = Set(here.indices), several: Set<Int> = []
            for level in Level.allCases {
                var fits: [Int: [Int]] = [:], claims: [Int: [Int]] = [:]
                for (number, group) in there.enumerated() {
                    for mine in index.near(One(group[0]), level) where free.contains(mine) {
                        fits[mine, default: []].append(number)
                        claims[number, default: []].append(mine)
                    }
                }
                var gone: Set<Int> = []
                for (mine, numbers) in fits {
                    guard numbers.count == 1, claims[numbers[0]]?.count == 1, let id = here[mine].record.book else {
                        several.insert(mine)
                        continue
                    }
                    out.found[id, default: []].append(Twin(records: there[numbers[0]].map(\.id)))
                    for record in there[numbers[0]] where takesMarks(here[mine].record, record) { out.homes[record.id] = id }
                    free.remove(mine)
                    gone.insert(numbers[0])
                }
                there = there.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
            }
            doubtful.formUnion(several.intersection(free).map { here[$0].record.title })
        }

        // Books that were removed since, there or here: no place comes from them, but marks made in them are still this book's.
        for record in others where record.removed != nil || record.device == device {
            let one = One(record)
            for level in Level.allCases {
                let fits = index.near(one, level).filter { takesMarks(here[$0].record, record) }
                if fits.count == 1 { out.homes[record.id] = here[fits[0]].record.book }
                if !fits.isEmpty { break }
            }
        }
        out.doubtful = doubtful.sorted()
        return out
    }

    /// Half a percent is ten minutes of a long book: near enough to go on listening, not for the words a mark holds.
    static func takesMarks(_ mine: CloudBook, _ other: CloudBook) -> Bool {
        !mine.prints.isEmpty && mine.prints == other.prints || sameClock(mine.duration, other.duration)
    }
    static func sameClock(_ one: Double, _ two: Double) -> Bool { one > 0 && two > 0 && abs(one - two) <= 3 }

    /// The surest first.
    private enum Level: CaseIterable { case prints, strict, loose }

    private struct One: Sendable {
        let record: CloudBook, key: String, strictNames: Set<String>, title: BookTitle, names: Set<String>
        init(_ record: CloudBook) {
            self.record = record
            key = Shelf.key(record.title)
            strictNames = Shelf.names(record.author)
            title = BookTitle(record.title)
            names = BookTitle.names(record.author)
        }
    }

    /// Laid out by title and files first, so a large library does not compare every book with every other.
    private struct Index: Sendable {
        private let all: [One], prints: [[String]: [Int]], keys: [String: [Int]], titles: [String: [Int]]
        init(_ all: [One]) {
            self.all = all
            prints = Dictionary(grouping: all.indices.filter { !all[$0].record.prints.isEmpty }) { all[$0].record.prints }
            keys = Dictionary(grouping: all.indices) { all[$0].key }
            var titles: [String: [Int]] = [:]
            for index in all.indices { for title in Set([all[index].title.whole, all[index].title.main]) { titles[title, default: []].append(index) } }
            self.titles = titles
        }

        func near(_ other: One, _ level: Level) -> [Int] {
            let length = other.record.duration
            switch level {
            case .prints: return other.record.prints.isEmpty ? [] : prints[other.record.prints] ?? []
            case .strict:
                guard length > 0, !other.key.isEmpty else { return [] }
                return (keys[other.key] ?? []).filter {
                    let mine = all[$0].record.duration
                    return mine > 0 && all[$0].strictNames == other.strictNames && abs(mine - length) <= max(5, mine * 0.005)
                }
            case .loose:
                guard length > 0 else { return [] }
                return Set((titles[other.title.whole] ?? []) + (titles[other.title.main] ?? [])).sorted().filter {
                    let mine = all[$0]
                    return mine.record.duration > 0 && abs(mine.record.duration - length) <= 10 && mine.title.fits(other.title)
                        && (mine.names.isEmpty || other.names.isEmpty || !mine.names.isDisjoint(with: other.names))
                }
            }
        }
    }
}
