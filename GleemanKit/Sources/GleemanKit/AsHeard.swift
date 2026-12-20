import Foundation

extension Story {
    /// The story as far as it has been heard: two names that only a line still to come says are one person are two people until then.
    /// The story is made from all the words there are, and a name heard in full later ("Marcus Corvane") joins two heard apart.
    /// Names the story joined for any other reason stay joined. `words` are the book's, with which a full name counts wherever it is said.
    public func asHeard(_ listened: Listened, place: Double, words: [TimedWord]?) -> Story {
        let heard = Heard(stretches: listened.upTo(place), place: place)
        var lines: [StoryNames.Line]?
        var made: [Person] = [], split = false, next = (people.map(\.id).max() ?? 0) + 1
        for p in people {
            guard p.spellings.count > 1, p.mentionSpellings.count == p.mentions.count else { made.append(p); continue }
            var known: [String: Int] = [:]
            for (t, s) in zip(p.mentions, p.mentionSpellings) where !s.isEmpty && heard.has(t) { known[s, default: 0] += 1 }
            var groups = Self.sharing(known.keys.sorted())
            guard groups.count > 1 else { made.append(p); continue }
            // Said one after the other in a line heard, they are one.
            if let words, lines == nil { lines = StoryNames.lines(words.sorted { $0.start < $1.start }) }
            let told = lines.map { all in p.mentions.compactMap { CastBook.find($0, in: all) } } ?? []
            func joining(_ groups: [[String]], _ near: [StoryNames.Line]) -> [[String]] {
                guard groups.count > 1, !near.isEmpty else { return groups }
                return Self.joined(groups) { a, b in near.contains { Self.together(a, b, in: $0.text) } }
            }
            groups = joining(groups, told.filter { heard.has($0.start) && heard.has($0.end) })
            guard groups.count > 1 else { made.append(p); continue }
            // What the rest of the book joins of these, by a full name or a line: nothing says so yet. The others were joined by a rule.
            let full = Self.sharing(p.spellings.keys.sorted())
            func later(_ a: [String], _ b: [String]) -> Bool {
                full.contains { f in a.contains(where: f.contains) && b.contains(where: f.contains) } || told.contains { Self.together(a, b, in: $0.text) }
            }
            let apart = groups.filter { g in groups.contains { $0 != g && later(g, $0) } }
            guard apart.count > 1 else { made.append(p); continue }
            let stay = groups.filter { g in !apart.contains(g) }.flatMap(\.self)
            let ranked = apart.sorted { a, b in
                let x = a.reduce(0) { $0 + known[$1]! }, y = b.reduce(0) { $0 + known[$1]! }
                return x != y ? x > y : a[0] < b[0]
            }
            // The one heard most stays who they are, with all that is not known to be another's.
            var rest = p
            for g in ranked.dropFirst() {
                let mine = Set(p.spellings.keys.filter { s in !ranked[0].contains(s) && !stay.contains(s) && Self.sharing(g + [s]).count <= Self.sharing(g).count
                    && Self.sharing(ranked[0] + [s]).count > Self.sharing(ranked[0]).count && rest.spellings[s] != nil })
                guard !mine.isEmpty else { continue }
                let (part, left) = CastEdits().take(mine, from: rest)
                guard let left else { continue }
                var other = part
                other.id = next
                other.name = displayName(other.spellings)
                next += 1
                rest = left
                made.append(other)
                split = true
            }
            rest.nameFrom = nil
            made.append(rest)
        }
        guard split else { return self }
        var out = self
        out.people = made.enumerated().sorted { a, b in
            let x = CastEdits.rank(a.element), y = CastEdits.rank(b.element)
            return x != y ? x > y : a.offset < b.offset
        }.map(\.element)
        out.scenes = Story.peopled(scenes, by: out.people)
        out.links = Story.links(out.scenes)
        return out
    }

    /// Names in groups: those that share a word, or the sound of one, are in the same.
    private static func sharing(_ names: [String]) -> [[String]] {
        let parts = Dictionary(names.map { n in (n, Spelling.words(Spelling.clean(n).isEmpty ? n : Spelling.clean(n))) }, uniquingKeysWith: { a, _ in a })
        return joined(names.map { [$0] }) { a, b in
            a.contains { x in b.contains { y in parts[x]!.contains { p in parts[y]!.contains { q in Spelling.sameSpelling(p, q) } } } }
        }
    }

    private static func joined(_ groups: [[String]], _ same: ([String], [String]) -> Bool) -> [[String]] {
        var out: [[String]] = []
        for g in groups {
            let with = out.indices.filter { same(out[$0], g) }
            let whole = with.flatMap { out[$0] } + g
            out = out.indices.filter { !with.contains($0) }.map { out[$0] } + [whole]
        }
        return out
    }

    /// Whether the line has a name of one right before a name of the other: "Marcus Corvane".
    private static func together(_ a: [String], _ b: [String], in line: String) -> Bool {
        let a = Set(a.flatMap(Spelling.words)), b = Set(b.flatMap(Spelling.words)), said = Spelling.words(line)
        for (x, y) in zip(said, said.dropFirst()) {
            // A comma or a full stop between them, and they are two.
            guard let end = x.last, end.isLetter else { continue }
            let y = Spelling.bare(y)
            if (a.contains(x) && b.contains(y)) || (b.contains(x) && a.contains(y)) { return true }
        }
        return false
    }
}
