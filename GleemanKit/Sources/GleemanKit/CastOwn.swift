import Foundation

/// A name the listener kept while listening, with the place at the press.
public struct CastKept: Codable, Hashable, Sendable {
    public var at: Double
    public var spelling: String
}

/// A line the listener put right: these mentions are someone else's, or no one's when `to` is nil.
public struct CastLineFix: Codable, Hashable, Sendable {
    public var times: [Double]
    /// The spelling said at each time, before the fix.
    public var said: [String]
    public var to: String?
    /// The kept places that go with the line.
    public var kept: [CastKept] = []
}

/// What a join or split changed besides itself.
struct CastReplaced: Codable, Equatable, Sendable {
    struct Part: Codable, Equatable, Sendable {
        var names: [String: String] = [:]
        var merged: [[String]] = []
        var split: [[String]] = []
        var namedFrom: [[String]] = []
    }
    var gone = Part()
    var added = Part()
}

/// What one person is to another, as the listener says.
public enum CastTieKind: String, Codable, Sendable, CaseIterable {
    case friend, married, partner, parent, child, sibling, niece, aunt, worksFor, boss, worksWith, against
    case leadsTo, comesFrom, exampleOf, shownBy, partOf, includes, standsFor, seenIn
    case feels, feltBy, wants, wantedBy, fears, fearedBy, owns, ownedBy, livesIn, livesHere, worksIn, worksHere

    /// The ones offered. The two left out are the other sides of "niece or nephew" and "works for".
    public static let offered: [CastTieKind] = [.friend, .married, .partner, .parent, .child, .sibling, .niece, .worksFor, .worksWith, .against]

    /// The ones offered for what `a` is to `b`, read with the person first and the idea last (`rank`).
    public static func offered(_ a: MapKind, _ b: MapKind) -> [CastTieKind] {
        switch (a, b) {
        case (.person, .person): offered
        case (.person, .idea): [.feels, .wants, .fears, .standsFor, .against]
        case (.person, .thing): [.owns, .wants, .fears, .standsFor]
        case (.person, .place): [.livesIn, .worksIn, .wants, .fears, .standsFor]
        default: [.leadsTo, .comesFrom, .against, .exampleOf, .partOf, .standsFor]
        }
    }

    /// Says it all without the other's name: "Lives here".
    var alone: Bool { self == .livesHere || self == .worksHere }

    /// On a button.
    public var title: String {
        switch self {
        case .friend: "Friend"
        case .married: "Married to"
        case .partner: "Partner"
        case .parent: "Parent"
        case .child: "Child"
        case .sibling: "Sibling"
        case .niece: "Niece or nephew"
        case .aunt: "Aunt or uncle"
        case .worksFor: "Works for"
        case .boss: "Boss"
        case .worksWith: "Works with"
        case .against: "Against"
        case .leadsTo: "Leads to"
        case .comesFrom: "Comes from"
        case .exampleOf: "Example of"
        case .shownBy: "Shown by"
        case .partOf: "Part of"
        case .includes: "Includes"
        case .standsFor: "Stands for"
        case .seenIn: "Seen in"
        case .feels: "Feels"
        case .feltBy: "Felt by"
        case .wants: "Wants"
        case .wantedBy: "Wanted by"
        case .fears: "Fears"
        case .fearedBy: "Feared by"
        case .owns: "Owns"
        case .ownedBy: "Owned by"
        case .livesIn: "Lives in"
        case .livesHere: "Lives here"
        case .worksIn: "Works in"
        case .worksHere: "Works here"
        }
    }

    /// Before the other person's name: "niece or nephew of" Brandt.
    public var label: String {
        switch self {
        case .friend, .partner, .parent, .child, .sibling, .niece, .aunt, .boss: title.lowercased() + " of"
        default: title.lowercased()
        }
    }

    /// The same link from the other side.
    public var other: CastTieKind {
        switch self {
        case .parent: .child
        case .child: .parent
        case .niece: .aunt
        case .aunt: .niece
        case .worksFor: .boss
        case .boss: .worksFor
        case .leadsTo: .comesFrom
        case .comesFrom: .leadsTo
        case .exampleOf: .shownBy
        case .shownBy: .exampleOf
        case .partOf: .includes
        case .includes: .partOf
        case .standsFor: .seenIn
        case .seenIn: .standsFor
        case .feels: .feltBy
        case .feltBy: .feels
        case .wants: .wantedBy
        case .wantedBy: .wants
        case .fears: .fearedBy
        case .fearedBy: .fears
        case .owns: .ownedBy
        case .ownedBy: .owns
        case .livesIn: .livesHere
        case .livesHere: .livesIn
        case .worksIn: .worksHere
        case .worksHere: .worksIn
        default: self
        }
    }
}

/// A link the listener named: the person with spelling `a` is `kind` (or, in their own words, `word`) to the one with `b`.
public struct CastTie: Codable, Hashable, Sendable {
    public var a: String
    public var b: String
    public var kind: CastTieKind?
    public var word: String
    /// With neither kind nor word: the link of the Mac's map that the listener took away. One told later still comes.
    var taken: String?
}

