import Foundation

/// The listener's changes to a book's cast: names, people joined, and people taken apart. Kept beside the book's story as
/// `cast-edits.json`. People are made again from scratch whenever the story is, with new ids, so every edit is keyed by
/// spelling, which a rebuild keeps.
public struct CastEdits: Codable, Equatable, Sendable {
    public static let fileName = "cast-edits.json"

    /// A spelling, and the name shown for whoever has it.
    public var names: [String: String]
    /// Spellings joined: every person holding any of them becomes one. The person holding the first is the one picked, and
    /// keeps its name and id.
    public var merged: [[String]]
    /// Spellings taken out of whoever holds them into a person of their own, after the merges.
    public var split: [[String]]

    public init(names: [String: String] = [:], merged: [[String]] = [], split: [[String]] = []) {
        self.names = names
        self.merged = merged
        self.split = split
    }

    /// The people with the edits made: merges first, then splits, then names. In rank order, as the story has them.
    public func apply(to people: [Person]) -> [Person] {
        var out = people
        var nextID = (people.map(\.id).max() ?? 0) + 1
        for group in merged {
            let spellings = Set(group)
            let holders = out.indices.filter { !spellings.isDisjoint(with: out[$0].spellings.keys) }
            guard holders.count >= 2,
                  let target = group.lazy.compactMap({ s in holders.first { out[$0].spellings[s] != nil } }).first else { continue }
            var joined = out[target]
            for i in holders where i != target { joined = join(joined, out[i]) }
            out[target] = joined
            out = out.indices.filter { !holders.contains($0) || $0 == target }.map { out[$0] }
        }
        for group in split {
            let spellings = Set(group)
            let holders = out.indices.filter { !spellings.isDisjoint(with: out[$0].spellings.keys) }
            // Already a person of their own.
            if holders.count == 1, Set(out[holders[0]].spellings.keys).isSubset(of: spellings) { continue }
            guard !holders.isEmpty else { continue }
            var taken: Person?, whole: Int?, gone: Set<Int> = []
            for i in holders {
                let (part, rest) = take(spellings, from: out[i])
                taken = taken.map { join($0, part) } ?? part
                if let rest {
                    out[i] = rest
                } else {
                    gone.insert(i)
                    whole = whole ?? out[i].id
                }
            }
            guard var person = taken else { continue }
            if let whole {
                person.id = whole
            } else {
                person.id = nextID
                nextID += 1
            }
            person.name = displayName(person.spellings)
            out = out.indices.filter { !gone.contains($0) }.map { out[$0] }
            out.append(person)
        }
        for i in out.indices {
            if let name = Self.ordered(out[i]).lazy.compactMap({ names[$0] }).first { out[i].name = name }
        }
        return out.enumerated().sorted { a, b in
            let ra = Self.rank(a.element), rb = Self.rank(b.element)
            return ra != rb ? ra > rb : a.offset < b.offset
        }.map(\.element)
    }

    /// A person's spellings, most said first, then alphabetically.
    static func ordered(_ p: Person) -> [String] {
        p.spellings.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
    }

    /// As the story ranks people: mentions, with a narrator's lines at a quarter.
    static func rank(_ p: Person) -> Double { Double(p.mentions.count) + Double(p.narrated.count) / 4 }

    /// The spelling of each mention, or "" for each where the story file did not keep them.
    static func said(_ p: Person) -> [String] {
        p.mentionSpellings.count == p.mentions.count ? p.mentionSpellings : Array(repeating: "", count: p.mentions.count)
    }

    /// `b` joined into `a`, which keeps its id and name.
    func join(_ a: Person, _ b: Person) -> Person {
        var out = a
        out.spellings.merge(b.spellings, uniquingKeysWith: +)
        let both = (Array(zip(a.mentions, Self.said(a))) + Array(zip(b.mentions, Self.said(b)))).sorted { ($0.0, $0.1) < ($1.0, $1.1) }
        out.mentions = both.map(\.0)
        out.mentionSpellings = both.map(\.1)
        out.narrator = a.narrator || b.narrator
        out.narrated = (a.narrated + b.narrated).sorted()
        return out
    }

    /// The part of `p` said in these spellings, and what is left of `p`, nil when nothing is. Mentions go with their spelling;
    /// mentions whose spelling the story did not keep stay with `p`.
    func take(_ spellings: Set<String>, from p: Person) -> (part: Person, rest: Person?) {
        let said = Self.said(p)
        var part = Person(id: p.id, name: p.name, spellings: p.spellings.filter { spellings.contains($0.key) }, mentions: [], narrator: false, narrated: [])
        var rest = p
        rest.spellings = p.spellings.filter { !spellings.contains($0.key) }
        rest.mentions = []
        rest.mentionSpellings = []
        for (t, s) in zip(p.mentions, said) {
            if spellings.contains(s) {
                part.mentions.append(t)
                part.mentionSpellings.append(s)
            } else {
                rest.mentions.append(t)
                rest.mentionSpellings.append(s)
            }
        }
        if rest.spellings.isEmpty {
            // All of it moves, narrator and all.
            part.narrator = p.narrator
            part.narrated = p.narrated
            part.mentions = p.mentions
            part.mentionSpellings = said
            return (part, nil)
        }
        // A name that was one of the spellings taken goes with them.
        if spellings.contains(p.name) { rest.name = displayName(rest.spellings, narrator: rest.narrator) }
        return (part, rest)
    }

