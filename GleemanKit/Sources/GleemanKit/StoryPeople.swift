import Foundation

/// Someone named in the book so far, with every spelling the words gave them.
public struct Person: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var name: String
    /// Each spelling and how often it was said.
    public var spellings: [String: Int]
    /// The start time of the line of each mention, in order.
    public var mentions: [Double]
    /// Tells some chapters in the first person.
    public var narrator: Bool
    /// The start times of the lines this narrator says "I", "me" or "my" in.
    public var narrated: [Double]
    /// The spelling said at each mention, beside `mentions`. Empty in a story file from before it was kept; "" where unknown.
    public var mentionSpellings: [String]
    /// How many uses of a surname of theirs have a title before it, by both: "Mr Bennet". The uses are kept as the surname alone,
    /// as before families were told apart, so what the listener fixed by it is still theirs.
    var titled: [String: Int] = [:]
    /// True when `name` is one the listener typed (`CastEdits`). Not kept in the file.
    public var typedName = false
    /// The spellings the name is made from, when not all of them: a merged person is named from the one picked. Not kept.
    public var nameFrom: [String]?
    /// Mentions the listener gave them, which count wherever they were heard, whatever the words say there. Not kept.
    public var sure: Set<Double> = []
    /// The places the listener kept for them. Not kept here, but in the edits.
    public var kept: [CastKept] = []
    /// A person, unless the listener said it is a place or a thing. Not kept here, but in the edits.
    public var kind: MapKind = .person
    /// What a map made elsewhere says it is, and the names it has told of them so far. Not kept here.
    public internal(set) var madeKind: MapKind?
    var madeNames: [MadeName] = []

    public init(id: Int, name: String, spellings: [String: Int], mentions: [Double], narrator: Bool, narrated: [Double], mentionSpellings: [String] = []) {
        self.id = id
        self.name = name
        self.spellings = spellings
        self.mentions = mentions
        self.narrator = narrator
        self.narrated = narrated
        self.mentionSpellings = mentionSpellings
    }

    private enum CodingKeys: String, CodingKey { case id, name, spellings, mentions, narrator, narrated, mentionSpellings, titled }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        spellings = try c.decode([String: Int].self, forKey: .spellings)
        mentions = try c.decode([Double].self, forKey: .mentions)
        narrator = try c.decode(Bool.self, forKey: .narrator)
        narrated = try c.decode([Double].self, forKey: .narrated)
        mentionSpellings = try c.decodeIfPresent([String].self, forKey: .mentionSpellings) ?? []
        titled = try c.decodeIfPresent([String: Int].self, forKey: .titled) ?? [:]
    }
}

/// A book's names grouped into people: a port of the research's `book_graph.py` without the name model (`NO_GL=1`),
/// as it passed the gate in round 22. Line numbers in the comments are that file's, at commit d3037b8.
public enum StoryPeople {
    /// The people, most mentioned first, with a narrator's lines counted at a quarter.
    /// `hits` are `StoryNames.hits` for these `lines`; `chapters` split the lines, each from its start.
    public static func people(hits: [NameHit], lines: [StoryNames.Line], chapters: [Chapter]) -> [Person] {
        var book = Book(hits: hits, lines: lines, chapters: chapters)
        book.propagate()
        let apart = book.takeApart()
        var clusters = book.cast()
        joinFirstNames(&clusters, families: book.families)
        joinSurnames(&clusters, families: book.families)
        joinCutOffs(&clusters)
        addApart(&clusters, apart, families: book.families, lines: lines)
        let acting = book.acting(clusters)
        dropNonPeople(&clusters, kinds: book.kinds, acting: acting, living: book.living(clusters), surnames: Set(book.families.families.keys))
        book.dropThings(&clusters)
        book.narrators(&clusters)
        clusters.sort { $0.rank > $1.rank }
        return clusters.enumerated().map { i, c in
            // Sorted by time, then spelling, so each mention keeps its spelling beside it.
            let said = zip(c.times, c.said).sorted { ($0.0, $0.1) < ($1.0, $1.1) }
            var p = Person(id: i + 1, name: display(called(c.sp, c.titled, of: c.sp.counts), narrator: c.narrator), spellings: c.sp.counts, mentions: said.map(\.0),
                           narrator: c.narrator, narrated: c.narrated.sorted(), mentionSpellings: said.map(\.1))
            p.titled = c.titled
            return p
        }
    }