extension CastTie {
    /// A kind only a newer app has is kept as words, so the file still reads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let said = try c.decodeIfPresent(String.self, forKey: .kind), word = try c.decodeIfPresent(String.self, forKey: .word) ?? ""
        self.init(a: try c.decode(String.self, forKey: .a), b: try c.decode(String.self, forKey: .b), kind: said.flatMap(CastTieKind.init), word: word,
                  taken: try c.decodeIfPresent(String.self, forKey: .taken))
        if kind == nil, word.isEmpty, let said { self.word = said }
    }
}

/// Someone a person is linked to: by a link the listener named, or by two or more scenes shared.
public struct CastLinked: Equatable, Sendable, Identifiable {
    public var id: Int
    public var name: String
    /// How many heard scenes they share.
    public var scenes: Int
    /// The link the listener named, read from this person's side, and whether it goes before a name ("works for") or stands
    /// alone (their own words).
    public var label: String?
    public var kind: CastTieKind?
    /// The first time they were heard together: the line where the second of them is named.
    public var together: CastPassage?
    /// What the one linked from is, and what this is.
    public var from: MapKind = .person
    public var what: MapKind = .person
    /// The listener named the link from this side.
    public var mine = false
    /// The sender of a map said it, not the listener.
    public var theirs = false
    /// The listener said it.
    public var isYours: Bool { label != nil && made == nil && !theirs }
    /// For a link from an idea's moments: how many the idea has. `scenes` is then how many of them the two share.
    public var moments: Int?
    /// When they were together, scene by scene or moment by moment, in order. Empty where only the count is known.
    var times: [Double] = []
    /// The link is the Mac's map's, not the listener's: what it is known by.
    public var made: String?
    /// For a link only known from its other side, whose name its words go before.
    var of: String?
    public var isTurned: Bool { of != nil }

    /// "Niece or nephew of Brandt", "Lodger", "Together twice", "Often together", or "There in 4 of your 5 moments".
    public var phrase: String {
        guard let label, let first = label.first else { return shared }
        let said = first.uppercased() + label.dropFirst()
        return made != nil && kind?.alone != true || kind.map { !$0.alone } ?? false ? "\(said) \(of ?? name)" : said
    }

    /// Under the name in a list: "Niece or nephew of Brandt, you said", and between ideas only "Against, you said".
    public var row: String {
        guard let label, let first = label.first else { return shared }
        return (from == .idea || what == .idea ? first.uppercased() + label.dropFirst() : phrase) + (isYours ? ", you said" : "")
    }

    /// The words are "Together twice", which hold the number of scenes themselves.
    public var saysHowOften: Bool { label == nil && moments == nil && (1..<5).contains(scenes) }

    /// What they share, where no link was named.
    private var shared: String {
        guard scenes > 0 else { return "" }
        if let moments {
            let some = "\(scenes == 1 ? "one" : "\(scenes)") of your moments"
            if from == .idea, what == .idea { return "Together in \(some)" }
            return from != .idea ? "In \(some)" : moments == 1 ? "There at your one moment" : "There in \(scenes) of your \(moments) moments"
        }
        // Two are linked from the second scene they share, which is not yet often.
        let there = (from == .place) != (what == .place)
        guard saysHowOften else { return there ? "Often there" : "Often together" }
        return "\(there ? "There" : "Together") \(scenes == 1 ? "once" : scenes == 2 ? "twice" : "\(scenes) times")"
    }

    /// Links the listener named first, then the most shared.
    static func before(_ a: CastLinked, _ b: CastLinked) -> Bool {
        (a.label != nil) != (b.label != nil) ? a.label != nil : a.scenes != b.scenes ? a.scenes > b.scenes : a.name < b.name
    }
}

/// One fix, for the list that undoes them.
public enum CastFix: Hashable, Sendable {
    case name(String)
    case merge([String])
    case split([String])
    case line(CastLineFix)
    case hide([String])

    /// What its date is kept by.
    var key: String {
        switch self {
        case .name(let s): "name:" + s
        case .merge(let g): "merge:" + g.sorted().joined(separator: "|")
        case .split(let g): "split:" + g.sorted().joined(separator: "|")
        case .line(let f): "line:" + f.times.map { String(format: "%.2f", $0) }.joined(separator: "|") + ":" + (f.to ?? "")
        case .hide(let g): "hide:" + g.sorted().joined(separator: "|")
        }
    }
}

/// A fix in words, with when it was made.
public struct CastFixLine: Equatable, Sendable, Identifiable {
    public var fix: CastFix
    public var text: String
    public var when: Date?
    public var id: CastFix { fix }
}

extension CastEdits {
    // MARK: Keeping a name

    /// Keeps the place for this name. Someone not in Cast joins it; someone taken out as not a person comes back.
    /// `kind` says what it is; without it, it stays what it was. `common`: the book says the word in lower case too.
    public mutating func keep(_ spelling: String, at place: Double, as kind: MapKind? = nil, common: Bool = false, made: MapKind? = nil) {
        if kind == .idea { return keepIdea(spelling, at: place) }
        var spelling = Self.typed(spelling)
        guard !spelling.isEmpty else { return }
        if let kind {
            if kind == .person { kinds[spelling] = (made ?? .person) == .person ? nil : .person } else { spelling = named(spelling, kind, common: common) }
        }
        for i in lines.indices { lines[i].kept.removeAll { $0 == CastKept(at: place, spelling: spelling) } }
        hidden.removeAll { $0.contains(spelling) }
        if !kept.contains(where: { $0.spelling == spelling && abs($0.at - place) < 1 }) { kept.append(CastKept(at: place, spelling: spelling)) }
    }