    // MARK: Edits from the screen

    /// Calls `who` by this name from now on. An empty name goes back to the book's own.
    public mutating func rename(_ who: Person, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        for s in who.spellings.keys { names[s] = nil }
        guard !name.isEmpty, let lead = Self.ordered(who).first else { return }
        names[lead] = name
    }

    /// Joins `who` into `into`, who keeps the name. `people` are the story's people, before any edits. Merging a person that
    /// was split off back into where it came from undoes the split.
    public mutating func merge(_ who: Person, into: Person, people: [Person]) {
        let mine = Set(who.spellings.keys), all = mine.union(into.spellings.keys)
        guard let lead = Self.ordered(into).first, !mine.isEmpty else { return }
        var base = self
        base.split = base.split.map { $0.filter { !all.contains($0) } }.filter { !$0.isEmpty }
        for s in mine { base.names[s] = nil }
        let group = Self.ordered(into) + Self.ordered(who)
        var joined = base
        joined.merged.append(group)
        var own = base
        own.split.append(group)
        func exact(_ e: CastEdits) -> Bool {
            e.apply(to: people).first { $0.spellings[lead] != nil }.map { Set($0.spellings.keys) == all } ?? false
        }
        var chosen = [base, joined].first(where: exact) ?? own
        if let made = chosen.apply(to: people).first(where: { $0.spellings[lead] != nil }), made.name != into.name {
            chosen.names[lead] = into.name
        }
        self = chosen
    }

    /// Takes these spellings out of `from` into a person of their own, called `named`. `people` are the story's people,
    /// before any edits. Splitting off a person that was merged in undoes the merge.
    public mutating func split(_ spellings: [String], from: Person, named: String, people: [Person]) {
        let moving = Set(spellings).intersection(from.spellings.keys)
        let staying = Set(from.spellings.keys).subtracting(moving)
        guard !moving.isEmpty, !staying.isEmpty else { return }
        let group = Self.ordered(from).filter(moving.contains), lead = group[0]
        let restLead = Self.ordered(from).first { !moving.contains($0) }!
        var base = self
        base.split = base.split.map { $0.filter { !moving.contains($0) } }.filter { !$0.isEmpty }
        for s in moving { base.names[s] = nil }
        var unmerged = base
        unmerged.merged = unmerged.merged.map { $0.filter { !moving.contains($0) } }.filter { $0.count >= 2 }
        var own = base
        own.split.append(group)
        func exact(_ e: CastEdits) -> Bool {
            let made = e.apply(to: people)
            let part = made.first { $0.spellings[lead] != nil }, rest = made.first { $0.spellings[restLead] != nil }
            return part.map { Set($0.spellings.keys) == moving } == true && rest.map { Set($0.spellings.keys) == staying } == true
        }
        var chosen = [unmerged, base].first(where: exact) ?? own
        let made = chosen.apply(to: people)
        let name = named.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, let part = made.first(where: { $0.spellings[lead] != nil }), part.name != name { chosen.names[lead] = name }
        // The rest keeps its name, unless that name was one of the spellings taken.
        if !moving.contains(from.name), let rest = made.first(where: { $0.spellings[restLead] != nil }), rest.name != from.name {
            chosen.names[restLead] = from.name
        }
        self = chosen
    }

    // MARK: The file

    /// The edits kept for a book, or none.
    public static func read(_ url: URL) -> CastEdits {
        guard let data = try? Data(contentsOf: url), let edits = try? JSONDecoder().decode(CastEdits.self, from: data) else { return CastEdits() }
        return edits
    }