    /// The people with each mention at the moment its name is said, where it was at the start of its line. Uses are taken in order,
    /// full names before their parts; a spelling the words do not have is timed at the word that sounds like it, else it stays.
    static func timed(_ people: [Person], words: [TimedWord]) -> [Person] {
        struct Said { var person: Int, mention: Int, spelling: [String] }
        var byLine: [Double: [Said]] = [:]
        for (p, person) in people.enumerated() {
            for (m, t) in person.mentions.enumerated() where m < person.mentionSpellings.count {
                byLine[t, default: []].append(Said(person: p, mention: m, spelling: Spelling.words(person.mentionSpellings[m])))
            }
        }
        var people = people, from = 0
        for i in words.indices where i + 1 == words.count || words[i + 1].start - words[i].end >= BookText.paragraphPause {
            let line = words[from...i]
            from = i + 1
            guard let said = byLine[line[line.startIndex].start] else { continue }
            // "Jean-Paul's," is said as Jean and Paul.
            var heard: [(text: String, at: Double)] = []
            for w in line { for part in Spelling.words(Spelling.bare(w.text)) { heard.append((part, w.start)) } }
            var taken = Set<Int>()
            for s in said.sorted(by: { $0.spelling.count > $1.spelling.count }) where !s.spelling.isEmpty && s.spelling.count <= heard.count {
                func free(_ same: (String, String) -> Bool) -> Int? {
                    (0...(heard.count - s.spelling.count)).first { at in
                        s.spelling.indices.allSatisfy { !taken.contains(at + $0) && same(s.spelling[$0], heard[at + $0].text) }
                    }
                }
                guard let at = free(==) ?? free({ $1.first?.isUppercase == true && Spelling.sameSpelling($0, $1) }) else { continue }
                for k in s.spelling.indices { taken.insert(at + k) }
                people[s.person].mentions[s.mention] = heard[at].at
            }
        }
        for p in people.indices where people[p].mentionSpellings.count == people[p].mentions.count {
            let said = zip(people[p].mentions, people[p].mentionSpellings).sorted { ($0.0, $0.1) < ($1.0, $1.1) }
            people[p].mentions = said.map(\.0)
            people[p].mentionSpellings = said.map(\.1)
        }
        return people
    }

    /// A person forming over the book: spellings with their counts, the chapters they are in, and when they are said.
    final class Cluster {
        var sp: Tally
        var chapters: Set<Int>
        var times: [Double]
        /// The spelling said at each of `times`.
        var said: [String]
        /// As `Person.titled`.
        var titled: [String: Int] = [:]
        var narrator = false
        var narrated: [Double] = []

        init(sp: Tally, chapters: Set<Int>, times: [Double], said: [String]) {
            self.sp = sp
            self.chapters = chapters
            self.times = times
            self.said = said
        }

        var mentions: Int { sp.total }
        // book_graph.py:264: a narrator ranks by its "I" lines too
        var rank: Double { Double(mentions) + Double(narrated.count) / 4 }

        func merge(into b: Cluster) {
            b.sp.update(sp)
            b.chapters.formUnion(chapters)
            b.times += times
            b.said += said
            b.titled.merge(titled, uniquingKeysWith: +)
        }
    }

    /// The lines by chapter, with each line's names.
    struct Book {
        struct Part {
            var title: String
            var lines: [StoryNames.Line] = []
            /// Per line: the tagger's names, then names found by propagation.
            var names: [[String]] = []
        }

        var parts: [Part] = []
        /// Per line, the tagger's own hits (before propagation): what the known-name and place rules read.
        var tagged: [[NameHit]] = []
        /// The known names that are plain words too ("Rose", "Will"), by the book's own use of them.
        var alsoWords: Set<String> = []
        /// The people with one surname whom the book tells apart by a title.
        var families = Families()

        /// Finds the families, and takes those with a title of their own out of the lines' names, to be added after the joins.
        mutating func takeApart() -> [(who: Families.Apart, chapters: Set<Int>)] {
            let lines = parts.flatMap(\.lines)
            var names = parts.flatMap(\.names)
            families = Families(lines: lines, names: names)
            let apart = families.takeApart(lines: lines, names: &names)
            if apart.isEmpty { return [] }
            var from = 0, chapter: [Int] = []
            for p in parts.indices {
                let n = parts[p].names.count
                parts[p].names = Array(names[from..<(from + n)])
                from += n
                chapter += Array(repeating: p, count: n)
            }
            return apart.map { a in (a, Set(a.said.map { chapter[$0.line] })) }
        }

        init(hits: [NameHit], lines: [StoryNames.Line], chapters: [Chapter]) {
            let heads = chapters.sorted { $0.start < $1.start }
            let starts = heads.map(\.start)
            parts = heads.isEmpty ? [Part(title: "")] : heads.map { Part(title: $0.title) }
            // A line is in the last chapter that starts at or before it; a hit is in the last line that starts at or before it.
            var lineHits = [[NameHit]](repeating: [], count: lines.count)
            let lineStarts = lines.map(\.start)
            for h in hits {
                guard let i = Book.lastIndex(lineStarts, atOrBefore: h.at) ?? (lines.isEmpty ? nil : 0) else { continue }
                lineHits[i].append(h)
            }
            tagged = lineHits
            for (i, l) in lines.enumerated() {
                let p = Book.lastIndex(starts, atOrBefore: l.start) ?? 0
                parts[p].lines.append(l)
                parts[p].names.append(lineHits[i].map(\.name))
            }
        }

        static func lastIndex(_ sorted: [Double], atOrBefore t: Double) -> Int? {
            var lo = 0, hi = sorted.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if sorted[mid] <= t + 1e-6 { lo = mid + 1 } else { hi = mid }
            }
            return lo == 0 ? nil : lo - 1
        }