    /// A typed name as the story writes names: "Jean-Paul" is "Jean Paul", and a curly apostrophe is a straight one.
    static func typed(_ name: String) -> String {
        let marks = name.replacingOccurrences(of: "\u{2019}", with: "'")
        // Only signs: there is no name in it to look for, but it is what they typed.
        guard marks.contains(where: { $0.isLetter || $0.isNumber }) else { return Spelling.words(marks).joined(separator: " ") }
        let letters = marks.drop { !$0.isLetter && !$0.isNumber }
        let end = letters.lastIndex { $0.isLetter || $0.isNumber }.map { letters.index(after: $0) } ?? letters.startIndex
        return letters[..<end].split { $0 == "-" || $0.isWhitespace }.joined(separator: " ")
    }

    /// The names the edits bring that none of these people has.
    func missing(from people: [Person]) -> [String] {
        var seen = Set(people.flatMap(\.spellings.keys)), out: [String] = []
        // What was written about someone a new map from the Mac does not have is not lost with them.
        let told = people.contains { $0.madeKind != nil } ? (Array(names.keys) + Array(notes.keys) + ties.flatMap { [$0.a, $0.b] }).filter { !$0.hasPrefix("idea:") }.sorted() : []
        // Each is someone new on the map.
        for name in kept.map(\.spelling) + lines.compactMap(\.to) + known + told where out.count < 2_000 && seen.insert(name).inserted { out.append(name) }
        return out
    }

    /// Every use of the names the story does not have, in the words: where each starts.
    /// With `memo`, names looked for before in the same book are not looked for again.
    func uses(in words: [TimedWord], people: [Person], memo: CastUses? = nil) -> [String: [Double]] {
        let people = adopted(people), names = missing(from: people)
        guard let memo else { return uses(of: names, in: words, people: people) }
        return memo.found(CastUses.Key(names: names, loose: names.filter(loosely))) { uses(of: names, in: words, people: people) }
    }

    /// The most uses kept of all names together: a common word is said in every line, and any number of names can be the same word.
    static let mostUses = 200_000

    private func uses(of names: [String], in words: [TimedWord], people: [Person]) -> [String: [Double]] {
        // As the words are read: "Mr. Vale" is looked for as Mr and Vale.
        func parts(_ name: String) -> [String] { Spelling.words(name).flatMap { Spelling.words(Spelling.bare($0)) } }
        let all = names.map { (name: $0, parts: parts($0)) }.filter { !$0.parts.isEmpty && $0.parts.count <= 30 }
        guard !all.isEmpty else { return [:] }
        // A place or a thing is found in any case, and more than one of it: "the harbour", "two harbours".
        let loose = all.filter { loosely($0.name) }.map { (name: $0.name, parts: $0.parts.map { $0.lowercased() }) }
        // Those found in lower case beside someone of the same name.
        let others = people.flatMap(\.spellings.keys) + all.map(\.name).filter { !loosely($0) }
        let apart = Dictionary(loose.compactMap { n in others.first { $0 != n.name && $0.caseInsensitiveCompare(n.name) == .orderedSame }.map { (n.name, parts($0)) } },
                               uniquingKeysWith: { a, _ in a })
        let names = all.filter { !loosely($0.name) }
        // Names of the same words are looked for once, and each only where its first word is said.
        struct Sought: Hashable { var parts: [String], apart: [String]? }
        func once(_ some: [(name: String, parts: [String])]) -> (first: [String: [Int]], sought: [Sought], names: [[String]]) {
            var at: [Sought: Int] = [:], first: [String: [Int]] = [:], sought: [Sought] = [], names: [[String]] = []
            for n in some {
                let one = Sought(parts: n.parts, apart: apart[n.name])
                if let i = at[one] { names[i].append(n.name); continue }
                at[one] = sought.count
                first[n.parts[0], default: []].append(sought.count)
                sought.append(one)
                names.append([n.name])
            }
            return (first, sought, names)
        }
        let exact = once(names), either = once(loose)
        let firsts = exact.first, looseFirsts = either.first, longest = (names + loose).map(\.parts.count).max() ?? 1
        var said = [[Double]](repeating: [], count: exact.sought.count), saidLoose = [[Double]](repeating: [], count: either.sought.count)
        // The first letters looked for: nearly every word of a book is put aside by its own.
        var starts = [Bool](repeating: false, count: 128), plain = true
        for p in Set(firsts.keys).union(looseFirsts.keys) {
            if let c = p.utf8.first, c < 128 { starts[Int(c)] = true; starts[Int(c ^ 32) & 127] = true } else { plain = false }
        }
        for i in words.indices {
            if plain, !Self.mayStart(words[i].text, starts) { continue }
            // "Jean-Paul's" is said as Jean and Paul.
            let here = Spelling.words(Spelling.bare(words[i].text))
            let low = loose.isEmpty ? [] : here.map { $0.lowercased() }
            let near = low.contains { looseFirsts[$0] != nil || ($0.last == "s" && looseFirsts[String($0.dropLast())] != nil) }
            guard near || here.contains(where: { firsts[$0] != nil }) else { continue }
            let next = words[(i + 1)...].prefix(longest - 1).flatMap { Spelling.words(Spelling.bare($0.text)) }, all = here + next
            for k in Set(here.indices.flatMap { j in (firsts[here[j]] ?? []).filter { all[j...].starts(with: exact.sought[$0].parts) } }) { said[k].append(words[i].start) }
            guard near else { continue }
            let allLow = low + next.map { $0.lowercased() }
            // Said just as someone's name, it is theirs, unless it follows an article: "Rose", and "the Rose".
            func theirs(_ j: Int, _ n: Sought) -> Bool {
                guard let own = n.apart, all.count >= j + own.count, Array(all[j..<(j + own.count)]) == own else { return false }
                let before = j > 0 ? low[j - 1] : i > 0 ? Spelling.bare(words[i - 1].text).lowercased() : ""
                return !Self.articles.contains(before)
            }
            for k in Set(here.indices.flatMap { j in
                ((looseFirsts[low[j]] ?? []) + (low[j].last == "s" ? looseFirsts[String(low[j].dropLast())] ?? [] : [])).filter { Self.says(allLow[j...], either.sought[$0].parts) && !theirs(j, either.sought[$0]) }
            }) { saidLoose[k].append(words[i].start) }
        }
        let found = Dictionary(zip(exact.names + either.names, said + saidLoose).flatMap { names, times in names.map { ($0, times) } }, uniquingKeysWith: { a, _ in a })
        var out: [String: [Double]] = [:], room = Self.mostUses
        for (name, _) in all {
            guard let times = found[name], !times.isEmpty, times.count <= room else { continue }
            out[name] = times
            room -= times.count
        }
        return out
    }

