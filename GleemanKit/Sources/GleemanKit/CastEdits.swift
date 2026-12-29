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
    /// Spellings that name whoever holds the first of them, when not all of that person's do: a person picked in a merge made
    /// as a split keeps being named from its own spellings.
    public var namedFrom: [[String]]
    /// Spellings of those taken out: not people.
    public var hidden: [[String]] = []
    /// Names kept while listening.
    public var kept: [CastKept] = []
    /// Names kept in another part of a book taken apart: looked for here too, with no place of their own.
    public var known: [String] = []
    /// Single lines put right.
    public var lines: [CastLineFix] = []
    /// A spelling, and the listener's note on whoever has it.
    public var notes: [String: String] = [:]
    /// Links the listener named.
    public var ties: [CastTie] = []
    /// What the listener said a spelling is, when not a person: a place or a thing.
    public var kinds: [String: MapKind] = [:]
    /// The listener's ideas, each with the moments given to it.
    public var ideas: [MapIdea] = []
    /// When each fix was made, by its key.
    public var when: [String: Date] = [:]
    /// What each join or split took the place of, by its key, so undoing it brings that back.
    var replaced: [String: CastReplaced] = [:]
    /// The record of each thing kept, by its id: what goes between two apps that both have this map.
    var ledger: [String: YoursLine] = [:]
    /// What a newer app kept on this map that this one does not know, carried along as it came.
    var foreign: [JSONValue] = []
    /// The ids of what the sender of a map wrote that the listener changed or took away: it never comes back, not from a newer map either.
    var refused: Set<String> = []
    /// Of this file. One from a newer app can hold more than this one knows, so it is put aside before it is written over.
    var version = 1
    /// With what the sender of a map wrote laid under it (`lay`): the ids of theirs here and in their file, which of them show, and what each
    /// said. None of it is kept.
    var sent: [String: String] = [:]
    var fromSender: Set<String> = []
    var laid: [String: [String: JSONValue]] = [:]
    /// How many entries of the file it was read from made no sense and were left out. Not kept.
    public var dropped = 0

    public init(names: [String: String] = [:], merged: [[String]] = [], split: [[String]] = [], namedFrom: [[String]] = []) {
        self.names = names
        self.merged = merged
        self.split = split
        self.namedFrom = namedFrom
    }

    private enum CodingKeys: String, CodingKey { case names, merged, split, namedFrom, hidden, kept, known, lines, notes, ties, kinds, ideas, when, replaced, ledger, foreign, refused, version }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var dropped = 0
        // Entry by entry, so one that makes no sense never hides the rest of the map.
        func list<T: Decodable>(_ key: CodingKeys) -> [T] {
            guard c.contains(key), (try? c.decodeNil(forKey: key)) != true else { return [] }
            guard let all = try? c.decode([Entry<T>].self, forKey: key) else { dropped += 1; return [] }
            dropped += all.count { $0.value == nil }
            return all.compactMap(\.value)
        }
        func named<T: Decodable>(_ key: CodingKeys) -> [String: T] {
            guard c.contains(key), (try? c.decodeNil(forKey: key)) != true else { return [:] }
            guard let all = try? c.decode([String: Entry<T>].self, forKey: key) else { dropped += 1; return [:] }
            dropped += all.values.count { $0.value == nil }
            return all.compactMapValues(\.value)
        }
        names = named(.names)
        merged = list(.merged)
        split = list(.split)
        namedFrom = list(.namedFrom)
        hidden = list(.hidden)
        kept = list(.kept)
        known = list(.known)
        lines = list(.lines)
        notes = named(.notes)
        ties = list(.ties)
        kinds = (named(.kinds) as [String: String]).mapValues { MapKind(rawValue: $0) ?? .thing }
        ideas = list(.ideas)
        when = named(.when)
        replaced = named(.replaced)
        ledger = named(.ledger)
        foreign = list(.foreign)
        refused = Set(list(.refused) as [String])
        if let made = try? c.decodeIfPresent(Int.self, forKey: .version), made > version { dropped += 1 }
        self.dropped = dropped
    }

    private struct Entry<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    /// The people with the edits made: names kept by hand join first, then merges, splits, single lines, those taken out, and names.
    /// In rank order, as the story has them. `uses` is where each name the story does not have is said (`uses(in:people:)`).
    public func apply(to people: [Person], uses: [String: [Double]] = [:]) -> [Person] {
        let people = adding(to: adopted(people), uses: uses)
        var out = people
        var nextID = (people.map(\.id).max() ?? 0) + 1
        for group in merged {
            let spellings = still(group, in: out)
            let holders = out.indices.filter { !spellings.isDisjoint(with: out[$0].spellings.keys) }
            guard holders.count >= 2,
                  let target = group.lazy.filter(spellings.contains).compactMap({ s in holders.first { out[$0].spellings[s] != nil } }).first else { continue }
            var joined = out[target]
            // The picked person's own spellings choose the name.
            joined.nameFrom = joined.nameFrom ?? Array(joined.spellings.keys)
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
            person.nameFrom = nil
            person.name = Self.bookName(person)
            out = out.indices.filter { !gone.contains($0) }.map { out[$0] }
            out.append(person)
        }
        // "Paris" kept as a place is one beside Paris Hale, who is mostly called something else.
        let own = Set(kept.map(\.spelling) + known)
        for i in out.indices {
            let total = out[i].spellings.values.reduce(0) { $0 &+ $1 }
            for s in Self.ordered(out[i]) where own.contains(s) {
                guard let kind = kinds[s], out[i].spellings.contains(where: { kinds[$0.key] != kind }), out[i].spellings[s]! * 2 < total else { continue }
                let (part, rest) = take([s], from: out[i])
                guard let rest else { continue }
                var place = part
                place.id = nextID
                nextID += 1
                place.nameFrom = nil
                place.name = Self.bookName(place)
                out[i] = rest
                out.append(place)
            }
        }
        for from in namedFrom {
            guard let first = from.first, let i = out.firstIndex(where: { $0.spellings[first] != nil }) else { continue }
            out[i].nameFrom = from.filter { out[i].spellings[$0] != nil }
        }
        out = finish(out)
        var names = names
        for (s, name) in self.names {
            guard let her = Self.hers(s, name), let found = [her, StoryPeople.dotted(her), name].first(where: { h in out.contains { $0.spellings[h] != nil && $0.spellings[s] == nil } }) else { continue }
            names[s] = nil
            if names[found] == nil { names[found] = name }
        }
        for i in out.indices {
            out[i].kind = kind(of: out[i])
            if let name = first(out[i], "name", { names[$0] != nil }).flatMap({ names[$0] }) {
                out[i].name = name
                out[i].typedName = true
            } else if let from = out[i].nameFrom.map(Set.init) {
                out[i].name = Self.bookName(out[i], from: from)
            }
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

    /// The spelling what is written about them is kept by: the one said most, or for a map made elsewhere the one they were first known
    /// by, so it stays with them when the listener goes back in the book.
    static func lead(_ p: Person) -> String? {
        p.madeNames.filter { p.spellings[$0.spelling] != nil }.min { ($0.from, $0.spelling) < ($1.from, $1.spelling) }?.spelling ?? ordered(p).first
    }

    /// With a place or a thing of a map made elsewhere found by the spelling the listener already keeps it by: "harbour" for "The harbour".
    func adopted(_ people: [Person]) -> [Person] {
        let people = titled(people)
        guard !kinds.isEmpty, people.contains(where: { $0.madeKind != nil }) else { return people }
        var out = people
        let have = Set(people.flatMap(\.spellings.keys))
        func bare(_ s: String) -> String { Self.withoutArticle(s).lowercased() }
        let mine = Dictionary(kinds.keys.filter { loosely($0) && !have.contains($0) }.sorted().map { (bare($0), $0) }, uniquingKeysWith: { a, _ in a })
        guard !mine.isEmpty else { return people }
        for i in out.indices where out[i].madeKind == .place || out[i].madeKind == .thing {
            guard let (old, new) = Self.ordered(out[i]).lazy.compactMap({ s in mine[bare(s)].map { (s, $0) } }).first else { continue }
            out[i].spellings[new] = out[i].spellings.removeValue(forKey: old)
            out[i].mentionSpellings = out[i].mentionSpellings.map { $0 == old ? new : $0 }
            for j in out[i].madeNames.indices where out[i].madeNames[j].spelling == old { out[i].madeNames[j].spelling = new }
        }
        return out
    }

    /// With "Mrs Bennet" of the story spelled as the listener kept her, "Mrs. Bennet", so she is not there twice.
    private func titled(_ people: [Person]) -> [Person] {
        let mine = Set((kept.map(\.spelling) + lines.compactMap(\.to) + known).filter { $0.contains(". ") || $0.hasPrefix("Mr ") })
        guard !mine.isEmpty else { return people }
        var out = people
        let have = Set(people.flatMap(\.spellings.keys))
        for name in mine.subtracting(have).sorted() {
            let old = Self.undotted(name)
            // His uses are kept as the surname alone.
            if let i = out.firstIndex(where: { $0.titled[old] != nil }) { out[i].spellings[name] = 0; continue }
            guard let i = out.firstIndex(where: { $0.spellings[old] != nil }) else { continue }
            out[i].spellings[name] = out[i].spellings.removeValue(forKey: old)
            // What is written about her by the story's spelling still finds her.
            if names[old] != nil || notes[old] != nil || kinds[old] != nil || ties.contains(where: { $0.a == old || $0.b == old }) { out[i].spellings[old] = 0 }
            out[i].mentionSpellings = out[i].mentionSpellings.map { $0 == old ? name : $0 }
        }
        return out
    }

    /// What the book calls someone, by all their spellings or some of them.
    static func bookName(_ p: Person, from: Set<String>? = nil) -> String {
        displayName(p.spellings.filter { from?.contains($0.key) ?? true }, narrator: p.narrator, titled: p.titled, of: p.spellings)
    }

    static func undotted(_ name: String) -> String { name.replacingOccurrences(of: ". ", with: " ") }

    /// The woman of the family a name typed for a surname alone is of: "Mrs Bennet" for "Mrs. Bennet", typed when all the family was "Bennet".
    static func hers(_ surname: String, _ typed: String) -> String? {
        let w = Spelling.words(undotted(typed))
        guard w.count >= 2, w[w.count - 1].caseInsensitiveCompare(surname) == .orderedSame, let call = Families.calls[w[0].capitalized], call != .man else { return nil }
        return "\(w[0].capitalized) \(surname)"
    }

    /// A join without the surname alone that one of them had when the join was made, where it has since been found to be someone else's.
    /// The first is the one picked, and a join of two is of both.
    private func still(_ group: [String], in people: [Person]) -> Set<String> {
        var out = Set(group)
        for s in group.dropFirst() where Spelling.words(s).count == 1 {
            guard let his = people.firstIndex(where: { $0.spellings[s] != nil && $0.titled.keys.contains { Spelling.words($0).last == s } }), out.isDisjoint(with: people[his].spellings.keys.filter { $0 != s }) else { continue }
            if people.indices.count(where: { $0 != his && !out.isDisjoint(with: people[$0].spellings.keys) }) >= 2 { out.remove(s) }
        }
        return out
    }

    /// These fixes for a story made in a new way, by the one they were made on. A join, or taking someone out, is of every spelling
    /// they had then, and some of those may be someone else's now: only what is still theirs, by the spelling they were said most by, stays.
    public func carried(from old: [Person], to new: [Person]) -> CastEdits {
        var had: [String: [Int]] = [:], now: [String: Set<Int>] = [:]
        for (i, p) in old.enumerated() { for s in p.spellings.keys { had[s, default: []].append(i) } }
        for (i, p) in new.enumerated() { for s in p.spellings.keys { now[s, default: []].insert(i) } }
        let said = new.enumerated().flatMap { i, p in p.mentions.map { (at: $0, who: i) } }.sorted { ($0.at, $0.who) < ($1.at, $1.who) }, times = said.map(\.at)
        /// Whose what was said of someone by these spellings is now, and how much of it. "Mrs Bennet" is timed at the "Mrs.", a little before.
        func whose(_ p: Person, by group: Set<String>) -> [Int: Int] {
            var votes: [Int: Int] = [:]
            for (t, s) in zip(p.mentions, Self.said(p)) where s.isEmpty || group.contains(s) {
                var k = Story.index(times, from: t - 1), best: Int?
                while k < times.count, times[k] < t + 0.6 {
                    if best.map({ abs(times[k] - t) < abs(times[$0] - t) }) ?? true { best = k }
                    k += 1
                }
                if let best { votes[said[best].who, default: 0] += 1 }
            }
            // No times to go by: by how often each was called what.
            if votes.isEmpty { for (s, n) in p.spellings where group.contains(s) { for i in now[s] ?? [] { votes[i, default: 0] += min(n, new[i].spellings[s] ?? 0) } } }
            return votes
        }
        var known: [[String]: [String]] = [:]
        func still(_ group: [String], ticked: Bool) -> [String] {
            if let there = known[group + (ticked ? ["split"] : [])] { return there }
            // Whose each was: as few as have them all of those who are in it whole, and for one nobody of those was called, who was called it most.
            let whole = Set(group)
            var was: [String: [Int]] = [:], theirs: [Int: Int] = [:], votes: [Int: [Int: Int]] = [:], seen: [Int] = []
            func meant(_ p: Int) {
                guard !seen.contains(p) else { return }
                seen.append(p)
                votes[p] = whose(old[p], by: whole)
                theirs[p] = votes[p]!.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
            }
            var rest = whole
            let inside = Set(group.flatMap { had[$0] ?? [] }).filter { whole.isSuperset(of: old[$0].spellings.keys) }
            for p in inside.sorted(by: { (old[$1].spellings.count, old[$1].mentions.count, $0) < (old[$0].spellings.count, old[$0].mentions.count, $1) }) where !rest.isDisjoint(with: old[p].spellings.keys) {
                meant(p)
                rest.subtract(old[p].spellings.keys)
            }
            for s in group {
                guard let some = had[s] else { continue }
                if !some.contains(where: seen.contains) { meant(some.max { (old[$0].spellings[s]!, $1) < (old[$1].spellings[s]!, $0) }!) }
                was[s] = some.filter(seen.contains)
            }
            // Taken out of one person by hand: what was chosen stays, but for a surname that is a man's of his own now.
            if ticked, seen.count <= 1 {
                let kept = group.filter { s in
                    guard let p = was[s]?.first, let mine = theirs[p], let who = now[s], !who.contains(mine) else { return true }
                    return !who.contains { i in new[i].titled.keys.contains { Spelling.words($0).last == s } }
                }
                known[group + ["split"]] = kept.isEmpty ? group : kept
                return kept.isEmpty ? group : kept
            }
            var out: [String] = [], brought = Set<Int>()
            for s in group {
                let mine = (was[s] ?? []).compactMap { theirs[$0] }
                guard !mine.isEmpty else { out.append(s); continue }
                if now[s].map({ !$0.isDisjoint(with: mine) }) ?? true { out.append(s) }
                // What they are called since, as "Miss Bennet": it was only "Bennet" then.
                for m in mine where brought.insert(m).inserted {
                    out += Self.ordered(new[m]).filter { n in had[n] == nil && !whole.contains(n) && Families.call(n, Spelling.words(n).last ?? "") != nil && whole.contains(Spelling.words(n).last ?? "") }
                }
            }
            // Only theirs then, and someone else's as well since, as "MINA HARKER" at the head of a letter: it would bring the other along.
            let own = out.filter { s in
                guard had[s]?.count == 1, let p = was[s]?.first, let mine = theirs[p], let who = now[s], who.contains(mine) else { return true }
                return !who.contains { $0 != mine && !theirs.values.contains($0) && 2 * (votes[p]![$0] ?? 0) < new[$0].mentions.count }
            }
            if seen.allSatisfy({ p in theirs[p].map { mine in own.contains { new[mine].spellings[$0] != nil } } ?? true }) { out = own }
            known[group + (ticked ? ["split"] : [])] = out
            return out
        }
        func part(_ p: CastReplaced.Part) -> CastReplaced.Part {
            CastReplaced.Part(names: p.names, merged: p.merged.map { still($0, ticked: false) }, split: p.split.map { still($0, ticked: true) }, namedFrom: p.namedFrom.map { still($0, ticked: false) })
        }
        var out = self
        // What undoing one brings back is carried as well.
        out.replaced = replaced.mapValues { CastReplaced(gone: part($0.gone), added: part($0.added)) }
        func all(_ groups: [[String]], ticked: Bool = false, _ fix: (([String]) -> CastFix)?) -> [[String]] {
            groups.map { g in
                let kept = still(g, ticked: ticked)
                if let fix, kept != g {
                    let a = fix(g).key, b = fix(kept).key
                    if let at = out.when.removeValue(forKey: a) { out.when[b] = at }
                    if let r = out.replaced.removeValue(forKey: a) { out.replaced[b] = r }
                }
                return kept
            }.filter { !$0.isEmpty }
        }
        out.merged = all(merged) { .merge($0) }
        out.split = all(split, ticked: true) { .split($0) }
        out.hidden = all(hidden) { .hide($0) }
        out.namedFrom = all(namedFrom, nil)
        // A name is kept by what they were called most, which can be another's now. One typed with a title is of whoever has the surname.
        let parts = zip(split, split.map { still($0, ticked: true) })
        for (s, name) in names.sorted(by: { $0.key < $1.key }) {
            var to: String?
            if let (_, kept) = parts.first(where: { $0.0.contains(s) }) {
                to = kept.contains(s) ? s : kept.first
            } else if let there = now[s], Families.call(Self.undotted(name), s) == nil,
                      let p = (had[s] ?? []).filter({ Self.lead(old[$0]) == s }).max(by: { (old[$0].spellings[s]!, $1) < (old[$1].spellings[s]!, $0) }),
                      let mine = whose(old[p], by: Set(old[p].spellings.keys)).max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key, !there.contains(mine) {
                to = Self.lead(new[mine])
            }
            guard let to, to != s, names[to] == nil else { continue }
            out.names[s] = nil
            out.names[to] = name
            if let at = out.when.removeValue(forKey: CastFix.name(s).key) { out.when[CastFix.name(to).key] = at }
            if let r = out.replaced.removeValue(forKey: CastFix.name(s).key) { out.replaced[CastFix.name(to).key] = r }
        }
        return out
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
        out.sure = a.sure.union(b.sure)
        out.madeNames = a.madeNames + b.madeNames
        out.titled.merge(b.titled, uniquingKeysWith: +)
        return out
    }

    /// The part of `p` said in these spellings, and what is left of `p`, nil when nothing is. Mentions go with their spelling;
    /// mentions whose spelling the story did not keep stay with `p`.
    func take(_ spellings: Set<String>, from p: Person) -> (part: Person, rest: Person?) {
        let said = Self.said(p)
        // A spelling only kept to be found by goes with the last that was said.
        let spellings = p.spellings.allSatisfy { spellings.contains($0.key) || $0.value == 0 } ? Set(p.spellings.keys) : spellings
        var part = Person(id: p.id, name: p.name, spellings: p.spellings.filter { spellings.contains($0.key) }, mentions: [], narrator: false, narrated: [])
        part.sure = p.sure
        part.kind = p.kind
        part.madeKind = p.madeKind
        part.madeNames = p.madeNames
        func goes(_ titled: String) -> Bool { Spelling.words(titled).last.map(spellings.contains) ?? false }
        part.titled = p.titled.filter { goes($0.key) }
        var rest = p
        rest.titled = p.titled.filter { !goes($0.key) }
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
        // The rest is named from what is left of the spellings that named it.
        rest.kept = p.kept.filter { !spellings.contains($0.spelling) }
        let from = (p.nameFrom ?? Array(p.spellings.keys)).filter { !spellings.contains($0) }, named = Set(from)
        rest.nameFrom = from.isEmpty ? nil : from
        rest.name = Self.bookName(rest, from: named.isEmpty ? nil : named)
        return (part, rest)
    }

    // MARK: Edits from the screen

    /// Calls `who` by this name from now on. An empty name goes back to the book's own.
    public mutating func rename(_ who: Person, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if who.kind == .idea { return renameIdea(who, to: name) }
        // "The harbour" was the name typed, not a fix: undoing goes back to it.
        var typed: [String: String] = [:]
        for s in who.spellings.keys {
            if let old = names[s], Self.onlyArticle(s, old) { typed[s] = old }
            if let r = replaced.removeValue(forKey: CastFix.name(s).key) { typed.merge(r.gone.names) { a, _ in a } }
            names[s] = nil
        }
        for (s, old) in names { if let her = Self.hers(s, old), who.spellings[s] == nil, who.spellings[her] != nil || who.spellings[old] != nil { names[s] = nil } }
        guard !name.isEmpty, let lead = Self.lead(who) else { return names.merge(typed) { a, _ in a } }
        names[lead] = name
        when[CastFix.name(lead).key] = nil
        if !typed.isEmpty { replaced[CastFix.name(lead).key] = CastReplaced(gone: .init(names: typed), added: .init(names: [lead: name])) }
    }

    /// Joins `who` into `into`, who keeps the name. `people` are the story's people, before any edits. Merging a person that
    /// was split off back into where it came from undoes the split.
    public mutating func merge(_ who: Person, into: Person, people: [Person]) {
        let mine = Set(who.spellings.keys), all = mine.union(into.spellings.keys)
        guard let lead = Self.ordered(into).first, !mine.isEmpty else { return }
        let old = self
        defer { remember(old, made: all) }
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
        base.namedFrom = base.namedFrom.map { $0.filter { !mine.contains($0) } }.filter { !$0.isEmpty }
        joined.namedFrom = base.namedFrom
        own.namedFrom = base.namedFrom
        // Only names the listener typed are kept: the one picked is named from its own spellings, as heard. Made as a split,
        // that is written down, since a split person is otherwise named from all its spellings.
        if let found = [base, joined].first(where: exact) {
            self = found
        } else {
            own.namedFrom.removeAll { $0.first.map(Set(into.spellings.keys).contains) == true }
            own.namedFrom.append(Self.ordered(into))
            self = own
        }
    }

    /// Takes these spellings out of `from` into a person of their own, called `named` when the listener gave a name (from the
    /// spellings they ticked, so nothing not yet heard). `people` are the story's people, before any edits. Splitting off a person
    /// that was merged in undoes the merge.
    public mutating func split(_ spellings: [String], from: Person, named: String?, people: [Person]) {
        var moving = Set(spellings).intersection(from.spellings.keys)
        // With what they are only found by: "Mrs Bennet" goes with "Mrs. Bennet".
        for (s, n) in from.spellings where n == 0 && moving.contains(where: { Self.undotted($0) == Self.undotted(s) || Families.call(Self.undotted(s), $0) != nil }) { moving.insert(s) }
        let staying = Set(from.spellings.keys).subtracting(moving)
        guard !moving.isEmpty, !staying.isEmpty else { return }
        let group = Self.ordered(from).filter(moving.contains), lead = group[0]
        let restLead = Self.ordered(from).first { !moving.contains($0) }!
        let old = self
        defer { remember(old, made: moving) }
        var base = self
        base.split = base.split.map { $0.filter { !moving.contains($0) } }.filter { !$0.isEmpty }
        base.namedFrom = base.namedFrom.map { $0.filter { !moving.contains($0) } }.filter { !$0.isEmpty }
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
        // The rest is named at display time from its own heard spellings, so nothing is kept for it.
        if let name = named?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { chosen.names[lead] = name }
        // Both are what the whole was.
        if from.kind != .person { for s in [lead, restLead] { chosen.kinds[s] = from.kind } }
        self = chosen
    }

    // MARK: The file

    /// The edits kept for a book, or none.
    public static func read(_ url: URL) -> CastEdits {
        guard let data = try? Data(contentsOf: url), let edits = try? JSONDecoder().decode(CastEdits.self, from: data) else { return CastEdits() }
        return edits
    }

    public func write(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

extension Story {
    /// The story with the listener's cast edits made: its people edited, and each scene's people and the links made again
    /// from the edited people's mentions.
    /// With `words`, a name kept by hand has every use of it there.
    public func applying(_ edits: CastEdits, words: [TimedWord]? = nil, memo: CastUses? = nil) -> Story {
        guard !edits.isEmpty else { return self }
        var out = self
        out.people = edits.apply(to: people, uses: words.map { edits.uses(in: $0, people: people, memo: memo) } ?? [:])
        out.scenes = Story.peopled(scenes, by: out.people)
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

/// A line a person was named in: the sentence with the name, or the line where the sentence is not found.
public struct CastPassage: Equatable, Sendable {
    /// The mention: the start of its line.
    public var at: Double
    public var text: String
    public var range: ClosedRange<Double>
    /// The places the listener kept that this line is for.
    public var keeps: [CastKept] = []
    public var kept: Bool { !keeps.isEmpty }
    /// The mark this line is, for a moment of an idea.
    public var mark: UUID?
    /// The moment of an idea this line is for.
    public var moment: MapMoment?
    /// The sender of a map kept it, not the listener.
    public var theirs = false
}

/// A spelling a person was named by in what was heard: how often, first and last.
public struct HeardSpelling: Equatable, Sendable {
    public var spelling: String
    public var count: Int
    public var first: Double
    public var last: Double
}

/// One person in Cast, with all the screen shows of them. `person.name` is the name to show: one the listener typed, or else
/// made only from the spellings heard.
public struct CastEntry: Sendable {
    public var person: Person
    public var count: Int
    public var first: Double
    public var last: Double
    /// What a map from the Mac called them until the book gave them a name.
    public var earlier: CastEarlier?
    /// People sharing 2 or more heard scenes, most first: their id, name and how many scenes.
    public var often: [(id: Int, name: String, scenes: Int)]
    /// Those with a link the listener named, then those sharing 2 or more heard scenes, most first.
    public var linked: [CastLinked] = []
    /// The listener's own note.
    public var note: String?
    /// Newest first. Empty when no words were given.
    public var passages: [CastPassage]
    /// Most said first.
    public var spellings: [HeardSpelling]
    /// Lines heard that say an idea's word and are not among its moments.
    public var said: IdeaSaid?
    /// When each mention was heard, in order.
    var times: [Double] = []

    public var id: Int { person.id }
}

/// The words heard before the place, as lines and sentences, for telling which mentions were heard and where.
/// A mention counts when its line start was heard and, where the words are known, its name is in the words heard of that line
/// (or, for a spelling the words do not have, such as one taken from the EPUB, when the whole line was heard).
struct CastBook {
    let heard: Heard
    let hasWords: Bool
    /// Heard lines and sentences, made in each stretch on its own, in time order.
    let lines: [StoryNames.Line]
    let sentences: [(text: String, start: Double, end: Double)]
    /// Every line of the words, heard or not, in time order: to tell a line heard whole.
    let whole: [StoryNames.Line]

    init(words: [TimedWord]?, listened: Listened, place: Double) {
        heard = Heard(stretches: listened.upTo(place), place: place)
        hasWords = words != nil
        let words = (words ?? []).sorted { $0.start < $1.start }
        lines = heard.lines(words)
        sentences = heard.sentences(words)
        whole = StoryNames.lines(words)
    }

    /// The heard line holding `t`.
    func line(at t: Double) -> StoryNames.Line? { Self.find(t, in: lines) }

    /// The line of `lines` (in time order) holding `t`.
    static func find(_ t: Double, in lines: [StoryNames.Line]) -> StoryNames.Line? {
        var lo = 0, hi = lines.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if lines[mid].start <= t + 0.001 { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0, t <= lines[lo - 1].end + 0.001 else { return nil }
        return lines[lo - 1]
    }

    static func names(_ text: String, _ spelling: String) -> Bool {
        let words = Spelling.words(spelling)
        return !words.isEmpty && words.allSatisfy { text.range(of: $0, options: .caseInsensitive) != nil }
    }

    /// Whether the mention at `t`, said as `spelling` ("" when unknown), was heard.
    func has(_ t: Double, _ spelling: String) -> Bool {
        guard heard.has(t) else { return false }
        guard hasWords else { return true }
        // Where the words have no line there is nothing to tell by: its start was heard.
        guard let line = line(at: t) else { return Self.find(t, in: whole) == nil }
        if spelling.isEmpty || Self.names(line.text, spelling) { return true }
        // A spelling the words never had: count it only when the whole line was heard.
        guard let full = Self.find(t, in: whole) else { return false }
        return line.start <= full.start + 0.001 && line.end >= full.end - 0.001
    }

    /// The sentence the mention is in: the one said at `t`, else the first in its line with the name, or the line.
    /// With `sure`, a mention the listener gave: the sentence said then, whatever names it has.
    func passage(_ t: Double, _ spelling: String, sure: Bool = false) -> CastPassage? {
        guard let line = line(at: t) else { return nil }
        // The sentence said at that moment. A story from before mentions had their own moment only has the line's start.
        if let s = Self.find(t, in: sentences), sure || t > line.start + 0.001 || Self.names(s.text, spelling) {
            return CastPassage(at: t, text: s.text, range: s.start...max(s.start, s.end))
        }
        var lo = 0, hi = sentences.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if sentences[mid].start < line.start - 0.001 { lo = mid + 1 } else { hi = mid }
        }
        if !spelling.isEmpty {
            var i = lo
            while i < sentences.count, sentences[i].start <= line.end + 0.001 {
                let s = sentences[i]
                if Self.names(s.text, spelling) { return CastPassage(at: t, text: s.text, range: s.start...max(s.start, s.end)) }
                i += 1
            }
        }
        return CastPassage(at: t, text: line.text, range: line.start...max(line.start, line.end))
    }

    /// The line being said at a press, or in a pause the one that just ended.
    func spoken(at k: Double) -> CastPassage? {
        passage(k, "") ?? sentences.last { $0.start <= k && $0.end >= k - 10 }.map { CastPassage(at: k, text: $0.text, range: $0.start...max($0.start, $0.end)) }
    }

    /// A person's lines, newest first, with the ones the listener kept marked: the last line with their name in the half minute
    /// before the press, or else the line at the press, which joins the others.
    func marking(_ kept: [CastKept], in lines: [CastPassage]) -> [CastPassage] {
        var lines = lines
        for keep in kept where heard.has(keep.at) {
            let k = keep.at
            let near = spoken(at: k)
            let i = lines.firstIndex { $0.range.lowerBound <= k + 0.5 && $0.range.lowerBound >= k - keptReach }
            if let i, !lines[i].text.isEmpty {
                lines[i].keeps.append(keep)
            } else {
                if let i { lines.remove(at: i) }
                lines.append(CastPassage(at: k, text: near?.text ?? "", range: near?.range ?? max(0, k - 10)...max(0, k + 2), keeps: [keep]))
            }
        }
        return lines.sorted { $0.at > $1.at }
    }

    /// The heard mentions of a person, with their spellings ("" when unknown). Where the spelling is unknown and there are
    /// words, a mention counts only where one of the person's spellings is in the words heard of its line.
    func mentions(_ p: Person) -> [(t: Double, spelling: String)] {
        let said = CastEdits.said(p)
        var out = zip(p.mentions, said).filter { t, s in
            if p.sure.contains(t) { return heard.has(t) }
            guard has(t, s) else { return false }
            return !s.isEmpty || !hasWords || line(at: t) == nil || found(t, of: p) != nil
        }.map { (t: $0.0, spelling: $0.1) }
        // A place the listener kept with no use of the name heard near it is a mention itself.
        let extra = p.kept.filter { k in k.at < heard.place && !out.contains { $0.t <= k.at + 0.5 && $0.t >= k.at - keptReach } }
        if !extra.isEmpty { out = (out + extra.map { (t: $0.at, spelling: $0.spelling) }).sorted { $0.t < $1.t } }
        return out
    }

    /// For a story file that did not keep the spelling of each mention: the person's spelling found in the words heard of
    /// the mention's line, the longest where several are, nil where none is or no words were given.
    func found(_ t: Double, of p: Person) -> String? {
        guard hasWords, let line = line(at: t) else { return nil }
        return CastEdits.ordered(p).filter { Self.names(line.text, $0) }
            .max { a, b in a.count != b.count ? a.count < b.count : a > b }
    }
}

/// The name to show for a person from these heard mentions: a name the listener typed; else the book's name rule over the
/// spellings heard (those that name the person, where a merge says which); else, for a story file without spellings, the most
/// said single-word spelling in the words heard at their mentions, or the first found there, or the person's most said
/// single-word spelling when no words were given.
func heardName(_ p: Person, _ said: [(t: Double, spelling: String)], book: CastBook? = nil) -> String {
    if p.typedName { return p.name }
    if let book, book.hasWords, !said.isEmpty, said.allSatisfy({ $0.spelling.isEmpty }) {
        // With words, never a spelling from the whole book: only what was heard.
        let found = said.sorted { $0.t < $1.t }.compactMap { book.found($0.t, of: p) }
        if !found.isEmpty {
            var counts: [String: Int] = [:]
            for f in found where Spelling.words(f).count == 1 { counts[f, default: 0] += 1 }
            let first = Dictionary(found.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
            return counts.max { a, b in a.value != b.value ? a.value < b.value : first[a.key]! > first[b.key]! }?.key ?? found[0]
        }
    }
    var counts: [String: Int] = [:]
    for s in said where !s.spelling.isEmpty { counts[s.spelling, default: 0] += 1 }
    if let from = p.nameFrom.map(Set.init) {
        let own = counts.filter { from.contains($0.key) }
        if !own.isEmpty { counts = own }
    }
    if !p.madeNames.isEmpty, let made = p.madeName(counts) { return made }
    // A place or a thing has no surname to be called by.
    if p.kind != .person, let most = counts.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key })?.key ?? CastEdits.ordered(p).first {
        return most.prefix(1).uppercased() + most.dropFirst()
    }
    if !counts.isEmpty || (p.narrator && p.spellings.isEmpty) { return displayName(counts, narrator: p.narrator, titled: p.titled, of: p.spellings) }
    let ordered = CastEdits.ordered(p)
    return ordered.first { Spelling.words($0).count == 1 } ?? ordered.first ?? p.name
}

/// Who's who so far: the people named in what was listened to before the place, with the edits made, most named first, then
/// first heard first. With `words`, a mention counts only where its name was heard.
public func castSoFar(_ story: Story, listened: Listened, place: Double, edits: CastEdits, words: [TimedWord]? = nil) -> [CastMember] {
    castEntries(story, listened: listened, place: place, edits: edits, words: words, passages: false)
        .map { ($0.person, $0.count, $0.first, $0.last, $0.often.map { ($0.name, $0.scenes) }) }
}

/// As `castSoFar`, with each person's id for Often with, their passages (when `passages` and words are given) and the
/// spellings heard.
public func castEntries(_ story: Story, listened: Listened, place: Double, edits: CastEdits, words: [TimedWord]?, passages: Bool = true) -> [CastEntry] {
    castEntries(story.applying(edits, words: words), in: CastBook(words: words, listened: listened, place: place), edits: edits, passages: passages)
}

/// As above, for a story with the edits made already.
func castEntries(_ edited: Story, in book: CastBook, edits: CastEdits, passages: Bool) -> [CastEntry] {
    let place = book.heard.place
    var people = edited.people
    let said = people.map { book.mentions($0) }
    for i in people.indices { people[i].name = heardName(people[i], said[i], book: book) }
    let times = said.map { $0.map(\.t).sorted() }
    var shared = [[Int: Int]](repeating: [:], count: people.count), met = [[Int: Double]](repeating: [:], count: people.count)
    // When each two were together, kept with the lower of them.
    var when = [[Int: [Double]]](repeating: [:], count: passages ? people.count : 0)
    // As `Story.links`: a map someone sent can put any number of people in a scene, and their pairs grow with the square of them.
    var left = Story.mostShared, pairs = Story.mostPairs
    for scene in edited.scenes {
        let end = min(scene.end, place)
        let inIt = Array(people.indices.lazy.compactMap { i in Story.first(times[i], from: scene.start, to: end).map { (i, $0) } }.prefix(Story.mostLinked))
        left -= inIt.count * (inIt.count - 1) / 2
        guard left >= 0 else { break }
        for (a, ta) in inIt {
            for (b, tb) in inIt where b > a {
                if met[a][b] == nil {
                    guard pairs > 0 else { continue }
                    pairs -= 1
                    met[a][b] = max(ta, tb)
                    met[b][a] = max(ta, tb)
                }
                shared[a][b, default: 0] += 1
                shared[b][a, default: 0] += 1
                if passages { when[a][b, default: []].append(max(ta, tb)) }
            }
        }
    }
    // In order once, for both ends of the link.
    for a in when.indices { for b in Array(when[a].keys) { when[a][b]!.sort() } }
    let told = edited.madeTies(among: people), own = edits.ties(among: people)
    // Only those with something between them are looked at, not everyone with everyone.
    var linked = shared.map { Set($0.lazy.filter { $0.value >= 2 }.map(\.key)) }
    for pair in Array(told.keys) + Array(own.keys) {
        linked[pair[0]].insert(pair[1])
        linked[pair[1]].insert(pair[0])
    }
    return people.indices.compactMap { i -> (Int, CastEntry)? in
        guard let first = times[i].min(), let last = times[i].max() else { return nil }
        let often = shared[i].filter { $0.value >= 2 }.map { (id: people[$0.key].id, name: people[$0.key].name, scenes: $0.value) }
            .sorted { $0.scenes != $1.scenes ? $0.scenes > $1.scenes : $0.name < $1.name }
        var found: [String: HeardSpelling] = [:]
        for s in said[i] where !s.spelling.isEmpty {
            var h = found[s.spelling] ?? HeardSpelling(spelling: s.spelling, count: 0, first: s.t, last: s.t)
            h.count += 1
            h.first = min(h.first, s.t)
            h.last = max(h.last, s.t)
            found[s.spelling] = h
        }
        let spellings = found.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.first != $1.first ? $0.first < $1.first : $0.spelling < $1.spelling }
        var lines: [CastPassage] = []
        if passages, book.hasWords {
            for s in said[i].sorted(by: { $0.t > $1.t }) {
                guard let p = book.passage(s.t, s.spelling, sure: people[i].sure.contains(s.t)), lines.last?.range != p.range else { continue }
                lines.append(p)
            }
        }
        if passages {
            lines = book.marking(people[i].kept, in: lines)
            for k in lines.indices where lines[k].kept { lines[k].theirs = lines[k].keeps.allSatisfy(edits.isTheirs) }
        }
        var entry = CastEntry(person: people[i], count: times[i].count, first: first, last: last, often: often, passages: lines, spellings: spellings)
        entry.note = edits.note(people[i])
        entry.times = times[i].sorted()
        entry.earlier = people[i].earlier(Dictionary(spellings.map { ($0.spelling, $0.count) }, uniquingKeysWith: +))
        entry.linked = linked[i].sorted().compactMap { j -> CastLinked? in
            guard j != i, !times[j].isEmpty else { return nil }
            let pair = [min(i, j), max(i, j)], mine = own[pair], tie = mine.flatMap { edits.said($0, from: people[i]) }, scenes = shared[i][j, default: 0]
            var made: (label: String, kind: CastTieKind?, turned: Bool)?, key: String?
            if tie == nil, let found = told[pair], mine?.taken != found.tie.key {
                made = found.tie.read(fromA: found.fromFirst == (i < j))
                key = made == nil ? nil : found.tie.key
            }
            guard tie != nil || made != nil || scenes >= 2 else { return nil }
            var together: CastPassage?
            if passages, let t = met[i][j] {
                let spelling = (said[i] + said[j]).first { $0.t == t }?.spelling ?? ""
                together = book.passage(t, spelling) ?? CastPassage(at: t, text: "", range: t...(t + 10))
            }
            var link = CastLinked(id: people[j].id, name: people[j].name, scenes: scenes, label: tie?.label ?? made?.label, kind: tie?.kind ?? made?.kind, together: together,
                              from: people[i].kind, what: people[j].kind, mine: tie?.mine ?? false, theirs: tie?.theirs ?? false, made: key, of: made?.turned == true ? people[i].name : nil)
            if passages { link.times = when[pair[0]][pair[1]] ?? [] }
            return link
        }
        .sorted(by: CastLinked.before)
        return (i, entry)
    }
    .sorted { a, b in
        a.1.count != b.1.count ? a.1.count > b.1.count : a.1.first != b.1.first ? a.1.first < b.1.first : a.0 < b.0
    }
    .map(\.1)
}

/// The sentences a person was named in, as heard before the place, newest first. A sentence named in more than once is given once.
public func castPassages(_ person: Person, words: [TimedWord], listened: Listened, place: Double) -> [CastPassage] {
    let book = CastBook(words: words, listened: listened, place: place)
    var out: [CastPassage] = []
    for s in book.mentions(person).sorted(by: { $0.t > $1.t }) {
        guard let p = book.passage(s.t, s.spelling, sure: person.sure.contains(s.t)), out.last?.range != p.range else { continue }
        out.append(p)
    }
    return out
}

/// Each spelling a person was named by in what was heard before the place. Most said first. Unknown spellings are left out.
public func heardSpellings(_ person: Person, listened: Listened, place: Double, words: [TimedWord]? = nil) -> [HeardSpelling] {
    let book = CastBook(words: words, listened: listened, place: place)
    var found: [String: HeardSpelling] = [:]
    for s in book.mentions(person) where !s.spelling.isEmpty {
        var h = found[s.spelling] ?? HeardSpelling(spelling: s.spelling, count: 0, first: s.t, last: s.t)
        h.count += 1
        h.first = min(h.first, s.t)
        h.last = max(h.last, s.t)
        found[s.spelling] = h
    }
    return found.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.first != $1.first ? $0.first < $1.first : $0.spelling < $1.spelling }
}

/// The name each person is shown by in what was heard before the place, by id: as Cast shows them.
func heardNames(_ people: [Person], book: CastBook) -> [Int: String] {
    Dictionary(people.map { p in (p.id, heardName(p, book.mentions(p), book: book)) }, uniquingKeysWith: { a, _ in a })
}

extension Story {
    private struct KindOnly: Decodable { var kind: CastShown }

    /// Only the book rule of the story kept at `url`, nil when there is none.
    public static func kind(at url: URL) -> CastShown? {
        guard let data = (try? Data(contentsOf: url)) ?? RemovedKeep.unpacked(url) else { return nil }
        return (try? JSONDecoder().decode(KindOnly.self, from: data))?.kind
    }
}
