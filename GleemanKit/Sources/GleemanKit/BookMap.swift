import Foundation
import NaturalLanguage

/// What something on the book map is. Gleeman finds the people; the rest is what the listener says.
public enum MapKind: String, Codable, Sendable, CaseIterable { case person, place, thing, idea }

/// A moment the listener gave to an idea: a place in the book, or a mark, whose own place and words are then used.
public struct MapMoment: Codable, Hashable, Sendable {
    public var at: Double
    public var mark: UUID?
}

/// An idea the listener follows through the book: loss, debt, habit. Nobody has to say the word; it holds the moments given to it.
public struct MapIdea: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var made: Date
    public var moments: [MapMoment]

    /// What notes and links know it by, so an idea and a person of one name stay apart.
    public var key: String { "idea:\(id.uuidString)" }
}

/// Lines heard that say an idea's word, with the word as it is most said.
public struct IdeaSaid: Equatable, Sendable {
    public var word: String
    /// Newest first.
    public var lines: [CastPassage]
}

extension CastEdits {
    // MARK: Kinds

    /// What this is: what the listener said of any of its spellings, the most said first.
    func kind(of p: Person) -> MapKind { first(p, "kind") { kinds[$0] != nil }.flatMap { kinds[$0] } ?? p.madeKind ?? .person }

    /// Says what someone or something in the map really is.
    public mutating func setKind(_ who: Person, to kind: MapKind) {
        guard who.kind != .idea, kind != .idea else { return }
        // Of every spelling, so one taken apart later is still what it was.
        for s in who.spellings.keys { kinds[s] = kind == (who.madeKind ?? .person) ? nil : kind }
    }

    /// The spelling a place or thing is found by, kept with its name as typed: "The harbour" is found as "harbour". With an article,
    /// or said in lower case too, it is in lower case, so it is never someone who has the word for a name.
    mutating func named(_ typed: String, _ kind: MapKind, common: Bool) -> String {
        let bare = Self.withoutArticle(typed), found = common || bare != typed ? bare.lowercased() : bare
        let spelling = kinds.keys.sorted().first { $0.caseInsensitiveCompare(found) == .orderedSame } ?? found
        kinds[spelling] = kind
        if bare != typed, names[spelling] == nil { names[spelling] = typed.prefix(1).uppercased() + typed.dropFirst() }
        return spelling
    }

    static let articles: Set<String> = ["the", "a", "an"]

    static func withoutArticle(_ name: String) -> String {
        let parts = Spelling.words(name)
        return parts.count > 1 && articles.contains(parts[0].lowercased()) ? parts.dropFirst().joined(separator: " ") : name
    }

    /// Whether `name` is only `spelling` with its article, so not a fix.
    static func onlyArticle(_ spelling: String, _ name: String) -> Bool {
        name.caseInsensitiveCompare(spelling) != .orderedSame && withoutArticle(name).caseInsensitiveCompare(spelling) == .orderedSame
    }

    /// Whether uses of this spelling count in any case.
    func loosely(_ spelling: String) -> Bool { kinds[spelling] == .place || kinds[spelling] == .thing }

    /// Whether these words begin with `parts`, the last of them also when there is more than one of it. All in lower case.
    static func says(_ words: ArraySlice<String>, _ parts: [String]) -> Bool {
        guard let last = parts.last, words.count >= parts.count, words.starts(with: parts.dropLast()) else { return false }
        let end = words[words.startIndex + parts.count - 1]
        return end == last || end == last + "s"
    }

    // MARK: Ideas