    /// False only when no name starting with one of these letters can be in the word.
    private static func mayStart(_ word: String, _ starts: [Bool]) -> Bool {
        var first: UInt8?
        for c in word.utf8 {
            // With a dash or a space in it, or an accent, it is read in full.
            if c >= 128 || c == 45 || c <= 32 { return true }
            if first == nil, (c | 32) &- 97 < 26 || c &- 48 < 10 { first = c }
        }
        return first.map { starts[Int($0)] } ?? false
    }

    /// These people and those the edits bring.
    func adding(to people: [Person], uses: [String: [Double]]) -> [Person] {
        var out = people, id = (people.map(\.id).max() ?? 0) + 1
        for name in missing(from: people) {
            let said = uses[name] ?? []
            // The press comes just after the name: with that use found, the press is not another.
            let presses = kept.filter { $0.spelling == name }.map(\.at).filter { at in !said.contains { $0 <= at + 0.5 && $0 >= at - keptReach } }
            let times = (said + presses).sorted()
            var p = Person(id: id, name: name, spellings: [name: max(1, times.count)], mentions: times, narrator: false, narrated: [], mentionSpellings: times.map { _ in name })
            p.sure = Set(presses)
            out.append(p)
            id += 1
        }
        return out
    }

    /// The lines put right, then each person's kept places, then those taken out.
    func finish(_ people: [Person]) -> [Person] {
        var out = people
        for i in out.indices where !lines.isEmpty { out[i].mentionSpellings = CastEdits.said(out[i]) }
        for fix in lines {
            var moved: [Double] = [], holders: [String: [Int]] = [:]
            for (t, s) in zip(fix.times, fix.said) {
                if holders[s] == nil { holders[s] = out.indices.filter { out[$0].spellings[s] != nil } }
                // The nearest of that name. They are in order.
                func near(_ i: Int, before: Double = 0.6, _ same: (String) -> Bool) -> Int? {
                    var m: Int?, k = Story.index(out[i].mentions, from: t - before)
                    while k < out[i].mentions.count, out[i].mentions[k] < t + 0.6 {
                        let far = abs(out[i].mentions[k] - t)
                        if far < max(before, 0.6), same(out[i].mentionSpellings[k]), m.map({ far < abs(out[i].mentions[$0] - t) }) ?? true { m = k }
                        k += 1
                    }
                    return m
                }
                var found = holders[s]!.compactMap { i in near(i) { $0 == s }.map { (i, $0) } }.min { abs(out[$0.0].mentions[$0.1] - t) < abs(out[$1.0].mentions[$1.1] - t) }
                if found == nil, !s.contains(" ") {
                    // "Bennet" when the line was put right, and since told apart as "Mrs Bennet", which is timed at the "Mrs.".
                    found = out.indices.lazy.compactMap { i in near(i, before: 1.5) { Families.call($0.replacingOccurrences(of: ". ", with: " "), s) != nil }.map { (i, $0) } }.first
                    // Hers already.
                    if let to = fix.to, let i = found?.0, out[i].spellings[to] != nil { continue }
                }
                guard let (i, m) = found else { continue }
                moved.append(out[i].mentions.remove(at: m))
                let was = out[i].mentionSpellings.remove(at: m)
                out[i].spellings[was] = max(1, (out[i].spellings[was] ?? 1) - 1)
            }
            guard let to = fix.to, !moved.isEmpty, let i = out.firstIndex(where: { $0.spellings[to] != nil }) else { continue }
            for t in moved {
                var at = Story.index(out[i].mentions, from: t)
                while at < out[i].mentions.count, out[i].mentions[at] == t, out[i].mentionSpellings[at] < to { at += 1 }
                out[i].mentions.insert(t, at: at)
                out[i].mentionSpellings.insert(to, at: at)
            }
            out[i].spellings[to] = out[i].mentionSpellings.count { $0 == to }
            out[i].sure.formUnion(moved)
        }
        var places: [CastKept?] = kept
        for fix in lines where !fix.kept.isEmpty {
            for i in places.indices {
                if let k = places[i], fix.kept.contains(k) { places[i] = fix.to.map { CastKept(at: k.at, spelling: $0) } }
            }
        }
        for k in places.compactMap(\.self) { if let i = out.firstIndex(where: { $0.spellings[k.spelling] != nil }) { out[i].kept.append(k) } }
        // Only the spellings taken out go: the story may since have found that one of them is also someone who stays.
        for group in hidden.map(Set.init) {
            out = out.compactMap { p in group.isDisjoint(with: p.spellings.keys) ? p : take(group, from: p).rest }
        }
        return out
    }