    public func write(to url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

extension Story {
    /// The story with the listener's cast edits made: its people edited, and each scene's people and the links made again
    /// from the edited people's mentions.
    public func applying(_ edits: CastEdits) -> Story {
        guard edits != CastEdits() else { return self }
        var out = self
        out.people = edits.apply(to: people)
        out.scenes = scenes.map { scene in
            var s = scene
            s.people = Story.named(out.people, from: scene.start, to: scene.end)
            return s
        }
        out.links = Story.links(out.scenes)
        return out
    }
}

/// Whether a book shows Cast: shown, still reading the book (before the book rule has decided, or before there is a story),
/// or hidden.
public enum CastState: Sendable { case shown, reading, hidden }

/// The book's Show Cast switch first, then the book rule. `kind` is nil before the book has a story.
public func castState(showCast: Bool?, kind: CastShown?) -> CastState {
    if showCast == false { return .hidden }
    guard let kind else { return .reading }
    if showCast == true { return .shown }
    switch kind {
    case .on: return .shown
    case .off: return .hidden
    case .undecided: return .reading
    }
}

/// Whether names show on the comeback card and in Where Was I?: the book's Show Cast switch, or else the book rule.
public func castOn(showCast: Bool?, kind: CastShown?) -> Bool {
    showCast ?? (kind == .on)
}

/// One person in Cast: how often they were named in what was heard, first and last (book seconds), and the names of the
/// people they shared two or more heard scenes with, with how many, most first.
public typealias CastMember = (person: Person, count: Int, first: Double, last: Double, often: [(String, Int)])

/// Who's who so far: the people named in what was listened to before the place, with the edits made, most named first, then
/// first heard first.
public func castSoFar(_ story: Story, listened: Listened, place: Double, edits: CastEdits) -> [CastMember] {
    let edited = story.applying(edits)
    let heard = Heard(stretches: listened.upTo(place), place: place)
    let people = edited.people
    let mentions = people.map { $0.mentions.filter(heard.has) }
    var shared = [[Int: Int]](repeating: [:], count: people.count)
    for scene in edited.scenes {
        let end = min(scene.end, place)
        let inIt = people.indices.filter { i in mentions[i].contains { $0 >= scene.start - 0.001 && $0 <= end + 0.001 } }
        for a in inIt { for b in inIt where b != a { shared[a][b, default: 0] += 1 } }
    }
    return people.indices.compactMap { i -> (Int, CastMember)? in
        guard let first = mentions[i].min(), let last = mentions[i].max() else { return nil }
        let often = shared[i].filter { $0.value >= 2 }.map { (people[$0.key].name, $0.value) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
        return (i, (people[i], mentions[i].count, first, last, often))
    }
    .sorted { a, b in
        a.1.count != b.1.count ? a.1.count > b.1.count : a.1.first != b.1.first ? a.1.first < b.1.first : a.0 < b.0
    }
    .map(\.1)
}

/// The lines a person was named in, as heard before the place, newest first: each line's text, and its range to play,
/// from its start to its end. A line named in more than once is given once.
public func castPassages(_ person: Person, words: [TimedWord], listened: Listened, place: Double) -> [(at: Double, text: String, range: ClosedRange<Double>)] {
    castPassages(person, lines: heardLines(words, listened: listened, place: place), listened: listened, place: place)
}

/// The words heard before the place, as lines, none across a gap in the listening: what `castPassages` looks in.
public func heardLines(_ words: [TimedWord], listened: Listened, place: Double) -> [StoryNames.Line] {
    Heard(stretches: listened.upTo(place), place: place).lines(words)
}

/// As `castPassages(_:words:listened:place:)`, from lines made once by `heardLines`.
public func castPassages(_ person: Person, lines: [StoryNames.Line], listened: Listened, place: Double) -> [(at: Double, text: String, range: ClosedRange<Double>)] {
    let heard = Heard(stretches: listened.upTo(place), place: place)
    var out: [(at: Double, text: String, range: ClosedRange<Double>)] = []
    for m in person.mentions.filter(heard.has).sorted(by: >) {
        guard let line = lines.last(where: { $0.start <= m + 0.001 }), m <= line.end + 0.001, out.last?.range.lowerBound != line.start else { continue }
        out.append((m, line.text, line.start...max(line.start, line.end)))
    }
    return out
}

/// Each spelling a person was named by in what was heard before the place: how often, and first and last (book seconds).
/// Most said first. Empty for a story file that did not keep the spelling of each mention.
public func heardSpellings(_ person: Person, listened: Listened, place: Double) -> [(spelling: String, count: Int, first: Double, last: Double)] {
    guard person.mentionSpellings.count == person.mentions.count else { return [] }
    let heard = Heard(stretches: listened.upTo(place), place: place)
    var found: [String: (count: Int, first: Double, last: Double)] = [:]
    for (t, s) in zip(person.mentions, person.mentionSpellings) where heard.has(t) {
        let was = found[s]
        found[s] = ((was?.count ?? 0) + 1, min(was?.first ?? t, t), max(was?.last ?? t, t))
    }
    return found.map { ($0.key, $0.value.count, $0.value.first, $0.value.last) }
        .sorted { $0.count != $1.count ? $0.count > $1.count : $0.first != $1.first ? $0.first < $1.first : $0.spelling < $1.spelling }
}

extension Story {
    private struct KindOnly: Decodable { var kind: CastShown }

    /// Only the book rule of the story kept at `url`, nil when there is none.
    public static func kind(at url: URL) -> CastShown? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONDecoder().decode(KindOnly.self, from: data))?.kind
    }
}
