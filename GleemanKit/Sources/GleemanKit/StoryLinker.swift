import Foundation

/// One chapter's names grouped into people: a port of `linker.py`'s `run` (lines 81 to 158) with the speaker veto on,
/// as `book_graph.py` calls it. The book so far is carried in `Linker.History`.
enum Linker {
    /// What the bigram and family rules read from the chapters before: full-name pairs and feminine surname forms.
    struct History {
        var caps: [(String, String)] = []
        var fem: Set<String> = []
        /// Names that are plain words too: after a name they are the word ("Cameron rose").
        var alsoWords: Set<String> = []
        var families = Families()

        // linker.py:125 and 142
        static let capsRx = Rx(#"(?<![.!?] )(?<!^)\b([A-Z][a-z]{2,}) ([A-Z][a-z]{3,})\b"#)
        static let femRx = Rx(#"\b[A-Z][a-z]{3,}(?:ova|eva)\b"#)

        mutating func read(_ lines: [StoryNames.Line]) {
            for l in lines {
                caps += History.capsRx.groups(l.text).filter { !alsoWords.contains($0[1]) }.map { ($0[0], $0[1]) }
                fem.formUnion(History.femRx.found(l.text))
            }
        }
    }

    private struct Pair: Hashable {
        let a: Int, b: Int
        init(_ x: Int, _ y: Int) { a = min(x, y); b = max(x, y) }
    }

    /// Scenes: runs of lines with no pause of 2.5 s or more. graph.py:51.
    static func scenes(_ lines: [StoryNames.Line], gap: Double = 2.5) -> [Int] {
        var scene = 0, out: [Int] = []
        for i in lines.indices {
            if i > 0 && lines[i].start - lines[i - 1].end >= gap { scene += 1 }
            out.append(scene)
        }
        return out
    }

    /// The person groups kept in this chapter (seen twice or more, and acting like a person), each a list of spellings.
    /// `names` holds each line's names as the tagger gave them. `history` is the book before this chapter.
    static func kept(lines: [StoryNames.Line], names: [[String]], history: History) -> [[String]] {
        let text = lines.map(\.text).joined(separator: " ")
        let sceneOf = scenes(lines)
        var agencies: [String: Int] = [:]
        func agency(_ n: String) -> Int {
            if let a = agencies[n] { return a }
            let a = Spelling.agency(n, text)
            agencies[n] = a
            return a
        }
        func last(_ n: String) -> String { Spelling.words(n).last ?? n }
        var compiled: [String: Rx] = [:]
        func rx(_ pattern: String) -> Rx {
            if let r = compiled[pattern] { return r }
            let r = Rx(pattern)
            compiled[pattern] = r
            return r
        }

        // linker.py:85, 86
        let mentions = names.map { $0.map(Spelling.clean).filter { $0.first?.isUppercase == true } }
        var cnt = Tally()
        for ms in mentions { for n in ms where !Spelling.institution.search(n) { cnt.add(n) } }

        // rule 2: spelling groups, each compared with the group's commonest spelling, and the family rule (linker.py:90 to 102)
        var groups: [[String]] = []
        let singles = cnt.keys.filter { Spelling.words($0).count == 1 }
        let order = cnt.mostCommon().map(\.0)
        let late = order.filter { n in Spelling.given(n).map { f in singles.contains { Spelling.sameFirst(f, $0) } } ?? false }
        let lateSet = Set(late)
        for n in order.filter({ !lateSet.contains($0) }) + late {
            let c = Spelling.core(n).token
            if let f = Spelling.given(n),
               let home = groups.firstIndex(where: { Spelling.words($0[0]).count == 1 && Spelling.sameFirst(f, $0[0]) }) {
                groups[home].append(n)
                continue
            }
            if let g = groups.firstIndex(where: { Spelling.sameSpelling(c, Spelling.core($0[0]).token) && !Spelling.familyClash(n, $0) && !history.families.clash([n], $0) }) {
                groups[g].append(n)
            } else {
                groups.append([n])
            }
        }
        var gid: [String: Int] = [:]
        for (i, g) in groups.enumerated() { for n in g { gid[n] = i } }

        // rule 1: veto between groups named together, or speaking in one scene (linker.py:105 to 121)
        var veto = Set<Pair>()
        let spellings = groups.flatMap { $0 }.sorted { $0.count > $1.count }
        let escaped = Dictionary(spellings.map { ($0, Rx.escape($0)) }, uniquingKeysWith: { a, _ in a })
        for l in lines {
            let s = l.text
            let here = spellings.filter { s.contains($0) && rx(#"\b\#(escaped[$0]!)\b"#).search(s) }
            for a in here {
                for b in here where a != b && gid[a] != gid[b] {
                    let pair = rx(#"\b\#(escaped[a]!)\b,? (?:and|or|told|tells|asked|asks|said to|says to|to|at|with|and then) (?:\w+ )?\#(escaped[b]!)\b"#)
                    if pair.search(s) { veto.insert(Pair(gid[a]!, gid[b]!)) }
                }
            }
        }
        var speakers: [Int: [Int]] = [:]
        for (i, l) in lines.enumerated() {
            for n in spellings where l.text.contains(n) {
                let e = escaped[n]!
                if rx(#"\b\#(e),? (?:said|asked|replied|answered|told|says|asks|replies|answers|tells)\b|\b(?:said|asked|replied|says|asks|replies) \#(e)\b"#).search(l.text) {
                    if !(speakers[sceneOf[i]]?.contains(gid[n]!) ?? false) { speakers[sceneOf[i], default: []].append(gid[n]!) }
                }
            }
        }
        for g in speakers.values {
            for x in g.indices { for y in g.indices where x < y { veto.insert(Pair(g[x], g[y])) } }
        }

        // rule 3: full-name bigrams in the book so far join a first-name group to its surname group (linker.py:123 to 151)
        var here = History(alsoWords: history.alsoWords)
        here.read(lines)
        let caps = history.caps + here.caps
        let fem = history.fem.union(here.fem)
        func personish(_ g: [String]) -> Bool { g.reduce(0) { $0 + cnt[$1] } >= 2 && g.reduce(0) { $0 + agency(last($1)) } >= 1 }
        let personishGroups = Set(groups.indices.filter { personish(groups[$0]) })
        var found: [String: Int?] = [:]
        func find(_ tok: String) -> Int? {
            if let f = found[tok] { return f }
            // Heard differently, a name keeps its first sound: "Galavko" is Golovko, and "Lamaron" is not Cameron.
            let f = groups.firstIndex { g in
                let core = Spelling.core(g[0]).token
                return (Spelling.sameSpelling(tok, core) && Spelling.sound(tok).first == Spelling.sound(core).first) || g.contains { tok == Spelling.words($0).first }
            }
            found[tok] = f
            return f
        }
        var firsts: [Int: Set<Int>] = [:]
        for (f, s) in caps {
            if let gf = find(f), let gs = find(s), gf != gs, personishGroups.contains(gf), personishGroups.contains(gs), !history.families.clash(groups[gf], groups[gs]) {
                firsts[gf, default: []].insert(gs)
            }
        }
        var parent = Array(groups.indices)
        func root(_ x: Int) -> Int {
            var x = x
            while parent[x] != x { x = parent[x] }
            return x
        }
        // family rule: a surname two first names point to is a family; a feminine form beside it is a second member
        var claims: [Int: Int] = [:]
        for ss in firsts.values { for gs in ss { claims[gs, default: 0] += 1 } }
        for (i, g) in groups.enumerated() {
            let family = g.contains { n in
                let s = last(n)
                return Spelling.masc.search(s) && fem.contains { Spelling.sameSpelling(String($0.dropLast()), s) }
            }
            if family { claims[i, default: 0] += 1 }
        }
        for (gf, ss) in firsts.sorted(by: { $0.key < $1.key }) where ss.count == 1 {
            let gs = ss.first!
            if claims[gs, default: 0] > 1 { continue }
            let onlyFirstNames = groups[gf].allSatisfy { Spelling.words($0).count == 1 || Spelling.core($0).kind == "first" }
            if onlyFirstNames && !veto.contains(Pair(gf, gs)) { parent[root(gf)] = root(gs) }
        }
        var finalOrder: [Int] = [], final: [Int: [String]] = [:]
        for (i, g) in groups.enumerated() {
            let r = root(i)
            if final[r] == nil { finalOrder.append(r) }
            final[r, default: []] += g
        }

        // people after merging: seen twice or more, and acting like a person (linker.py:156)
        return finalOrder.map { final[$0]! }.filter { personish($0) }
    }
}