    // MARK: Putting right

    /// Takes someone out of Cast: not a person.
    public mutating func hide(_ who: Person) {
        let group = Self.ordered(who)
        if !group.isEmpty { hidden.append(group) }
    }

    /// The mentions of `who` in this line, and the places kept for it, are someone else's, by a spelling of theirs or a new name, or no one's.
    public mutating func move(_ who: Person, line: CastPassage, to: String?) {
        let found = zip(who.mentions, Self.said(who)).filter { t, s in (line.range.contains(t) || line.keeps.contains { $0.at == t }) && !s.isEmpty }
        let to = to.map(Self.typed)
        guard !found.isEmpty || line.kept, to?.isEmpty != true else { return }
        if let to { hidden.removeAll { $0.contains(to) } }
        lines.append(CastLineFix(times: found.map(\.0), said: found.map(\.1), to: to, kept: line.keeps))
    }

    // MARK: Notes

    public func note(_ who: Person) -> String? {
        let there = Self.ordered(who).filter { notes[$0] != nil }, mine = there.filter { !isTheirs("note", $0) }
        let all = (mine.isEmpty ? there : mine).compactMap { notes[$0] }
        return all.isEmpty ? nil : all.joined(separator: "\n")
    }

    public mutating func setNote(_ text: String, for who: Person) {
        for s in who.spellings.keys { notes[s] = nil }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let lead = Self.lead(who), !text.isEmpty { notes[lead] = text }
    }

    // MARK: Links

    private static func between(_ a: Person, _ b: Person) -> (CastTie) -> Bool {
        { t in (a.spellings[t.a] != nil && b.spellings[t.b] != nil) || (a.spellings[t.b] != nil && b.spellings[t.a] != nil) }
    }

    /// Says what `a` is to `b`, in place of anything said of the two before.
    public mutating func tie(_ a: Person, to b: Person, _ kind: CastTieKind? = nil, word: String = "") {
        let word = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let x = Self.lead(a), let y = Self.lead(b), x != y, kind != nil || !word.isEmpty else { return }
        // The Mac's link they took away before stays away.
        let taken = took(a, b)
        ties.removeAll(where: Self.between(a, b))
        ties.append(CastTie(a: x, b: y, kind: kind, word: kind == nil ? word : "", taken: taken))
    }

    /// Takes a link away. One of the Mac's map (`CastLinked.made`) is kept as taken away, since the map still has it.
    public mutating func untie(_ a: Person, _ b: Person, made: String? = nil) {
        let made = made ?? took(a, b)
        ties.removeAll(where: Self.between(a, b))
        if let made, let x = Self.lead(a), let y = Self.lead(b) { ties.append(CastTie(a: x, b: y, kind: nil, word: "", taken: made)) }
    }

    /// The link of the Mac's map that the listener took away from between these two.
    func took(_ a: Person, _ b: Person) -> String? { ties.last(where: Self.between(a, b))?.taken }

    /// The link kept last between each two of these people, by where they are in the list, the lower first.
    func ties(among people: [Person]) -> [[Int]: CastTie] {
        guard !ties.isEmpty else { return [:] }
        var holders: [String: [Int]] = [:], out: [[Int]: CastTie] = [:]
        for (i, p) in people.enumerated() { for s in p.spellings.keys { holders[s, default: []].append(i) } }
        // A spelling can be many people's in a map someone sent: a link between two such is one of each with each.
        var room = Story.mostPairs
        for t in ties {
            for a in holders[t.a] ?? [] {
                for b in holders[t.b] ?? [] where a != b {
                    guard room > 0 else { return out }
                    room -= 1
                    out[[min(a, b), max(a, b)]] = t
                }
            }
        }
        return out
    }