    /// The idea of this name, in any case.
    public func idea(named name: String) -> MapIdea? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return ideas.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Gives a moment, or a mark, to the idea of this name, which is made if it is new.
    public mutating func keepIdea(_ name: String, at place: Double, mark: UUID? = nil) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let moment = MapMoment(at: place, mark: mark)
        guard let found = idea(named: name), let i = ideas.firstIndex(where: { $0.id == found.id }) else {
            ideas.append(MapIdea(id: UUID(), name: name.prefix(1).uppercased() + name.dropFirst(), made: .now, moments: [moment]))
            return
        }
        let there = ideas[i].moments.contains { m in mark == nil ? m.mark == nil && abs(m.at - place) < 1 : m.mark == mark }
        if !there { ideas[i].moments.append(moment) }
    }

    /// Takes a moment out of an idea.
    public mutating func drop(_ moment: MapMoment, from idea: UUID) {
        guard let i = ideas.firstIndex(where: { $0.id == idea }) else { return }
        ideas[i].moments.removeAll { $0 == moment }
    }

    /// Takes a mark out of an idea.
    public mutating func drop(mark: UUID, from idea: UUID) {
        guard let i = ideas.firstIndex(where: { $0.id == idea }) else { return }
        ideas[i].moments.removeAll { $0.mark == mark }
    }

    /// An empty name, or one another idea has, changes nothing.
    mutating func renameIdea(_ who: Person, to name: String) {
        guard !name.isEmpty, let i = ideas.firstIndex(where: { who.spellings[$0.key] != nil }), idea(named: name).map({ $0.id == ideas[i].id }) ?? true else { return }
        ideas[i].name = name
    }

    /// Takes an idea away for good, with its note and links. Its marks stay.
    public mutating func forgetIdea(_ id: UUID) {
        guard let i = ideas.firstIndex(where: { $0.id == id }) else { return }
        let key = ideas.remove(at: i).key
        notes[key] = nil
        ties.removeAll { $0.a == key || $0.b == key }
    }

    // MARK: Books joined and split

    private func moved(by offset: Double) -> CastEdits {
        guard offset != 0 else { return self }
        var out = self
        for i in out.kept.indices { out.kept[i].at += offset }
        for i in out.ideas.indices { for j in out.ideas[i].moments.indices { out.ideas[i].moments[j].at += offset } }
        for i in out.lines.indices {
            let old = CastFix.line(out.lines[i]).key
            for j in out.lines[i].times.indices { out.lines[i].times[j] += offset }
            for j in out.lines[i].kept.indices { out.lines[i].kept[j].at += offset }
            if let when = out.when.removeValue(forKey: old) { out.when[CastFix.line(out.lines[i]).key] = when }
        }
        return out
    }

    /// The edits after the book's own text gave some names another spelling (`respellings`): they go to the new one, where the old is
    /// no one's any more.
    public func following(_ new: [String: String], people: [Person]) -> CastEdits {
        let have = Set(people.flatMap(\.spellings.keys))
        var all = Set(known)
        all.formUnion(kept.map(\.spelling))
        all.formUnion(names.keys)
        all.formUnion(notes.keys)
        all.formUnion(kinds.keys)
        for t in ties { all.formUnion([t.a, t.b]) }
        for f in lines { all.formUnion(f.sources); if let to = f.to { all.insert(to) } }
        for groups in [merged, split, namedFrom, hidden] { all.formUnion(groups.joined()) }
        var moved: [String: String] = [:]
        for old in all where !have.contains(old) {
            let now = new[old] ?? Spelling.words(old).map { new[$0] ?? $0 }.joined(separator: " ")
            if now != old, have.contains(now) { moved[old] = now }
        }
        return respelled(moved)
    }

    /// The same edits with some spellings, or ideas' keys, written another way.
    func respelled(_ new: [String: String]) -> CastEdits {
        guard !new.isEmpty else { return self }
        func s(_ old: String) -> String { new[old] ?? old }
        func all(_ groups: [[String]]) -> [[String]] { groups.map { $0.map(s) } }
        func k(_ old: CastKept) -> CastKept { CastKept(at: old.at, spelling: s(old.spelling)) }
        func fix(_ f: CastLineFix) -> CastLineFix { CastLineFix(times: f.times, said: f.said.map(s), to: f.to.map(s), kept: f.kept.map(k)) }
        var out = self
        out.names = Dictionary(names.map { (s($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        out.kinds = Dictionary(kinds.map { (s($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        out.notes = Dictionary(notes.sorted { $0.key < $1.key }.map { (s($0.key), $0.value) }, uniquingKeysWith: { $0 == $1 ? $0 : $0 + "\n" + $1 })
        out.merged = all(merged)
        out.split = all(split)
        out.namedFrom = all(namedFrom)
        out.hidden = all(hidden)
        out.kept = kept.map(k)
        out.known = known.map(s)
        out.lines = lines.map(fix)
        out.ties = ties.map { CastTie(a: s($0.a), b: s($0.b), kind: $0.kind, word: $0.word, taken: $0.taken) }
        for old in fixes {
            let now: CastFix = switch old {
            case .name(let x): .name(s(x))
            case .merge(let g): .merge(g.map(s))
            case .split(let g): .split(g.map(s))
            case .line(let f): .line(fix(f))
            case .hide(let g): .hide(g.map(s))
            }
            guard now.key != old.key else { continue }
            if let date = out.when.removeValue(forKey: old.key) { out.when[now.key] = date }
            func part(_ p: CastReplaced.Part) -> CastReplaced.Part {
                .init(names: Dictionary(p.names.map { (s($0.key), $0.value) }, uniquingKeysWith: { a, _ in a }), merged: all(p.merged), split: all(p.split), namedFrom: all(p.namedFrom))
            }
            if let r = out.replaced.removeValue(forKey: old.key) { out.replaced[now.key] = CastReplaced(gone: part(r.gone), added: part(r.added)) }
        }
        return out
    }

    /// The edits of books that became one, each moved on by where it starts. Ideas of one name become one.
    public static func joined(_ parts: [(edits: CastEdits, offset: Double)]) -> CastEdits {
        var out = CastEdits(), stay = Set<String>()
        for part in parts {
            var more = part.edits.moved(by: part.offset), keys: [String: String] = [:]
            // "Harbour" here and "harbour" there are one place.
            for spelling in more.kinds.keys {
                if let same = out.kinds.keys.sorted().first(where: { $0.caseInsensitiveCompare(spelling) == .orderedSame }), same != spelling { keys[spelling] = same }
            }
            for idea in more.ideas {
                if let same = out.idea(named: idea.name), let i = out.ideas.firstIndex(where: { $0.id == same.id }) {
                    // Never twice: a join cut short is made again over what it had done.
                    out.ideas[i].moments += idea.moments.filter { !out.ideas[i].moments.contains($0) }
                    keys[idea.key] = same.key
                } else {
                    var idea = idea
                    // One idea before the book was taken apart, two since: the second gets an id of its own.
                    if out.ideas.contains(where: { $0.id == idea.id }) {
                        let old = idea.key
                        idea.id = UUID()
                        keys[old] = idea.key
                    }
                    out.ideas.append(idea)
                }
            }
            more = more.respelled(keys)
            // Kept in one part and taken out in another, it stays.
            let gone = Set(more.hidden.joined())
            stay.formUnion(more.kept.map(\.spelling).filter { !gone.contains($0) })
            // Under the ids they had: the map they were sent is still the one of the part.
            out.refused.formUnion(part.edits.refused)
            out.names.merge(more.names) { a, _ in a }
            out.kinds.merge(more.kinds) { a, _ in a }
            out.merged += more.merged.filter { !out.merged.contains($0) }
            out.split += more.split.filter { !out.split.contains($0) }
            out.namedFrom += more.namedFrom.filter { !out.namedFrom.contains($0) }
            out.hidden += more.hidden.filter { !out.hidden.contains($0) }
            out.kept += more.kept.filter { !out.kept.contains($0) }
            out.known += more.known.filter { !out.known.contains($0) }
            out.lines += more.lines.filter { !out.lines.contains($0) }
            out.notes.merge(more.notes) { a, b in a == b || a.hasSuffix("\n" + b) ? a : a + "\n" + b }
            for t in more.ties {
                if !out.ties.contains(where: { Set([$0.a, $0.b]) == Set([t.a, t.b]) }) { out.ties.append(t) }
            }
            out.when.merge(more.when) { a, _ in a }
            out.replaced.merge(more.replaced) { a, _ in a }
        }
        out.hidden.removeAll { !stay.isDisjoint(with: $0) }
        // One that was in every part is kept once.
        for f in parts.flatMap(\.edits.foreign) where !out.foreign.contains(where: { $0 == f || f["id"] != nil && $0["id"] == f["id"] }) { out.foreign.append(f) }
        let kept = Set(out.kept.map(\.spelling))
        out.known.removeAll(where: kept.contains)
        return out
    }

    /// The edits for one part of a book taken apart: what was kept in it, and all that is about names.
    public func part(_ range: Range<Double>) -> CastEdits {
        var out = self
        out.kept = kept.filter { range.contains($0.at) }
        out.lines = lines.filter { f in (f.times.first ?? f.kept.first?.at).map(range.contains) ?? false }
        // Their names are looked for here as well.
        let there = Set(out.kept.map(\.spelling) + out.lines.compactMap(\.to))
        out.known = Set(known + kept.map(\.spelling) + lines.compactMap(\.to)).subtracting(there).sorted()
        out.ideas = ideas.compactMap { idea in
            var mine = idea
            mine.moments = idea.moments.filter { range.contains($0.at) }
            // One with no moments at all stays with the first part.
            return mine.moments.isEmpty && !(idea.moments.isEmpty && range.lowerBound == 0) ? nil : mine
        }
        let gone = Set(ideas.map(\.key)).subtracting(out.ideas.map(\.key))
        for key in gone { out.notes[key] = nil }
        out.ties.removeAll { gone.contains($0.a) || gone.contains($0.b) }
        // Another book from now on, with a record of its own.
        out.ledger = [:]
        return out.moved(by: -range.lowerBound)
    }
}

extension Story {
    /// Without the places and things, for what is said about people.
    var peopleOnly: Story {
        let others = Set(people.filter { $0.kind != .person }.map(\.id))
        guard !others.isEmpty else { return self }
        var out = self
        out.people.removeAll { others.contains($0.id) }
        for i in out.scenes.indices { out.scenes[i].people.removeAll(where: others.contains) }
        out.links.removeAll { others.contains($0.a) || others.contains($0.b) }
        return out
    }
}

// MARK: The map

/// Who and what counts as there for a moment: heard named from this long before it to this long after, in the same scene.
/// Measured on five books. A whole scene is often a chapter, and everyone in the chapter is not who the moment is about.
let thereBefore = 120.0, thereAfter = 60.0
/// Moments of two ideas this close are one moment.
let sameMoment = 60.0

/// Everything on the book map so far: people, places and things as `castEntries` has them, then ideas, most moments first, all
/// linked to each other. Without `showPeople` the people the app found are left out, and the places and things of
/// a map made elsewhere; those the listener kept stay.
/// Only what was heard, before the place.
public func bookMap(_ story: Story, listened: Listened, place: Double, edits: CastEdits, words: [TimedWord]?, marks: [Mark] = [], showPeople: Bool = true,
                    passages: Bool = true, memo: CastUses? = nil) -> [CastEntry] {
    let edited = story.applying(edits, words: words, memo: memo), book = memo?.book(words, listened, place) ?? CastBook(words: words, listened: listened, place: place)
    var all = castEntries(edited, in: book, edits: edits, passages: passages)
    if !showPeople {
        let known = Set(edits.known)
        all.removeAll { e in
            let p = e.person
            guard p.kept.isEmpty, known.isDisjoint(with: p.spellings.keys) else { return false }
            return p.kind == .person || p.madeKind != nil && e.note == nil && !p.spellings.keys.contains { edits.kinds[$0] != nil }
        }
        let left = Set(all.map(\.id))
        for i in all.indices {
            all[i].linked.removeAll { !left.contains($0.id) }
            all[i].often.removeAll { !left.contains($0.id) }
        }
    }
    guard !edits.ideas.isEmpty else { return all }
    let byID = Dictionary(marks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), scenes = edited.scenes.sorted { $0.start < $1.start }

    /// Its moments heard, in order; nil when it has some and all of them are from further on.
    func lines(_ idea: MapIdea) -> [CastPassage]? {
        var out: [CastPassage] = [], later = false
        for m in idea.moments {
            if let id = m.mark {
                // In the bin, it waits there.
                guard let mark = byID[id], mark.binned == nil else {
                    if m.at >= place + 1 { later = true }
                    continue
                }
                guard mark.pressed <= place + 1 else { later = true; continue }
                var line = CastPassage(at: mark.trimmed == true ? mark.start : mark.pressed, text: mark.text, range: mark.start...max(mark.end, mark.start + 1), mark: id, moment: m)
                if mark.end > place {
                    // It runs on past the place: only what was said before it.
                    line.text = (words ?? []).filter { $0.start >= mark.start - 0.05 && $0.start < place }.map(\.text).joined(separator: " ")
                    line.range = min(mark.start, place)...place
                }
                out.append(line)
            } else {
                // The listener was there when they kept it, whether or not they had listened up to it.
                guard m.at < place else { later = true; continue }
                let near = book.spoken(at: m.at)
                out.append(CastPassage(at: m.at, text: near?.text ?? "", range: near?.range ?? max(0, m.at - 10)...max(0, m.at + 2), keeps: [CastKept(at: m.at, spelling: idea.key)], moment: m, theirs: edits.isTheirs(m, idea.id)))
            }
        }
        return out.isEmpty && later ? nil : out.sorted { $0.at < $1.at }
    }
    /// From two minutes before to one after, inside the scene.
    func near(_ t: Double) -> ClosedRange<Double>? {
        var lo = 0, hi = scenes.count
        while lo < hi { let mid = (lo + hi) / 2; if scenes[mid].start <= t + 0.001 { lo = mid + 1 } else { hi = mid } }
        var from = t - thereBefore, to = min(t + thereAfter, place)
        if lo > 0 {
            let s = scenes[lo - 1]
            // Well past the end of the last scene there are words the story has not been made from yet.
            if t <= s.end + 10 { from = max(from, s.start); to = min(to, max(s.end, t)) } else { from = max(from, s.end + 0.01) }
        }
        if lo < scenes.count { to = min(to, scenes[lo].start - 0.01) }
        return from <= to ? from...to : nil
    }

    var ideas: [(idea: MapIdea, entry: CastEntry, lines: [CastPassage])] = []
    for (i, idea) in edits.ideas.enumerated() {
        guard let mine = lines(idea) else { continue }
        // Ids below zero, so none is a person's.
        var p = Person(id: -1 - i, name: idea.name, spellings: [idea.key: max(1, mine.count)], mentions: mine.map(\.at), narrator: false, narrated: [])
        p.kind = .idea
        p.typedName = true
        var entry = CastEntry(person: p, count: mine.count, first: mine.first?.at ?? 0, last: mine.last?.at ?? 0, often: [], passages: passages ? mine.reversed() : [], spellings: [])
        entry.note = edits.note(p)
        ideas.append((idea, entry, mine))
    }
    if passages {
        // What was said of an idea and another, found by where they are: everyone, then the ideas.
        var said = [[Int: CastTie]](repeating: [:], count: ideas.count)
        for (pair, tie) in edits.ties(among: all.map(\.person) + ideas.map(\.entry.person)) {
            for (one, other) in [(pair[0], pair[1]), (pair[1], pair[0])] where one >= all.count { said[one - all.count][other] = tie }
        }
        // Those only near each other, as many as a book could have.
        var room = Story.mostPairs
        for i in ideas.indices {
            let mine = ideas[i].lines, windows = mine.map { near($0.at) }, p = ideas[i].entry.person
            for j in all.indices {
                let own = said[i][j]
                guard own != nil || room > 0 else { continue }
                let who = all[j], narrated = who.person.narrator ? who.person.narrated.filter(book.heard.has).sorted() : []
                let there = windows.indices.filter { w in windows[w].map { r in holds(who.times, r) || holds(narrated, r) } ?? false }
                let tie = own.flatMap { edits.said($0, from: p) }
                guard tie != nil || (!there.isEmpty && there.count >= min(2, mine.count)) else { continue }
                if tie == nil { room -= 1 }
                let first = there.first.map { mine[$0] }
                ideas[i].entry.linked.append(CastLinked(id: who.id, name: who.person.name, scenes: there.count, label: tie?.label, kind: tie?.kind, together: first,
                                                        from: .idea, what: who.person.kind, mine: tie?.mine ?? false, theirs: tie?.theirs ?? false, moments: mine.count, times: there.map { mine[$0].at }))
                let back = own.flatMap { edits.said($0, from: who.person) }
                all[j].linked.append(CastLinked(id: p.id, name: p.name, scenes: there.count, label: back?.label, kind: back?.kind, together: first,
                                                from: who.person.kind, what: .idea, mine: back?.mine ?? false, theirs: back?.theirs ?? false, moments: mine.count, times: there.map { mine[$0].at }))
            }
            for k in ideas.indices where k != i {
                let tie = said[i][all.count + k].flatMap { edits.said($0, from: p) }
                guard tie != nil || room > 0 else { continue }
                let other = ideas[k]
                func shares(_ a: CastPassage, _ b: CastPassage) -> Bool { a.mark != nil && a.mark == b.mark || abs(a.at - b.at) <= sameMoment }
                let here = mine.filter { a in other.lines.contains { shares(a, $0) } }, there = other.lines.filter { b in mine.contains { shares($0, b) } }
                guard tie != nil || !here.isEmpty else { continue }
                if tie == nil { room -= 1 }
                ideas[i].entry.linked.append(CastLinked(id: other.entry.id, name: other.idea.name, scenes: min(here.count, there.count), label: tie?.label, kind: tie?.kind,
                                                        together: here.first, from: .idea, what: .idea, mine: tie?.mine ?? false, theirs: tie?.theirs ?? false, moments: mine.count, times: here.map(\.at)))
            }
        }
        for i in ideas.indices { ideas[i].entry.linked.sort(by: CastLinked.before) }
        for j in all.indices { all[j].linked.sort(by: CastLinked.before) }
        if let words {
            let said = linesSaying(ideas.map { ($0.idea.name, $0.lines) }, words: words, book: book)
            for i in ideas.indices { ideas[i].entry.said = said[i] }
        }
    }
    return all + ideas.map(\.entry).sorted { $0.count != $1.count ? $0.count > $1.count : $0.person.name.localizedStandardCompare($1.person.name) == .orderedAscending }
}

/// Whether any of these, in order, is in `range`.
private func holds(_ times: [Double], _ range: ClosedRange<Double>) -> Bool {
    var lo = 0, hi = times.count
    while lo < hi { let mid = (lo + hi) / 2; if times[mid] < range.lowerBound - 0.001 { lo = mid + 1 } else { hi = mid } }
    return lo < times.count && times[lo] <= range.upperBound + 0.001
}

extension CastEntry {
    /// Under an idea's name in the list: the link said of it ("Against loneliness, you said"), or the two it is most linked to.
    public var about: String? {
        if let said = linked.first(where: { $0.mine && $0.what == .idea && $0.label != nil }), let label = said.label {
            return label.prefix(1).uppercased() + label.dropFirst() + (said.kind == nil ? "" : " " + inSentence(said.name, .idea)) + (said.isYours ? ", you said" : "")
        }
        let shared = linked.filter { $0.scenes > 0 }.sorted { $0.scenes != $1.scenes ? $0.scenes > $1.scenes : $0.name < $1.name }
        let two = (shared.isEmpty ? linked : shared).prefix(2)
        guard let first = two.first else { return nil }
        return ([first.name] + two.dropFirst().map { inSentence($0.name, $0.what) }).joined(separator: ", ")
    }
}

/// A name as it goes inside a sentence: "the harbour", "loneliness"; a person's, and a name of several words, stays as it is.
func inSentence(_ name: String, _ kind: MapKind) -> String {
    guard kind != .person, name.hasPrefix("The ") || (kind == .idea && !name.contains(" ") && name.dropFirst().allSatisfy { !$0.isUppercase }) else { return name }
    return name.prefix(1).lowercased() + name.dropFirst()
}

// MARK: Lines that say an idea's word

/// The forms of an idea's word, in lower case: "duties" and "dutiful" for duty, "lonely" for loneliness.
func ideaForms(_ name: String) -> Set<String> {
    let w = name.lowercased()
    guard w.count >= 3, w.allSatisfy(\.isLetter) else { return [w] }
    var roots = [w]
    func root(_ end: String, _ put: String = "", least: Int = 4) {
        if w.hasSuffix(end) { let r = w.dropLast(end.count) + put; if r.count >= least { roots.append(String(r)) } }
    }
    root("iness", "y"); root("ness"); root("ful"); root("less"); root("ies", "y"); root("ity"); root("ity", "e"); root("s")
    if !w.hasSuffix("ity") { root("y") }
    var out = Set(roots)
    for r in roots {
        for end in ["s", "ed", "ing", "ful", "less", "ness", "ly", "y"] { out.insert(r + end) }
        if r.hasSuffix("e") { for end in ["d", "ing", "y"] { out.insert(String(r.dropLast()) + (end == "d" ? "ed" : end)) } }
        if r.hasSuffix("y") { for end in ["ies", "ied", "iness", "ily", "iful"] { out.insert(String(r.dropLast()) + end) } }
        if ["s", "x", "ch", "sh"].contains(where: r.hasSuffix) { out.insert(r + "es") }
    }
    return out
}

/// For each idea, the sentences heard that say its word and hold none of its moments. One pass over the words for all of them.
func linesSaying(_ ideas: [(name: String, lines: [CastPassage])], words: [TimedWord], book: CastBook) -> [IdeaSaid?] {
    var forms: [String: [Int]] = [:], longer: [String: [(Int, [String])]] = [:]
    for (i, idea) in ideas.enumerated() {
        let parts = Spelling.words(idea.name).map { $0.lowercased() }
        if parts.count == 1 { for f in ideaForms(parts[0]) { forms[f, default: []].append(i) } } else if let first = parts.first { longer[first, default: []].append((i, parts)) }
    }
    var found = [[(start: Double, form: String)]](repeating: [], count: ideas.count), room = 100_000
    // Many ideas can be one common word, said in every line: no more lines than anyone reads.
    for i in words.indices where room > 0 {
        let low = Spelling.bare(words[i].text).lowercased()
        for k in forms[low] ?? [] { found[k].append((words[i].start, low)); room -= 1 }
        for (k, parts) in longer[low] ?? [] where i + parts.count <= words.count {
            if parts.indices.allSatisfy({ Spelling.bare(words[i + $0].text).lowercased() == parts[$0] }) { found[k].append((words[i].start, ideas[k].name.lowercased())); room -= 1 }
        }
    }
    return ideas.indices.map { k in
        var counts: [String: Int] = [:], lines: [CastPassage] = [], first: [String: Double] = [:]
        for (t, form) in found[k] where book.heard.has(t) {
            guard let s = CastBook.find(t, in: book.sentences) else { continue }
            let range = s.start...max(s.start, s.end)
            if ideas[k].lines.contains(where: { $0.range.overlaps(range) }) { continue }
            counts[form, default: 0] += 1
            first[form] = first[form] ?? t
            if lines.last?.range != range { lines.append(CastPassage(at: t, text: s.text, range: range)) }
        }
        guard let word = counts.max(by: { $0.value != $1.value ? $0.value < $1.value : first[$0.key]! > first[$1.key]! })?.key else { return nil }
        return IdeaSaid(word: word.prefix(1).uppercased() + word.dropFirst(), lines: lines.reversed())
    }
}

// MARK: Guessing

/// Whether the book says this in lower case, so a thing or place of this name is not someone who has it: a rose, and Rose.
public func isCommonWord(_ name: String, in words: [TimedWord]) -> Bool {
    let parts = Spelling.words(CastEdits.withoutArticle(CastEdits.typed(name))).map { $0.lowercased() }
    guard let first = parts.first, let last = parts.last else { return false }
    return words.indices.contains { i in
        guard words[i].text.contains(first), i + parts.count <= words.count else { return false }
        return Spelling.bare(words[i].text) == first && Spelling.bare(words[i + parts.count - 1].text) == last
            && parts.indices.allSatisfy { Spelling.bare(words[i + $0].text) == parts[$0] }
    }
}

/// What a word typed in most likely is, from the words heard: a name on Person or Place, a common word on Idea, and something
/// with its article on Thing. Only the start of the choice; the listener has the last word.
public func guessKind(_ name: String, words: [TimedWord], tag: ([StoryNames.Line]) -> [NameHit] = StoryNames.hits,
                      known: (String) -> Bool = isEnglishWord) -> MapKind {
    let typed = CastEdits.typed(name), bare = CastEdits.withoutArticle(typed), parts = Spelling.words(bare).map { $0.lowercased() }
    guard let first = parts.first else { return .idea }
    var capital = 0, lower = 0, near: [Range<Int>] = []
    for i in words.indices where words[i].text.count >= first.count {
        let here = Spelling.bare(words[i].text)
        guard here.lowercased() == first, i + parts.count <= words.count,
              parts.indices.dropFirst().allSatisfy({ Spelling.bare(words[i + $0].text).lowercased() == parts[$0] }) else { continue }
        // At the start of a sentence every word has a capital.
        let starts = i == 0 || Sentences.ends(words[i - 1].text)
        if here.first?.isUppercase != true { lower += 1 } else if !starts { capital += 1 } else if near.isEmpty { near.append(max(0, i - 12)..<min(words.count, i + 12)) }
        if here.first?.isUppercase == true, !starts, near.count < 12 { near.append(max(0, i - 12)..<min(words.count, i + 12)) }
    }
    if capital > lower {
        let lines = near.map { r in (text: words[r].map(\.text).joined(separator: " "), start: words[r.lowerBound].start, end: words[r.upperBound - 1].end) }
        let hits = tag(lines).filter { $0.name.lowercased().contains(first) }, places = hits.filter { $0.kind == .place }.count
        if places > hits.filter({ $0.kind == .person }).count { return .place }
        return bare == typed ? .person : .thing
    }
    if bare != typed { return .thing }
    if lower > 0 || parts.count > 2 { return .idea }
    // Never heard: a word the language has is an idea, and one it does not have is a name. A device without the word list knows no
    // words at all, which says nothing.
    return !known(parts.joined(separator: " ")) && known("house") ? .person : .idea
}

/// The language has this word, as far as this device can tell.
public func isEnglishWord(_ text: String) -> Bool {
    let tagger = NLTagger(tagSchemes: [.lemma])
    tagger.string = text
    tagger.setLanguage(.english, range: text.startIndex..<text.endIndex)
    return tagger.tag(at: text.startIndex, unit: .word, scheme: .lemma).0 != nil
}

/// Under a name in the book map's list: "First heard Ch 1 · last heard Ch 9", or "Heard in Ch 1" when that is the only one.
public func heardWords(first: String, last: String) -> String {
    first == last ? "Heard in \(first)" : "First heard \(first) · last heard \(last)"
}