        /// The chapters that have words.
        var told: [Int] { parts.indices.filter { !parts[$0].lines.isEmpty } }

        // After book_graph.py:47 to 72, changed on 20 Dec 2026: every use counts, and the book itself says which names are also words.
        // A single word tagged as a person 3 or more times is a known name. Each use of it with a capital is a mention, over and
        // above the ones the tagger gave its line. At the start of a sentence a capital says nothing, so there a name counts only
        // when the book hardly ever uses it as a plain word: "Eve" does, "Rose" and "Will" do not.
        // Two known names with only a space between them are one full name.
        static let knownShape = Rx(#"^[A-Z][a-z]{2,}$"#)
        static let notAfter: Set<Character> = [".", "!", "?", "\u{2026}", "\"", "\u{201C}", "\u{2018}", "("]
        static let anyWord = Rx(#"[A-Za-z]+"#)
        /// A name said this many times inside sentences for each time it is a plain word is a name at the start of one too.
        static let namePerWord = 10

        private struct Use {
            var name: String
            var range: Range<String.Index>
            var starts: Bool
        }

        /// Every use of these words in a line, with whether it starts a sentence or a quote.
        private static func uses(_ rx: Rx, in text: String) -> [Use] {
            rx.matches(text).map { m in
                var i = m.range.lowerBound, before: Character?
                while i > text.startIndex {
                    i = text.index(before: i)
                    if !text[i].isWhitespace { before = text[i]; break }
                }
                return Use(name: m.group, range: m.range, starts: before.map { notAfter.contains($0) } ?? true)
            }
        }

        mutating func propagate() {
            var counts: [String: Int] = [:]
            for hs in tagged {
                for h in hs where h.kind == .person {
                    if Book.knownShape.search(h.name) { counts[h.name, default: 0] += 1; continue }
                    // "Bungo Pete" makes Bungo known.
                    let words = Spelling.words(h.name)
                    if words.count == 2, let first = Spelling.given(h.name), first == words[0], Book.knownShape.search(first) { counts[first, default: 0] += 1 }
                }
            }
            let known = counts.filter { $0.value >= 3 }.keys.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
            if known.isEmpty { return }
            let rx = Rx(#"\b("# + known.map(Rx.escape).joined(separator: "|") + #")\b"#)
            let used = parts.map { $0.lines.map { Book.uses(rx, in: $0.text) } }
            var inside: [String: Int] = [:], plain: [String: Int] = [:]
            let lower = Set(known.map { $0.lowercased() })
            for (p, part) in parts.enumerated() {
                for (i, line) in part.lines.enumerated() {
                    for u in used[p][i] where !u.starts { inside[u.name, default: 0] += 1 }
                    for w in Book.anyWord.found(line.text) where lower.contains(w) { plain[w, default: 0] += 1 }
                }
            }
            let alwaysName = Set(known.filter { plain[$0.lowercased(), default: 0] * Book.namePerWord <= inside[$0, default: 0] })
            alsoWords = Set(known).subtracting(alwaysName)
            for p in parts.indices {
                for i in parts[p].lines.indices {
                    let text = parts[p].lines[i].text
                    // "Cameron Rose" is Cameron, standing up: a word after a known name is not its surname.
                    parts[p].names[i] = parts[p].names[i].map { n in
                        let w = Spelling.words(n)
                        return w.count == 2 && alsoWords.contains(w[1]) && known.contains(w[0]) ? w[0] : n
                    }
                    var said: [(names: [String], range: Range<String.Index>)] = []
                    for u in used[p][i] where !u.starts || alwaysName.contains(u.name) {
                        if let last = said.last, last.names.count == 1, last.names[0] != u.name, !alsoWords.contains(u.name), text[last.range.upperBound..<u.range.lowerBound] == " " {
                            said[said.count - 1] = (last.names + [u.name], last.range.lowerBound..<u.range.upperBound)
                        } else {
                            said.append(([u.name], u.range))
                        }
                    }
                    // What the tagger gave this line already holds that many uses of each word.
                    var have: [String: Int] = [:]
                    for n in parts[p].names[i] { for w in Spelling.words(Spelling.clean(n)) { have[w, default: 0] += 1 } }
                    for s in said {
                        if s.names.allSatisfy({ have[$0, default: 0] > 0 }) {
                            for n in s.names { have[n]! -= 1 }
                        } else if s.names.count > 1, let left = s.names.first(where: { have[$0, default: 0] > 0 }) {
                            // The tagger gave half of the full name: the line's own half becomes the whole.
                            have[left]! -= 1
                            if let at = parts[p].names[i].firstIndex(of: left) { parts[p].names[i][at] = s.names.joined(separator: " ") }
                            else { parts[p].names[i].append(contentsOf: s.names.filter { $0 != left }) }
                        } else {
                            parts[p].names[i].append(s.names.joined(separator: " "))
                        }
                    }
                }
            }
        }

        /// Per cleaned spelling, how often the tagger called it each kind. book_graph.py:176 to 181.
        var kinds: [String: [NameHit.Kind: Int]] {
            var out: [String: [NameHit.Kind: Int]] = [:]
            for hs in tagged {
                for h in hs {
                    let n = Spelling.clean(h.name)
                    if !n.isEmpty { out[n, default: [:]][h.kind, default: 0] += 1 }
                }
            }
            return out
        }

        /// Steps 1 and 2: each chapter's people join the book's cast. book_graph.py:74 to 100.
        func cast() -> [Cluster] {
            var clusters: [Cluster] = []
            var history = Linker.History(alsoWords: alsoWords, families: families)
            /// The names each chapter's rules left out, with when they were said.
            var left: [(part: Int, name: String, times: [Double])] = []
            for (p, part) in parts.enumerated() where !part.lines.isEmpty {
                let kept = Linker.kept(lines: part.lines, names: part.names, history: history)
                var cnt = Tally(), times: [String: [Double]] = [:]
                for (i, names) in part.names.enumerated() {
                    for n in names.map(Spelling.clean) where !n.isEmpty {
                        cnt.add(n)
                        times[n, default: []].append(part.lines[i].start)
                    }
                }
                for g in kept {
                    let gsp = Tally(g.map { ($0, cnt[$0]) })
                    let lead = gsp.lead
                    let gnorm = Set(g.map(Spelling.norm))
                    let shared = clusters.filter { c in c.sp.keys.contains { gnorm.contains(Spelling.norm($0)) } }
                    let sound = clusters.filter { Spelling.sameSpelling(Spelling.core(lead).token, Spelling.core($0.sp.lead).token) }
                    let cands = (shared.isEmpty ? sound : shared).filter { !Spelling.familyClash(lead, $0.sp.mostCommon().map(\.0)) && !families.clash(g, $0.sp.keys) }
                    let gtimes = g.flatMap { times[$0] ?? [] }
                    let gsaid = g.flatMap { n in (times[n] ?? []).map { _ in n } }
                    if let first = cands.first {
                        var best = first, bestScore = -1.0
                        for c in cands {
                            let score = Double(g.reduce(0) { $0 + c.sp[$1] }) + Double(c.sp.total) * 1e-6
                            if score > bestScore { best = c; bestScore = score }
                        }
                        best.sp.update(gsp); best.chapters.insert(p); best.times += gtimes; best.said += gsaid
                    } else {
                        clusters.append(Cluster(sp: gsp, chapters: [p], times: gtimes, said: gsaid))
                    }
                }
                let held = Set(kept.flatMap { $0 })
                for n in cnt.keys where !held.contains(n) { left.append((p, n, times[n] ?? [])) }
                history.read(part.lines)
            }
            // Someone the book knows counts in a chapter that only names them in passing too, when no one else goes by that name.
            var holders: [String: [Cluster]] = [:]
            for c in clusters { for n in Set(c.sp.keys.map(Spelling.norm)) { holders[n, default: []].append(c) } }
            for l in left {
                guard let who = holders[Spelling.norm(l.name)], who.count == 1 else { continue }
                who[0].sp.add(l.name, l.times.count)
                who[0].chapters.insert(l.part)
                who[0].times += l.times
                who[0].said += l.times.map { _ in l.name }
            }
            return clusters
        }

        /// What only a person does, straight after the name.
        static let doing = #"(?:said|asked|told|thought|replied|answered|shouted|whispered|nodded|smiled|laughed|looked|turned|knew|saw|felt|heard|"#
            + #"says|asks|tells|thinks|replies|answers|shouts|whispers|nods|smiles|laughs|looks|turns|knows|sees|feels|hears)"#

        /// The people who do something a person does in one use in twenty or more, and twice at least: in the test books people are
        /// at 8% and up, places and companies under 4%. The tagger calls some of them places ("Ivana") or companies ("Baretski").
        func acting(_ clusters: [Cluster]) -> Set<ObjectIdentifier> {
            var owner: [String: ObjectIdentifier] = [:]
            for c in clusters { for n in c.sp.keys where Spelling.words(n).count == 1 && owner[n] == nil { owner[n] = ObjectIdentifier(c) } }
            if owner.isEmpty { return [] }
            let rx = Rx(#"\b("# + owner.keys.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }.map(Rx.escape).joined(separator: "|")
                + #")\b( "# + Book.doing + #"\b)?"#)
            var said: [ObjectIdentifier: Int] = [:], does: [ObjectIdentifier: Int] = [:]
            for part in parts {
                for line in part.lines {
                    for m in rx.groups(line.text) {
                        guard let c = owner[m[0]] else { continue }
                        said[c, default: 0] += 1
                        if !m[1].isEmpty { does[c, default: 0] += 1 }
                    }
                }
            }
            return Set(does.filter { $0.value >= 2 && 20 * $0.value >= said[$0.key, default: 0] }.keys)
        }

        /// Those who do what people do in one use in ten, speak or think twice, and whom nobody is in, at or from. A ship does the first alone. In sixteen novels people called places
        /// by the tagger are under 6% there, and places at 11% and up.
        func living(_ clusters: [Cluster]) -> Set<ObjectIdentifier> {
            var owner: [String: ObjectIdentifier] = [:]
            // Not by a slip: "London" said once in her line.
            for c in clusters { for n in c.sp.keys where Spelling.words(n).count == 1 && owner[n] == nil && 10 * c.sp[n] >= c.mentions { owner[n] = ObjectIdentifier(c) } }
            if owner.isEmpty { return [] }
            let rx = Rx(#"(?:\b([Ii]n|[Aa]t|[Nn]ear|[Ii]nto|[Ff]rom|[Tt]hrough|leave|left|quit|reached|said|asked|cried|replied|answered|exclaimed) )?\b("#
                + owner.keys.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }.map(Rx.escape).joined(separator: "|")
                + #")\b(?: (had|was|is|has|would|could|did|will|cried|"# + Book.doing + #")\b)?"#)
            var said: [ObjectIdentifier: Int] = [:], does: [ObjectIdentifier: Int] = [:], there: [ObjectIdentifier: Int] = [:], speaks: [ObjectIdentifier: Int] = [:]
            for part in parts {
                for line in part.lines {
                    for m in rx.groups(line.text) {
                        guard let c = owner[m[1]] else { continue }
                        said[c, default: 0] += 1
                        let after = ["said", "asked", "cried", "replied", "answered", "exclaimed"].contains(m[0])
                        if after || !m[2].isEmpty, !["", "had", "was", "is", "has", "would", "could", "did", "will"].contains(m[2]) || after { speaks[c, default: 0] += 1 }
                        if after || !m[2].isEmpty { does[c, default: 0] += 1 }
                        else if !m[0].isEmpty { there[c, default: 0] += 1 }
                    }
                }
            }
            let living = Set(said.filter { $0.value >= 10 && (speaks[$0.key] ?? 0) >= 2 && 10 * (does[$0.key] ?? 0) >= $0.value && ((there[$0.key] ?? 0) <= 1 || 100 * (there[$0.key] ?? 0) <= 6 * $0.value) }.keys)
            return living.union(titled(clusters))
        }

        /// Those said with "Mrs." or another title straight before one of their names, three times or more.
        func titled(_ clusters: [Cluster]) -> Set<ObjectIdentifier> {
            Set(clusters.filter { c in c.sp.keys.contains { n in Spelling.words(n).last.map { families.titledUses[$0] ?? 0 >= 3 && 10 * c.sp[n] >= c.mentions } ?? false } }.map { ObjectIdentifier($0) })
        }

        /// Takes out what the book says with "the" or "a" in front one time in five or more ("the Kazakh", "a Luger"): in the test
        /// books people sit near none, and things and nationalities at 28% and up.
        func dropThings(_ clusters: inout [Cluster]) {
            let lead = Dictionary(clusters.filter { !$0.narrator }.compactMap { c in Spelling.words(c.sp.lead).last.map { ($0, 0) } }, uniquingKeysWith: { a, _ in a })
            if lead.isEmpty { return }
            let rx = Rx(#"\b(?:([Tt]he|[Aa]n?) )?("# + lead.keys.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }.map(Rx.escape).joined(separator: "|") + #")\b"#)
            var said = lead, things = lead
            for part in parts {
                for line in part.lines {
                    for m in rx.groups(line.text) {
                        said[m[1], default: 0] += 1
                        if !m[0].isEmpty { things[m[1], default: 0] += 1 }
                    }
                }
            }
            clusters.removeAll { c in
                guard !c.narrator, let w = Spelling.words(c.sp.lead).last, let n = things[w], n >= 2 else { return false }
                return 5 * n >= said[w, default: 0]
            }
        }

        // book_graph.py:198 to 233. A chapter is in the first person when I/me/my come at least 20 times per 1,000 words
        // and at least 0.8 times as often as he/she; its "I" lines go to the name in the chapter title, else, in a book
        // told mostly in the first person, to an unnamed "The narrator".
        static let firstRx = Rx(#"\b(I|me|my|myself)\b"#)
        static let thirdRx = Rx(#"\b(she|her|he|him|his)\b"#, ignoreCase: true)
        static func firstPerson(_ lines: [StoryNames.Line]) -> Bool {
            let t = lines.map(\.text).joined(separator: " ")
            let w = max(1, Spelling.words(t).count)
            let fp = firstRx.count(t), tp = thirdRx.count(t)
            return 1000 * Double(fp) / Double(w) >= 20 && Double(fp) >= 0.8 * Double(tp)
        }

        // book_graph.py:206 to 214. The app reads the chapter title from the book's metadata ("Chapter 3. Charlie."), not the
        // spoken heading: of the first 3 capitalised words after "Chapter N" or a number, the first that is a cast spelling.
        static let headRx = Rx(#"^\s*(?:part \w+\.\s*)?(?:chapter \S+|prologue|epilogue|\d+)[.,]?\s*(.*)$"#, ignoreCase: true)
        static let titleWord = Rx("[A-Z][a-z]+")
        static func titleName(_ title: String, _ clusters: [Cluster]) -> (Cluster, String)? {
            guard let rest = headRx.groups(title).first?.first else { return nil }
            for w in titleWord.found(rest).prefix(3) {
                if let c = clusters.first(where: { $0.sp[w] > 0 }) { return (c, w) }
            }
            return nil
        }

        func narrators(_ clusters: inout [Cluster]) {
            let fpChapters = told.filter { Book.firstPerson(parts[$0].lines) }
            // Judged over chapters with lines on purpose: in a book heard in part, chapters not yet heard do not count.
            let mostlyFirst = Double(fpChapters.count) >= 0.5 * Double(told.count)
            var unnamed: Cluster?
            for p in fpChapters {
                let lines = parts[p].lines
                var c: Cluster
                if let (named, _) = Book.titleName(parts[p].title, clusters) {
                    c = named
                } else {
                    guard mostlyFirst else { continue }
                    if unnamed == nil {
                        let u = Cluster(sp: Tally(), chapters: [], times: [], said: [])
                        unnamed = u
                        clusters.append(u)
                    }
                    c = unnamed!
                }
                c.narrator = true
                c.narrated += lines.filter { Book.firstRx.search($0.text) }.map(\.start)
                c.chapters.insert(p)
                if c === unnamed && c.sp["Narrator"] == 0 {
                    // so it has a name to be found by
                    c.sp.add("Narrator")
                    c.times.append(lines[0].start)
                    c.said.append("Narrator")
                }
            }
        }
    }

    // book_graph.py:112 to 115. Nicknames that sound nothing like the name.
    static let nick: [String: String] = ["misha": "mikhail", "mischa": "mikhail", "mikhail": "mikhail", "mihail": "mikhail", "michael": "mikhail",
                                         "grisha": "grigory", "grigory": "grigory", "sasha": "alexander", "alexander": "alexander",
                                         "jack": "john", "john": "john"]
    static func sameNick(_ a: String, _ b: String) -> Bool {
        nick[a.lowercased(), default: a.lowercased()] == nick[b.lowercased(), default: b.lowercased()]
    }
    // book_graph.py:17. Russian men's names ending in -a.
    static let maleA: Set<String> = ["misha", "mischa", "grisha", "sasha", "pasha", "yasha", "kolya", "vanya", "petya", "volodya", "seryozha",
                                     "tolya", "dima", "vova", "lyosha", "alyosha", "kostya", "zhenya", "borya", "fedya", "mitya", "joshua", "luca"]

    /// A first name alone joins the surname it is clearly most often said with ("Misha Filitov"), unless that reads as
    /// a relative. book_graph.py:116 to 149.
    static func joinFirstNames(_ clusters: inout [Cluster], families: Families = Families()) {
        var fulls = Tally()
        for c in clusters { for (n, k) in c.sp.items { fulls.add(Spelling.norm(n), k) } }
        let fullWords = fulls.items.map { (Spelling.words($0.0), $0.1) }.filter { $0.0.count >= 2 }
        let singles = clusters.filter { Spelling.words($0.sp.lead).count == 1 }
        for a in singles.enumerated().sorted(by: { ($0.element.sp.total, $0.offset) < ($1.element.sp.total, $1.offset) }).map(\.element) {
            let lead = a.sp.lead, first = Spelling.norm(lead)
            if Spelling.isUpper(lead) { continue }
            let asFirst = fullWords.filter { $0.0[0] == first }.reduce(0) { $0 + $1.1 }
            let asLast = fullWords.filter { $0.0.last == first }.reduce(0) { $0 + $1.1 }
            if asFirst <= asLast { continue }
            var votes: [(Cluster, Int)] = []
            for (w, k) in fullWords where w[0] == first && w.last!.count >= 4 {
                // exact: "Lamaran" is not "Cameron"
                guard let b = clusters.first(where: { c in c.sp.keys.contains { Spelling.norm($0) == w.last! } }), b !== a, !families.clash([lead], b.sp.keys) else { continue }
                if let i = votes.firstIndex(where: { $0.0 === b }) { votes[i].1 += k } else { votes.append((b, k)) }
            }
            let ranked = votes.enumerated().sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }.map(\.element)
            guard let (b, top) = ranked.first, top >= 3, ranked.count < 2 || top >= 2 * ranked[1].1 else { continue }
            // a relative, not the same man: another first name said as often, or a woman's first name on a man's Russian surname
            var others = Tally()
            for (m, k) in b.sp.items {
                if let g = Spelling.given(m), !Spelling.titles.contains(g.lowercased()), !Spelling.sameFirst(g, lead),
                   !Spelling.sameSpelling(g, lead), !sameNick(g, lead) { others.add(g, k) }
            }
            let surname = Spelling.words(b.sp.lead).last ?? ""
            let woman = lead.lowercased().hasSuffix("a") && !maleA.contains(lead.lowercased()) && Spelling.masc.search(surname)
            if woman || (!others.isEmpty && others[others.lead] >= top) { continue }
            a.merge(into: b)
            clusters.removeAll { $0 === a }
        }
    }

    /// A surname kept apart in the early chapters joins the person a later chapter gave it to: most of its uses are spellings
    /// that person is also known by, only one person has them, and no first name says otherwise.
    static func joinSurnames(_ clusters: inout [Cluster], families: Families = Families()) {
        func givens(_ c: Cluster) -> [String] {
            c.sp.keys.compactMap(Spelling.given).filter { !Spelling.titles.contains($0.lowercased()) }
        }
        for a in clusters.enumerated().sorted(by: { ($0.element.sp.total, $0.offset) < ($1.element.sp.total, $1.offset) }).map(\.element) {
            if Spelling.words(a.sp.lead).count != 1 { continue }
            let hosts = clusters.filter { b in
                guard b !== a, b.sp.total >= a.sp.total else { return false }
                let shared = a.sp.keys.filter { b.sp[$0] > 0 }
                return shared.reduce(0) { $0 + b.sp[$1] } >= 3 && 2 * shared.reduce(0) { $0 + a.sp[$1] } >= a.sp.total
            }
            guard hosts.count == 1, let b = hosts.first, !families.clash(a.sp.keys, b.sp.keys) else { continue }
            let theirs = givens(b) + Spelling.words(b.sp.lead).prefix(1)
            if givens(a).contains(where: { g in !theirs.contains { Spelling.sameFirst(g, $0) || sameNick(g, $0) } }) { continue }
            a.merge(into: b)
            clusters.removeAll { $0 === a }
        }
    }

    /// A cut-off spelling ("Kuso", "Eyck") joins the one cluster in a shared chapter whose spelling it ends. book_graph.py:150 to 158.
    static func joinCutOffs(_ clusters: inout [Cluster]) {
        let particles: Set<String> = ["von", "van", "de", "di", "la", "le"]
        for a in clusters.enumerated().sorted(by: { ($0.element.sp.total, $0.offset) < ($1.element.sp.total, $1.offset) }).map(\.element) {
            let lead = Spelling.norm(a.sp.lead)
            if Spelling.words(lead).count != 1 || lead.count < 4 || a.sp.total > 5 { continue }
            let hosts = clusters.filter { c in
                c !== a && !c.chapters.isDisjoint(with: a.chapters) && c.sp.keys.contains { m in
                    let nm = Spelling.norm(m), ws = Spelling.words(m)
                    return nm.hasSuffix(lead) && nm != lead && (ws.count == 1 || particles.contains(ws[0].lowercased()))
                }
            }
            if hosts.count == 1 {
                a.merge(into: hosts[0])
                clusters.removeAll { $0 === a }
            }
        }
    }

    // book_graph.py:166
    static let kin: Set<String> = ["maman", "papa", "mum", "mom", "mother", "father", "dad", "daddy", "mummy", "grandmother", "grandfather", "granny",
                                   "sir", "madam", "monsieur", "madame"]
    static let capitals = Rx("^[A-Z]{2,5}$")
    // book_graph.py:192
    static let nation = Rx(#"^(french|france|russian?s?|russia|germans?|germany|english|british|americans?|america|japanese|"#
        + #"japs?|soviets?|chinese|scots(man)?|yanks?|italians?|belgians?|europeans?|afghans?)$"#, ignoreCase: true)

    /// Not people: family and address words on their own, acronyms, names the tagger mostly calls a place or an
    /// organisation, and nationalities. book_graph.py:165 to 196.
    static func dropNonPeople(_ clusters: inout [Cluster], kinds: [String: [NameHit.Kind: Int]], acting: Set<ObjectIdentifier> = [], living: Set<ObjectIdentifier> = [], surnames: Set<String> = []) {
        clusters.removeAll { c in c.sp.keys.allSatisfy { kin.contains($0.lowercased()) } }
        clusters.removeAll { c in
            if c.narrator { return false }
            if c.sp.keys.allSatisfy({ capitals.search($0) }) { return true }
            let tot = c.sp.keys.reduce(0) { $0 + (kinds[$1]?.values.reduce(0, +) ?? 0) }
            let non = c.sp.keys.reduce(0) { $0 + (kinds[$1]?[.place] ?? 0) + (kinds[$1]?[.organisation] ?? 0) }
            let places = c.sp.keys.reduce(0) { $0 + (kinds[$1]?[.place] ?? 0) }
            // "Lydia", whom the tagger knows as a country.
            if living.contains(ObjectIdentifier(c)), 2 * places > non || !c.titled.isEmpty || c.sp.keys.contains(where: { Families.calls[Spelling.words($0).first ?? ""] != nil && Spelling.words($0).count == 2 }) { return false }
            // "Nanny Bennet" is one of the family, whatever the tagger says.
            let whole = c.sp.items.filter { n, _ in let w = Spelling.words(n); return w.count >= 2 && surnames.contains(w[w.count - 1]) }.reduce(0) { $0 + $1.1 }
            if whole >= Families.fewest, 5 * whole >= c.mentions { return false }
            return tot > 0 && Double(non) > 0.5 * Double(tot) && !acting.contains(ObjectIdentifier(c))
        }
        clusters.removeAll { nation.search($0.sp.lead) }
    }
}

/// The name to show for a person's spellings: the commonest first name and surname said together ("Jack Ryan",
/// "Misha Filitov"), else the commonest spelling. Ties go to the more common spelling, then the first in alphabetical order.
public func displayName(_ spellings: [String: Int], narrator: Bool = false) -> String { displayName(spellings, narrator: narrator, titled: [:], of: [:]) }

/// Of someone some of whose uses of a surname have a title: `titled` of `all` their uses.
func displayName(_ spellings: [String: Int], narrator: Bool, titled: [String: Int], of all: [String: Int]) -> String {
    // The rare ones never decide it, and each surname is weighed against every other name.
    let ordered = spellings.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(60)
    let sp = Tally(ordered.map { ($0.key, $0.value) })
    return StoryPeople.display(titled.isEmpty ? sp : StoryPeople.called(sp, titled, of: all), narrator: narrator)
}

/// A spelling as it is written: "Mrs. Bennet" for the "Mrs Bennet" it is kept by.
public func writtenName(_ spelling: String) -> String { StoryPeople.dotted(spelling) }

extension StoryPeople {
    // book_graph.py:238 to 240
    static let patro = Rx(#"(vich|vitch|ovna|evna|ichna)$"#, ignoreCase: true)
    static let honor: Set<String> = ["monsieur", "madame", "mademoiselle", "madam", "mr", "mrs", "miss", "ms", "sir", "lady", "lord", "dr", "doctor",
                                     "herr", "frau", "senor", "senora", "uncle", "aunt", "tante", "old", "young", "little", "and", "the", "tell", "agent"]

    /// The surname is a last word of full names (all capitalised, without titles, honorifics or patronymics), scored by
    /// every time it is said, at least 3, in its commonest spelling; the first name must be said alone twice or more,
    /// or be in 3 or more full names. book_graph.py:241 to 262.
    static func display(_ sp: Tally, narrator: Bool) -> String {
        let name = bareName(sp, narrator: narrator), words = Spelling.words(name)
        // Of a family, he is "Mr. Bennet" where the book calls him so one time in four.
        if words.count == 1, sp["Mr \(name)"] > 0, 3 * sp["Mr \(name)"] >= sp[name] { return dotted("Mr \(name)") }
        // Nor is he Eliza, who was taken for him once or twice.
        if words.count == 2, sp["Mr \(words[1])"] > 3 * (sp[words[0]] + sp[name]) { return dotted("Mr \(words[1])") }
        return dotted(name)
    }

    /// "Mrs. Bennet" as it is written, from "Mrs Bennet" as it is kept.
    static func dotted(_ name: String) -> String {
        for t in ["Mr ", "Mrs "] where name.hasPrefix(t) { return t.dropLast() + ". " + name.dropFirst(t.count) }
        return name
    }

    private static func bareName(_ sp: Tally, narrator: Bool) -> String {
        if sp.isEmpty { return narrator ? "The narrator" : "" }
        if narrator && sp["Narrator"] > 0 { return "The narrator" }
        let multi: [([String], Int)] = sp.items.compactMap { s, k in
            let w = Spelling.words(s)
            guard w.count >= 2, w.allSatisfy({ $0.first?.isUppercase == true }), !Spelling.titles.contains(w[0].lowercased()),
                  !honor.contains(w[0].lowercased()), !patro.search(w[w.count - 1]) else { return nil }
            return (w, k)
        }
        let singles = sp.items.filter { Spelling.words($0.0).count == 1 && $0.0.count >= 3 }
        func single(_ s: String) -> Int { singles.first { $0.0 == s }?.1 ?? 0 }
        func sounds(_ a: String, _ b: String) -> Bool {
            a.lowercased() == b.lowercased() || (min(a.count, b.count) >= 5 && Spelling.sameSpelling(Spelling.core(a).token, b))
        }
        var sur = Tally()
        for (w, k) in multi { sur.add(w[w.count - 1], k) }
        for l in sur.keys { sur.add(l, singles.filter { sounds($0.0, l) }.reduce(0) { $0 + $1.1 }) }
        if sur.isEmpty || sur[sur.lead] < 3 { return sp.lead }
        let last = sur.lead
        var asLast = Tally()
        for (w, k) in multi { asLast.add(w[w.count - 1], k) }
        var spelling = last, best = single(last) + asLast[last]
        for (s, _) in singles where sounds(s, last) {
            let score = single(s) + asLast[s]
            if score > best { spelling = s; best = score }
        }
        var fn = Tally()
        for (w, k) in multi where sounds(w[w.count - 1], last) && w[0].count > 2 && !sounds(w[0], last) { fn.add(w[0], k) }
        let ok = fn.mostCommon().filter { single($0.0) >= 2 || $0.1 >= 3 }
        return ok.first.map { "\($0.0) \(spelling)" } ?? spelling
    }
}