    /// What this link says, read from `a`, who is one end of it. Nil for one that only keeps the Mac's away.
    func said(_ t: CastTie, from a: Person) -> (label: String, kind: CastTieKind?, mine: Bool, theirs: Bool)? {
        guard t.kind != nil || !t.word.isEmpty else { return nil }
        let mine = a.spellings[t.a] != nil, theirs = isTheirs(t)
        guard let kind = t.kind else { return (t.word, nil, mine, theirs) }
        let k = mine ? kind : kind.other
        return (k.label, k, mine, theirs)
    }

    // MARK: Undoing

    /// Every fix kept, in the order they are made.
    public var fixes: [CastFix] {
        names.keys.sorted().map { .name($0) } + merged.map { .merge($0) } + split.map { .split($0) } + lines.map { .line($0) } + hidden.map { .hide($0) }
    }

    /// The edits with this one undone.
    public func without(_ fix: CastFix) -> CastEdits {
        var out = self
        switch fix {
        case .name(let s): out.names[s] = nil
        case .merge(let g): out.merged.removeAll { $0 == g }
        case .split(let g): out.split.removeAll { $0 == g }
        case .line(let f): out.lines.removeAll { $0 == f }
        case .hide(let g): out.hidden.removeAll { $0 == g }
        }
        out.when[fix.key] = nil
        if let r = out.replaced.removeValue(forKey: fix.key) { out.bringBack(r) }
        return out
    }

    /// Dates the fixes made since the last time, and gives everything that changed its next revision. `at` is the listener's place.
    public mutating func stamp(_ now: Date = .now, at: Double? = nil) {
        for k in fixes.map(\.key) where when[k] == nil { when[k] = now }
        record(now, at: at)
    }

    /// Keeps what a join or split of these spellings changed besides itself.
    mutating func remember(_ old: CastEdits, made: Set<String>) {
        let new = fixes.last { f in
            switch f {
            case .merge(let g): Set(g) == made && !old.merged.contains(g)
            case .split(let g): Set(g) == made && !old.split.contains(g)
            default: false
            }
        }
        guard let new else { return }
        func part(_ a: CastEdits, without b: CastEdits) -> CastReplaced.Part {
            CastReplaced.Part(names: a.names.filter { b.names[$0.key] != $0.value }, merged: a.merged.filter { !b.merged.contains($0) && new != .merge($0) },
                              split: a.split.filter { !b.split.contains($0) && new != .split($0) }, namedFrom: a.namedFrom.filter { !b.namedFrom.contains($0) })
        }
        replaced[new.key] = CastReplaced(gone: part(old, without: self), added: part(self, without: old))
    }

    private mutating func bringBack(_ r: CastReplaced) {
        for (s, n) in r.added.names where names[s] == n { names[s] = nil }
        for (s, n) in r.gone.names where names[s] == nil { names[s] = n }
        // Joins and splits changed again since are left as they are now.
        guard r.added.merged.allSatisfy(merged.contains), r.added.split.allSatisfy(split.contains) else { return }
        merged = merged.filter { !r.added.merged.contains($0) } + r.gone.merged.filter { !merged.contains($0) }
        split = split.filter { !r.added.split.contains($0) } + r.gone.split.filter { !split.contains($0) }
        namedFrom = namedFrom.filter { !r.added.namedFrom.contains($0) } + r.gone.namedFrom.filter { !namedFrom.contains($0) }
    }
}

/// Where the names kept by hand are said, for one story and its words, so they are looked for once however often the map is made.
public final class CastUses: @unchecked Sendable {
    struct Key: Hashable { var names: [String], loose: [String] }
    private let lock = NSLock()
    private var kept: [Key: [String: [Double]]] = [:]
    private var read: (listened: Listened, place: Double, book: CastBook)?

    /// The words as lines, made once for a place.
    func book(_ words: [TimedWord]?, _ listened: Listened, _ place: Double) -> CastBook {
        lock.lock()
        defer { lock.unlock() }
        if let read, read.place == place, read.listened == listened { return read.book }
        let new = CastBook(words: words, listened: listened, place: place)
        read = (listened, place, new)
        return new
    }

    /// How many times they were looked for.
    private(set) var made = 0

    public init() {}

    func found(_ key: Key, _ look: () -> [String: [Double]]) -> [String: [Double]] {
        lock.lock()
        defer { lock.unlock() }
        if let there = kept[key] { return there }
        let new = look()
        kept[key] = new
        made += 1
        return new
    }
}

/// How long before the press a name counts as the one meant.
let keptReach = 35.0

