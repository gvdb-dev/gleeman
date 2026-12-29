import Foundation

/// Families: people who share a surname, told apart by the title the book gives them. "Mr. Bennet", "Mrs. Bennet" and
/// "Miss Bennet" are three. The surname alone stays with the man where there is one, as books use it, and every use of his is kept
/// by it, so whatever the listener fixed by it is still his.
struct Families {
    enum Call: CaseIterable { case man, wife, miss }

    struct Family {
        /// Who the surname alone is.
        var bare: Call
        /// Those told apart from them.
        var apart: Set<Call> = []
        /// The women whose first names are said with it.
        var women: [String] = []
        /// Written before the surname, as said, for whoever has it alone.
        var titles: Set<String> = []
    }

    static let calls: [String: Call] = ["Mr": .man, "Mister": .man, "Sir": .man, "Lord": .man, "Monsieur": .man,
                                        "Mrs": .wife, "Missus": .wife, "Lady": .wife, "Madame": .wife, "Miss": .miss, "Mademoiselle": .miss]
    /// "Miss Bennet", and not the start of "Miss Elizabeth Bennet", "Miss Bennet-Hill" or "Miss Bennet de Hill".
    static let titled = Rx(#"\b("# + calls.keys.sorted { $0.count > $1.count }.joined(separator: "|") + #")\.? ([A-Z][A-Za-z]{2,})\b(?! [A-Z][a-z]|-[A-Za-z]| (?:de|della|del|der|den|di|du|la|le|van|von)\b)"#)
    /// A name, with what is said after it in its sentence.
    static let pronoun = Rx(#"^[^.!?;"\u201C\u201D]{0,70}?\b(his|himself|her|hers|herself)\b"#)
    /// A title said this often is someone. Under it, it can be a slip of the ear.
    static let fewest = 3

    private(set) var families: [String: Family] = [:]
    /// Which of the names of these families are men's and which women's.
    private(set) var isMan: [String: Bool] = [:]

    /// How often each name has a title straight before it.
    private(set) var titledUses: [String: Int] = [:]

    init() {}

    init(lines: [StoryNames.Line], names: [[String]]) {
        var said: [String: [Call: Int]] = [:], titles: [String: Set<String>] = [:]
        for l in lines {
            for g in Self.titled.groups(l.text) {
                guard let c = Self.calls[g[0]] else { continue }
                said[g[1], default: [:]][c, default: 0] += 1
                titledUses[g[1], default: 0] += 1
                if c == .man { titles[g[1], default: []].insert(g[0]) }
            }
        }
        let could = said.filter { ($0.value[.wife] ?? 0) >= Self.fewest || ($0.value[.miss] ?? 0) >= Self.fewest }
        if could.isEmpty { return }
        // The first names said with each surname.
        var firsts: [String: Tally] = [:]
        for n in names.joined() {
            let w = Spelling.words(Spelling.clean(n))
            guard w.count == 2, could[w[1]] != nil, Self.calls[w[0]] == nil, Book.knownShape.search(w[0]) else { continue }
            firsts[w[1], default: Tally()].add(w[0])
        }
        let men = Self.men(Set(firsts.values.flatMap(\.keys)), surnames: Set(could.keys), lines: lines)
        // In order, since a name can be a first name in one family and the surname of another.
        for (surname, calls) in could.sorted(by: { $0.key < $1.key }) {
            let wife = calls[.wife] ?? 0, miss = calls[.miss] ?? 0
            var family: Family
            if (calls[.man] ?? 0) >= 2 || men[surname] == true {
                family = Family(bare: .man)
                if wife >= Self.fewest { family.apart.insert(.wife) }
                if miss >= Self.fewest { family.apart.insert(.miss) }
            } else if wife >= Self.fewest, miss >= Self.fewest {
                // The surname alone is the one said most.
                family = Family(bare: wife >= miss ? .wife : .miss)
                family.apart = [.wife, .miss]
            } else {
                // One woman, called by her surname and by her title.
                continue
            }
            family.titles = titles[surname] ?? []
            isMan[surname] = family.bare == .man
            for f in firsts[surname]?.keys ?? [] {
                guard let man = men[f] else { continue }
                isMan[f] = man
                if !man, !family.women.contains(where: { Spelling.sameFirst($0, f) }) { family.women.append(f) }
            }
            families[surname] = family
        }
    }

    typealias Book = StoryPeople.Book

    /// Whether each of these names is a man's, by "his" and "her" after it in its sentence, and "Miss" before a first name. Only those it is
    /// plain of. In ten novels every woman had "her" at least twice as often as "his", and no man did; "he" and "she" are as often someone else.
    static func men(_ firsts: Set<String>, surnames: Set<String>, lines: [StoryNames.Line]) -> [String: Bool] {
        let names = firsts.union(surnames)
        if names.isEmpty { return [:] }
        let rx = Rx(#"(?:\b([A-Z][a-z]+)\.? )?\b("# + names.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }.map(Rx.escape).joined(separator: "|") + #")\b"#)
        var he: [String: Int] = [:], she: [String: Int] = [:]
        for l in lines {
            let ns = l.text as NSString
            for m in rx.re.matches(in: l.text, range: NSRange(location: 0, length: ns.length)) {
                let name = ns.substring(with: m.range(at: 2)), title = m.range(at: 1).location == NSNotFound ? "" : ns.substring(with: m.range(at: 1))
                if let c = calls[title] {
                    // "Miss Jane" is a woman, but "Mrs. Lovell Mingott" has her husband's name, and "Mrs. Bennet" says nothing of who is called Bennet.
                    if firsts.contains(name), title != "Mrs", title != "Madame" { if c == .man { he[name, default: 0] += 1 } else { she[name, default: 0] += 1 } }
                    continue
                }
                let from = m.range.location + m.range.length
                let rest = ns.substring(with: NSRange(location: from, length: min(90, ns.length - from)))
                guard let p = pronoun.groups(rest).first?.first else { continue }
                if p.hasPrefix("hi") { he[name, default: 0] += 1 } else { she[name, default: 0] += 1 }
            }
        }
        var out: [String: Bool] = [:]
        for n in names {
            let h = he[n] ?? 0, s = she[n] ?? 0
            if s >= 3, s >= 2 * h { out[n] = false } else if h >= 3, h >= s { out[n] = true }
        }
        return out
    }

    /// Whether one of these is a man and the other a woman of the same families.
    func clash(_ a: [String], _ b: [String]) -> Bool {
        if families.isEmpty { return false }
        func men(_ names: [String]) -> Set<Bool> {
            Set(names.compactMap { n in
                let w = Spelling.words(n)
                guard let first = w.first, let last = w.last else { return nil }
                return w.count == 1 ? isMan[first] : families[last] != nil ? isMan[first] : nil
            })
        }
        let x = men(a), y = men(b)
        return !x.isEmpty && !y.isEmpty && x.isDisjoint(with: y)
    }

    /// Someone told apart by a title: how they are said, and in which lines.
    struct Apart {
        var surname: String, call: Call
        var said: [(spelling: String, line: Int)] = []
    }

    /// Takes the titled uses of those told apart out of the names of each line.
    func takeApart(lines: [StoryNames.Line], names: inout [[String]]) -> [Apart] {
        if families.isEmpty { return [] }
        var out: [String: [Call: Apart]] = [:]
        for (i, l) in lines.enumerated() {
            let titles = Self.titled.groups(l.text)
            if titles.isEmpty { continue }
            // Words with no pause in them are one long line: its names are looked through once.
            var at: [String: [Int]] = [:], have: [String: Int] = [:], gone = Set<Int>()
            for (k, n) in names[i].enumerated().reversed() {
                let clean = Spelling.clean(n)
                at[clean, default: []].append(k)
                if let last = Spelling.words(clean).last { have[last, default: 0] += 1 }
            }
            var his: [String: Int] = [:]
            for g in titles {
                guard let family = families[g[1]], let c = Self.calls[g[0]] else { continue }
                if family.apart.contains(c) {
                    let spelling = g.joined(separator: " ")
                    out[g[1], default: [:]][c, default: Apart(surname: g[1], call: c)].said.append((spelling, i))
                    let bare = at[g[1]]?.last ?? .max, full = at[spelling]?.last ?? .max
                    if min(bare, full) == .max { continue }
                    at[bare < full ? g[1] : spelling]?.removeLast()
                    gone.insert(min(bare, full))
                    have[g[1], default: 0] -= 1
                } else if c == family.bare {
                    his[g[1], default: 0] += 1
                }
            }
            if !gone.isEmpty { names[i] = names[i].indices.filter { !gone.contains($0) }.map { names[i][$0] } }
            // The tagger misses some: each use with his own title is his.
            for (surname, uses) in his.sorted(by: { $0.key < $1.key }) where uses > have[surname, default: 0] {
                names[i] += Array(repeating: surname, count: uses - have[surname, default: 0])
            }
        }
        return out.sorted { $0.key < $1.key }.flatMap { _, calls in Call.allCases.compactMap { calls[$0] } }
    }

    /// Whose "Miss Quill" is, of the Quills. Nil for another name.
    static func call(_ spelling: String, _ surname: String) -> Call? {
        let w = Spelling.words(spelling)
        return w.count == 2 && w[1] == surname ? calls[w[0]] : nil
    }

    /// How often each title is said before a surname that is his, line by line.
    func titles(in line: String) -> [(surname: String, spelling: String)] {
        Self.titled.groups(line).compactMap { g in
            guard let family = families[g[1]], Self.calls[g[0]] == family.bare, !family.apart.contains(family.bare) else { return nil }
            return (g[1], g.joined(separator: " "))
        }
    }
}

extension StoryPeople {
    /// Those told apart by a title, put beside the others. The one woman of the family whose first name the book gives is
    /// Miss Bennet, or Mrs. where there is no Miss, unless the two are said together.
    static func addApart(_ clusters: inout [Cluster], _ apart: [(who: Families.Apart, chapters: Set<Int>)], families: Families, lines: [StoryNames.Line]) {
        for (who, chapters) in apart {
            let new = Cluster(sp: Tally(who.said.map { ($0.spelling, 1) }), chapters: chapters, times: who.said.map { lines[$0.line].start }, said: who.said.map(\.spelling))
            let family = families.families[who.surname]!
            if family.women.count == 1, who.call == .miss || !family.apart.contains(.miss), let first = family.women.first,
               // A wife the book calls mostly by her title is as likely the mother of the one with a first name.
               who.call == .miss || clusters.contains(where: { $0.sp[first] >= who.said.count }) {
                let title = Rx(#"\b\#(who.said[0].spelling.split(separator: " ")[0])\.? \#(who.surname)\b"#), her = Rx(#"\b\#(first)\b"#)
                let together = Set(who.said.map(\.line)).reduce(0) { n, l in
                    // Sentence by sentence, without the dot of the title.
                    n + title.replace(lines[l].text, with: "\u{1}").split(whereSeparator: { ".!?;".contains($0) }).count { $0.contains("\u{1}") && her.search(String($0)) }
                }
                if together < 2 || 20 * together < who.said.count, let her = clusters.first(where: { c in c.sp[first] > 0 && c.sp.keys.allSatisfy { !families.clash([$0], [first]) } }) {
                    new.merge(into: her)
                    continue
                }
            }
            clusters.append(new)
        }
        // Of two women, the one who is mostly meant by the surname has it, where nobody else does.
        for (surname, family) in families.families where family.bare != .man && !clusters.contains(where: { $0.sp[surname] > 0 }) {
            guard let c = clusters.first(where: { c in c.said.contains { Families.call($0, surname) == family.bare } }) else { continue }
            for i in c.said.indices where Families.call(c.said[i], surname) == family.bare {
                c.titled[c.said[i], default: 0] += 1
                c.said[i] = surname
            }
            c.sp = Tally(c.said.map { ($0, 1) })
        }
        if families.families.isEmpty { return }
        // A use or two of his that went to someone else in the family are his: one spelling is one person's.
        for surname in families.families.keys.sorted() {
            let have = clusters.filter { $0.sp[surname] > 0 }
            guard have.count > 1, let his = have.max(by: { $0.sp[surname] < $1.sp[surname] }) else { continue }
            for c in have where c !== his && 5 * c.sp[surname] <= his.sp[surname] {
                let gone = c.said.indices.filter { c.said[$0] == surname }
                his.times += gone.map { c.times[$0] }
                his.said += gone.map { _ in surname }
                for i in gone.reversed() { c.times.remove(at: i); c.said.remove(at: i) }
                his.sp = Tally(his.said.map { ($0, 1) })
                c.sp = Tally(c.said.map { ($0, 1) })
                if c.said.isEmpty { his.chapters.formUnion(c.chapters) }
            }
        }
        clusters.removeAll { $0.said.isEmpty && !$0.narrator }
        // How often he is "Mr Bennet".
        var titled: [Double: [String: [String]]] = [:]
        for l in lines { for t in families.titles(in: l.text).reversed() { titled[l.start, default: [:]][t.surname, default: []].append(t.spelling) } }
        for c in clusters {
            for i in c.said.indices {
                if let title = titled[c.times[i]]?[c.said[i]]?.popLast() { c.titled[title, default: 0] += 1 }
            }
        }
    }

    /// These uses with those of a surname that have a title taken as said with it, by their share of all that person's.
    static func called(_ sp: Tally, _ titled: [String: Int], of all: [String: Int]) -> Tally {
        var with: [(String, Int)] = [], left = sp.counts
        for (name, uses) in titled.sorted(by: { $0.key < $1.key }) {
            guard let surname = Spelling.words(name).last, sp[surname] > 0 else { continue }
            let have = sp[surname], whole = max(uses, all[surname] ?? 0, 1)
            var n = Int((Double(have) * Double(uses) / Double(whole)).rounded())
            // One use in four is what makes him "Mr.": the same from the first one heard to the last.
            n = 4 * uses >= whole ? max(n, (have + 3) / 4) : min(n, (have - 1) / 4)
            n = min(left[surname] ?? 0, n)
            left[surname, default: 0] -= n
            with.append((name, n))
        }
        return Tally((sp.items.map { ($0.0, left[$0.0] ?? 0) } + with).filter { $0.1 > 0 })
    }
}
