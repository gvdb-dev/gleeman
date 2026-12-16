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
    /// True when `name` is one the listener typed (`CastEdits`). Not kept in the file.
    public var typedName = false
    /// The spellings the name is made from, when not all of them: a merged person is named from the one picked. Not kept.
    public var nameFrom: [String]?

    public init(id: Int, name: String, spellings: [String: Int], mentions: [Double], narrator: Bool, narrated: [Double], mentionSpellings: [String] = []) {
        self.id = id
        self.name = name
        self.spellings = spellings
        self.mentions = mentions
        self.narrator = narrator
        self.narrated = narrated
        self.mentionSpellings = mentionSpellings
    }

    private enum CodingKeys: String, CodingKey { case id, name, spellings, mentions, narrator, narrated, mentionSpellings }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        spellings = try c.decode([String: Int].self, forKey: .spellings)
        mentions = try c.decode([Double].self, forKey: .mentions)
        narrator = try c.decode(Bool.self, forKey: .narrator)
        narrated = try c.decode([Double].self, forKey: .narrated)
        mentionSpellings = try c.decodeIfPresent([String].self, forKey: .mentionSpellings) ?? []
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
        var clusters = book.cast()
        joinFirstNames(&clusters)
        joinCutOffs(&clusters)
        dropNonPeople(&clusters, kinds: book.kinds)
        book.narrators(&clusters)
        clusters.sort { $0.rank > $1.rank }
        return clusters.enumerated().map { i, c in
            // Sorted by time, then spelling, so each mention keeps its spelling beside it.
            let said = zip(c.times, c.said).sorted { ($0.0, $0.1) < ($1.0, $1.1) }
            return Person(id: i + 1, name: display(c.sp, narrator: c.narrator), spellings: c.sp.counts, mentions: said.map(\.0),
                          narrator: c.narrator, narrated: c.narrated.sorted(), mentionSpellings: said.map(\.1))
        }
    }

    /// A person forming over the book: spellings with their counts, the chapters they are in, and when they are said.
    final class Cluster {
        var sp: Tally
        var chapters: Set<Int>
        var times: [Double]
        /// The spelling said at each of `times`.
        var said: [String]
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

        // book_graph.py:47 to 72. A single word tagged as a person 3 or more times is a known name; each capitalised use
        // of it that is not the first word of a sentence, nor right after an opening quote or bracket, counts too.
        // A sentence ends with ".", "!", "?" or "…"; the first word of a line counts as a sentence start.
        static let knownShape = Rx(#"^[A-Z][a-z]{2,}$"#)
        static let notAfter: Set<Character> = [".", "!", "?", "\u{2026}", "\"", "\u{201C}", "\u{2018}", "("]

        mutating func propagate() {
            var counts: [String: Int] = [:]
            for hs in tagged { for h in hs where h.kind == .person && Book.knownShape.search(h.name) { counts[h.name, default: 0] += 1 } }
            let known = counts.filter { $0.value >= 3 }.keys.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
            if known.isEmpty { return }
            let rx = Rx(#"\b("# + known.map(Rx.escape).joined(separator: "|") + #")\b"#)
            for p in parts.indices {
                for i in parts[p].lines.indices {
                    let text = parts[p].lines[i].text
                    let have = parts[p].names[i]
                    for m in rx.matches(text) {
                        let before = text[..<m.range.lowerBound].reversed().drop { $0.isWhitespace }
                        guard let end = before.first, !Book.notAfter.contains(end) else { continue }
                        if have.contains(where: { Spelling.words($0).contains(m.group) }) { continue }
                        parts[p].names[i].append(m.group)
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
            var history = Linker.History()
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
                    let cands = (shared.isEmpty ? sound : shared).filter { !Spelling.familyClash(lead, $0.sp.mostCommon().map(\.0)) }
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
                history.read(part.lines)
            }
            return clusters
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
    static func joinFirstNames(_ clusters: inout [Cluster]) {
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
                guard let b = clusters.first(where: { c in c.sp.keys.contains { Spelling.norm($0) == w.last! } }), b !== a else { continue }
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
    static func dropNonPeople(_ clusters: inout [Cluster], kinds: [String: [NameHit.Kind: Int]]) {
        clusters.removeAll { c in c.sp.keys.allSatisfy { kin.contains($0.lowercased()) } }
        clusters.removeAll { c in
            if c.narrator { return false }
            if c.sp.keys.allSatisfy({ capitals.search($0) }) { return true }
            let tot = c.sp.keys.reduce(0) { $0 + (kinds[$1]?.values.reduce(0, +) ?? 0) }
            let non = c.sp.keys.reduce(0) { $0 + (kinds[$1]?[.place] ?? 0) + (kinds[$1]?[.organisation] ?? 0) }
            return tot > 0 && Double(non) > 0.5 * Double(tot)
        }
        clusters.removeAll { nation.search($0.sp.lead) }
    }
}

/// The name to show for a person's spellings: the commonest first name and surname said together ("Jack Ryan",
/// "Misha Filitov"), else the commonest spelling. Ties go to the more common spelling, then the first in alphabetical order.
public func displayName(_ spellings: [String: Int], narrator: Bool = false) -> String {
    let ordered = spellings.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
    return StoryPeople.display(Tally(ordered.map { ($0.key, $0.value) }), narrator: narrator)
}

extension StoryPeople {
    // book_graph.py:238 to 240
    static let patro = Rx(#"(vich|vitch|ovna|evna|ichna)$"#, ignoreCase: true)
    static let honor: Set<String> = ["monsieur", "madame", "mademoiselle", "madam", "mr", "mrs", "miss", "ms", "sir", "lady", "lord", "dr", "doctor",
                                     "herr", "frau", "senor", "senora", "uncle", "aunt", "tante", "old", "young", "little", "and", "the", "tell", "agent"]

    /// The surname is a last word of full names (all capitalised, without titles, honorifics or patronymics), scored by
    /// every time it is said, at least 3, in its commonest spelling; the first name must be said alone twice or more,
    /// or be in 3 or more full names. book_graph.py:241 to 262.
    static func display(_ sp: Tally, narrator: Bool) -> String {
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