/// Those the listener took out, to put back, by the name they had: not people, and anyone whose every line was taken out.
/// `members` is everyone in Cast now. Only what was heard is told.
public func castTakenOut(story: Story, listened: Listened, place: Double, edits: CastEdits, words: [TimedWord]?, members: [CastEntry], memo: CastUses? = nil) -> [CastFixLine] {
    let cut = edits.lines.filter { f in f.to == nil && !members.contains { m in f.sources.contains { m.person.spellings[$0] != nil } } }
    guard !edits.hidden.isEmpty || !cut.isEmpty else { return [] }
    var whole = edits
    whole.hidden = []
    whole.lines.removeAll(where: cut.contains)
    let all = castEntries(story.applying(whole, words: words, memo: memo), in: memo?.book(words, listened, place) ?? CastBook(words: words, listened: listened, place: place), edits: whole, passages: false)
    var holder: [String: Int] = [:]
    for (i, p) in all.enumerated() { for s in p.spellings where holder[s.spelling] == nil { holder[s.spelling] = i } }
    let staying = Set(members.flatMap(\.person.spellings.keys))
    var seen = Set<String>(), out: [CastFixLine] = []
    for (fix, group) in edits.hidden.map({ (CastFix.hide($0), $0) }) + cut.map({ (CastFix.line($0), $0.sources) }) {
        guard let who = group.compactMap({ holder[$0] }).min().map({ all[$0] }) else { continue }
        // The name shown, unless they are now also someone who stays: then the spelling taken out.
        let stays = !staying.isDisjoint(with: who.person.spellings.keys)
        let name = stays ? who.spellings.first { group.contains($0.spelling) }?.spelling ?? who.person.name : who.person.name
        if seen.insert(name).inserted { out.append(CastFixLine(fix: fix, text: name, when: edits.when[fix.key])) }
    }
    return out
}

extension CastLineFix {
    /// The spellings the line was under.
    var sources: [String] { said + kept.map(\.spelling) }
}

/// The fixes that made this person what they are in Cast, newest first, in words made only from what was heard.
public func castFixes(_ who: Person, story: Story, listened: Listened, place: Double, edits: CastEdits, words: [TimedWord]?, memo: CastUses = CastUses()) -> [CastFixLine] {
    // The words are read once, however many fixes there are.
    let book = memo.book(words, listened, place)
    let mine = Set(who.spellings.keys), lead = CastEdits.ordered(who).first
    func holders(_ e: CastEdits) -> [Person] {
        castEntries(story.applying(e, words: words, memo: memo), in: book, edits: e, passages: false).map(\.person)
    }
    let now = holders(edits), heard = Heard(stretches: listened.upTo(place), place: place)
    func name(_ spelling: String) -> String { now.first { $0.spellings[spelling] != nil }?.name ?? spelling }
    func said(_ names: [String]) -> String { ListFormatter.localizedString(byJoining: names) }
    let touching = edits.fixes.filter { fix in
        switch fix {
        case .merge(let g), .split(let g): !mine.isDisjoint(with: g)
        default: false
        }
    }
    let weighed = Set(touching.enumerated().sorted { (edits.when[$0.element.key] ?? .distantPast, $0.offset) > (edits.when[$1.element.key] ?? .distantPast, $1.offset) }.prefix(20).map(\.element.key))
    var out: [CastFixLine] = []
    for fix in edits.fixes {
        var text: String?
        switch fix {
        case .name(let s):
            if let to = edits.names[s], who.name == to, mine.contains(s) || mine.contains(to) || CastEdits.hers(s, to).map(mine.contains) == true, !CastEdits.onlyArticle(s, to) { text = "Renamed to \(to)" }
        case .merge(let g), .split(let g):
            // The whole map is made again without each: the newest of very many.
            guard weighed.contains(fix.key) else { continue }
            let before = holders(edits.without(fix)).filter { !mine.isDisjoint(with: $0.spellings.keys) }
            // The ones this person is not named after; under a name that was typed, the ones without the most said spelling.
            let named = before.contains { $0.name == who.name }
            let others = before.filter { p in named ? p.name != who.name : lead.map { p.spellings[$0] == nil } ?? true }.map(\.name)
            if !others.isEmpty {
                text = "Joined with \(said(others))"
            } else if let whole = before.first, !Set(whole.spellings.keys).isSubset(of: mine) {
                let rest = now.filter { p in p.id != who.id && !Set(p.spellings.keys).isDisjoint(with: whole.spellings.keys) }.map(\.name)
                if !rest.isEmpty { text = "Split from \(said(rest))" }
            }
        case .line(let f):
            guard f.times.contains(where: heard.has) || f.kept.contains(where: { $0.at < heard.place }) else { continue }
            if let to = f.to, mine.contains(to) {
                text = f.sources.first.map { "A line moved here from \(name($0))" }
            } else if f.sources.contains(where: mine.contains) {
                text = f.to.map { "A line moved to \(name($0))" } ?? "A line taken out"
            }
        case .hide: break
        }
        if let text { out.append(CastFixLine(fix: fix, text: text, when: edits.when[fix.key])) }
    }
    return out.enumerated().sorted { a, b in
        let x = a.element.when ?? .distantPast, y = b.element.when ?? .distantPast
        return x != y ? x > y : a.offset > b.offset
    }.map(\.element)
}

/// A name said in the last half minute, offered when the listener keeps one.
public struct JustHeard: Equatable, Sendable, Identifiable {
    /// The name to show.
    public var name: String
    /// The spelling it is kept by.
    public var spelling: String
    /// The sentence it was said in.
    public var text: String
    /// In the story already.
    public var known: Bool
    public var at: Double
    public var kind: MapKind = .person
    public var id: String { spelling }
}

/// The names said in the 30 seconds before `place`, newest first, each person once: the story's people, then names only the
/// tagger or a capital inside a sentence gives away. `shown` is what each person is called in Cast, by id.
public func justHeard(_ words: [TimedWord], people: [Person], shown: [Int: String] = [:], listened: Listened, place: Double, within: Double = 30,
                      tag: ([StoryNames.Line]) -> [NameHit] = StoryNames.hits) -> [JustHeard] {
    let heard = Heard(stretches: listened.upTo(place), place: place)
    let near = words.filter { $0.start >= place - within && heard.has($0.start) }
    guard !near.isEmpty else { return [] }
    let sentences = heard.sentences(near), tokens = near.map { Spelling.bare($0.text) }
    var taken = Set<Int>(), found: [(key: String, item: JustHeard)] = []
    func sentence(_ t: Double) -> String { sentences.last { $0.start <= t + 0.001 }?.text ?? "" }
    let low = people.contains { $0.kind != .person } ? tokens.map { $0.lowercased() } : []
    func loose(_ parts: [String]) -> [Int] {
        let parts = parts.map { $0.lowercased() }
        return low.indices.filter { i in CastEdits.says(low[i...], parts) && !parts.indices.contains { taken.contains(i + $0) } }
    }
    func places(_ parts: [String]) -> [Int] {
        guard let first = parts.first else { return [] }
        return tokens.indices.filter { i in
            tokens[i] == first && i + parts.count <= tokens.count
                && parts.indices.allSatisfy { tokens[i + $0] == parts[$0] && !taken.contains(i + $0) }
        }
    }
    let known = people.flatMap { p in p.spellings.keys.map { (person: p, spelling: $0, parts: Spelling.words($0)) } }
        .sorted { ($0.parts.count, $0.person.kind == .person ? 1 : 0, $0.person.mentions.count, $1.spelling) > ($1.parts.count, $1.person.kind == .person ? 1 : 0, $1.person.mentions.count, $0.spelling) }
    for k in known {
        for i in k.person.kind == .person ? places(k.parts) : loose(k.parts) {
            taken.formUnion(i..<(i + k.parts.count))
            let name = shown[k.person.id] ?? (k.person.typedName ? k.person.name : writtenName(k.spelling)), at = near[i].start
            found.append(("\(k.person.id)", JustHeard(name: name, spelling: k.spelling, text: sentence(at), known: true, at: at, kind: k.person.kind)))
        }
    }
    let hits = tag(heard.lines(near))
    for hit in hits where hit.kind == .person {
        let name = Spelling.clean(hit.name), parts = Spelling.words(name)
        for i in places(parts) where parts[0].first?.isUppercase == true && !StoryPeople.nation.search(name) {
            taken.formUnion(i..<(i + parts.count))
            found.append((name, JustHeard(name: name, spelling: name, text: sentence(near[i].start), known: false, at: near[i].start)))
        }
    }
    // A capital inside a sentence that neither the story nor the tagger has a word for.
    let elsewhere = Set(hits.filter { $0.kind != .person }.flatMap { Spelling.words(Spelling.clean($0.name)) })
    // Asked only of the few words that get this far: the whole book is looked through for each.
    func alsoLower(_ t: String) -> Bool {
        let low = t.lowercased()
        return words.contains { $0.text.hasPrefix(low) && Spelling.bare($0.text) == low }
    }
    for i in tokens.indices.dropFirst() where !taken.contains(i) {
        let t = tokens[i], before = near[i - 1].text.last
        guard t.count >= 3, t.first?.isUppercase == true, !Spelling.isUpper(t), before.map({ $0.isLetter || $0 == "," }) == true,
              !elsewhere.contains(t), !starters.contains(t), !calendar.contains(t), !StoryPeople.nation.search(t), !alsoLower(t) else { continue }
        found.append((t, JustHeard(name: t, spelling: t, text: sentence(near[i].start), known: false, at: near[i].start)))
    }
    var seen = Set<String>()
    return found.sorted { $0.item.at > $1.item.at }.filter { seen.insert($0.key).inserted }.map(\.item)
}

/// Words that start a sentence, so a lost full stop does not make one a name.
private let starters: Set<String> = ["The", "And", "But", "Then", "When", "Where", "While", "What", "Who", "Why", "How", "That", "This", "There", "These", "Those",
                                     "She", "They", "You", "His", "Her", "Their", "Its", "Our", "Your", "Not", "Nobody", "Someone", "Maybe", "Perhaps",
                                     "Yes", "Well", "Now", "Because", "After", "Before", "Once", "For", "With", "From", "Was", "Were", "Had", "Did"]

private let calendar: Set<String> = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday", "January", "February", "March", "April",
                                     "June", "July", "August", "September", "October", "November", "December", "Christmas", "Easter", "God"]

/// Where people sit round the one in the middle of the map: the first at the top, then clockwise, one from the middle.
public func castMapPlaces(_ n: Int) -> [(x: Double, y: Double)] {
    (0..<max(0, n)).map { i in
        let a = 2 * Double.pi * Double(i) / Double(n)
        return (sin(a), -cos(a))
    }
}
