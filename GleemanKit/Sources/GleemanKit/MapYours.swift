import Foundation

/// The record of one thing the listener kept on a map: which revision it is, and when it changed. Kept with the edits.
struct YoursLine: Codable, Equatable, Sendable {
    var revision: Int
    /// In thousandths of a second since 1970.
    var changed: Int
    var gone = false
    /// Of what it says, to tell when that changes.
    var hash: String
    /// The place in the book it was changed at.
    var at: Double?
    /// The newest revision both sides are known to have had.
    var agreed = 0
    /// What a newer app put in it that this one does not know: in what it says, and beside it.
    var inside: [String: JSONValue]?
    var beside: [String: JSONValue]?
}

extension CastEdits {
    typealias Part = (id: String, what: String, value: [String: JSONValue])

    /// Nothing kept: whatever its record says of things since taken away.
    public var isEmpty: Bool {
        var bare = self
        bare.ledger = [:]
        bare.when = [:]
        bare.replaced = [:]
        bare.dropped = 0
        bare.refused = []
        return bare == CastEdits()
    }

    // MARK: As entries

    static func group(_ what: String, _ g: [String]) -> Part { (what + ":" + g.sorted().joined(separator: "|"), what, ["names": .array(g.map(JSONValue.string))]) }
    static func part(_ k: CastKept) -> Part { ("kept:\(k.spelling)@\(String(format: "%.2f", k.at))", "kept", ["name": .string(k.spelling), "at": .number(k.at)]) }
    static func part(_ f: CastLineFix) -> Part {
        var v: [String: JSONValue] = ["times": .array(f.times.map(JSONValue.number)), "said": .array(f.said.map(JSONValue.string)),
                                      "kept": .array(f.kept.map { .object(["name": .string($0.spelling), "at": .number($0.at)]) })]
        if let to = f.to { v["to"] = .string(to) }
        return (CastFix.line(f).key + (f.times.isEmpty ? f.kept.map { String(format: "%.2f", $0.at) }.joined(separator: "|") : ""), "line", v)
    }
    static func part(_ t: CastTie) -> Part {
        var v: [String: JSONValue] = ["a": .string(t.a), "b": .string(t.b)]
        if let k = t.kind { v["kind"] = .string(k.rawValue) }
        if !t.word.isEmpty { v["word"] = .string(t.word) }
        if let gone = t.taken { v["taken"] = .string(gone) }
        return ("link:" + [t.a, t.b].sorted().joined(separator: "|"), "link", v)
    }
    static func part(_ m: MapMoment, _ idea: UUID) -> Part {
        var v: [String: JSONValue] = ["idea": .string(idea.uuidString), "at": .number(m.at)]
        if let mark = m.mark { v["mark"] = .string(mark.uuidString) }
        return ("moment:\(idea.uuidString):" + (m.mark?.uuidString ?? String(format: "%.2f", m.at)), "moment", v)
    }

    /// Everything kept, each with an id made from what it is, so the same thing has the same id everywhere.
    func parts() -> [Part] {
        var out: [Part] = names.sorted { $0.key < $1.key }.map { ("name:" + $0.key, "name", ["of": .string($0.key), "name": .string($0.value)]) }
        out += merged.map { Self.group("join", $0) }
        out += split.map { Self.group("split", $0) }
        out += namedFrom.filter { !$0.isEmpty }.map { ("namedby:" + $0[0], "namedby", ["names": .array($0.map(JSONValue.string))]) }
        out += hidden.map { Self.group("out", $0) }
        out += kept.map(Self.part)
        out += known.map { ("known:" + $0, "known", ["name": .string($0)]) }
        out += lines.map(Self.part)
        out += notes.sorted { $0.key < $1.key }.map { ("note:" + $0.key, "note", ["of": .string($0.key), "text": .string($0.value)]) }
        out += ties.map(Self.part)
        out += kinds.sorted { $0.key < $1.key }.map { ("kind:" + $0.key, "kind", ["of": .string($0.key), "kind": .string($0.value.rawValue)]) }
        for i in ideas {
            out.append(("idea:" + i.id.uuidString, "idea", ["name": .string(i.name), "made": .string(Self.text(Self.thousandths(i.made)))]))
            out += i.moments.map { Self.part($0, i.id) }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.id).inserted }
    }

    /// Takes one entry out.
    mutating func drop(_ id: String) { drop([id]) }

    /// Takes these entries out, with one look through each list however many there are.
    mutating func drop(_ ids: Set<String>) {
        var by: [Substring: [String]] = [:]
        for id in ids { if let colon = id.firstIndex(of: ":") { by[id[..<colon], default: []].append(String(id[id.index(after: colon)...])) } }
        func has(_ what: Substring) -> Bool { by[what] != nil }
        for k in by["name"] ?? [] { names[k] = nil }
        for k in by["note"] ?? [] { notes[k] = nil }
        for k in by["kind"] ?? [] { kinds[k] = nil }
        if has("join") { merged.removeAll { ids.contains(Self.group("join", $0).id) } }
        if has("split") { split.removeAll { ids.contains(Self.group("split", $0).id) } }
        if has("namedby") { namedFrom.removeAll { ids.contains("namedby:" + ($0.first ?? "")) } }
        if has("out") { hidden.removeAll { ids.contains(Self.group("out", $0).id) } }
        if has("kept") { kept.removeAll { ids.contains(Self.part($0).id) } }
        if has("known") { known.removeAll { ids.contains("known:" + $0) } }
        if has("line") { lines.removeAll { ids.contains(Self.part($0).id) } }
        if has("link") { ties.removeAll { ids.contains(Self.part($0).id) } }
        if has("moment") { for i in ideas.indices { let idea = ideas[i].id; ideas[i].moments.removeAll { ids.contains(Self.part($0, idea).id) } } }
        if has("idea") { ideas.removeAll { ids.contains("idea:" + $0.id.uuidString) } }
    }

    /// Puts one entry in, in place of what it was. False when it makes no sense to this app. `fresh`: nothing of this id is here.
    mutating func put(_ id: String, _ what: String, _ v: JSONValue, fresh: Bool = false) -> Bool {
        func text(_ k: String) -> String? { v[k]?.text.flatMap { $0.isEmpty ? nil : $0 } }
        // Under the id it came with, or it would be kept twice.
        func same(_ made: String) -> Bool { made == id }
        switch what {
        case "name":
            guard let of = text("of"), let name = text("name"), same("name:" + of) else { return false }
            names[of] = name
        case "note":
            guard let of = text("of"), let note = text("text"), same("note:" + of) else { return false }
            notes[of] = note
        case "kind":
            guard let of = text("of"), let kind = text("kind").flatMap(MapKind.init), same("kind:" + of) else { return false }
            kinds[of] = kind
        case "known":
            guard let name = text("name"), same("known:" + name) else { return false }
            if !fresh { drop(id) }
            known.append(name)
        case "kept":
            guard let name = text("name"), let at = v["at"]?.double else { return false }
            let one = CastKept(at: at, spelling: name)
            guard same(Self.part(one).id) else { return false }
            if !fresh { drop(id) }
            kept.append(one)
        case "join", "split", "namedby", "out":
            guard let g = v["names"]?.texts, !g.isEmpty, same(what == "namedby" ? "namedby:" + g[0] : Self.group(what, g).id) else { return false }
            if !fresh { drop(id) }
            switch what { case "join": merged.append(g); case "split": split.append(g); case "namedby": namedFrom.append(g); default: hidden.append(g) }
        case "line":
            guard let times = v["times"]?.list?.compactMap(\.double), let said = v["said"]?.texts, times.count == said.count else { return false }
            let names = (v["kept"]?.list ?? []).compactMap { k in k["at"]?.double.flatMap { at in k["name"]?.text.map { CastKept(at: at, spelling: $0) } } }
            let one = CastLineFix(times: times, said: said, to: text("to"), kept: names)
            guard same(Self.part(one).id) else { return false }
            if !fresh { drop(id) }
            lines.append(one)
        case "link":
            guard let a = text("a"), let b = text("b") else { return false }
            let said = text("kind"), kind = said.flatMap(CastTieKind.init)
            if said != nil, kind == nil { return false }
            let one = CastTie(a: a, b: b, kind: kind, word: text("word") ?? "", taken: text("taken"))
            guard same(Self.part(one).id) else { return false }
            if !fresh { drop(id) }
            ties.append(one)
        case "idea":
            guard let key = UUID(uuidString: String(id.dropFirst(5))), let name = text("name"), same("idea:" + key.uuidString) else { return false }
            let old = ideas.firstIndex { $0.id == key }, made = text("made").flatMap(Self.thousandths).map { Date(timeIntervalSince1970: Double($0) / 1000) }
            let idea = MapIdea(id: key, name: name, made: made ?? .now, moments: old.map { ideas[$0].moments } ?? [])
            if let old { ideas[old] = idea } else { ideas.append(idea) }
        case "moment":
            guard let idea = text("idea").flatMap(UUID.init), let at = v["at"]?.double else { return false }
            if !fresh { drop(id) }
            // Its idea was deleted: it went with it.
            if let i = ideas.firstIndex(where: { $0.id == idea }) { ideas[i].moments.append(MapMoment(at: at, mark: text("mark").flatMap(UUID.init))) }
        default: return false
        }
        return true
    }

    // MARK: The record

    static func thousandths(_ d: Date) -> Int { Int((d.timeIntervalSince1970 * 1000).rounded()) }
    private static func thousandths(_ s: String) -> Int? {
        ((try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(s, strategy: .iso8601))).map(thousandths)
    }
    /// A hair later, so it is never written a thousandth less than it is.
    static func text(_ t: Int) -> String { Date(timeIntervalSince1970: Double(t) / 1000 + 0.0002).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }

    private static func hash(_ value: [String: JSONValue]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in (try? encoder.encode(value)) ?? Data() { h = (h ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return String(h, radix: 16)
    }

    /// Gives what changed since the last time its next revision. `at` is the listener's place in the book.
    mutating func record(_ now: Date, at: Double?) {
        let time = Self.thousandths(now)
        var here = Set<String>(), step = 0
        for p in parts() {
            here.insert(p.id)
            let hash = Self.hash(p.value)
            // Those made one after another keep their order by when they changed, so it goes with them.
            let inOrder = ["join", "split", "namedby", "line", "link"].contains(p.what), time = inOrder ? time + step : time
            if let old = ledger[p.id] {
                guard old.gone || old.hash != hash else { continue }
                ledger[p.id] = YoursLine(revision: old.revision + 1, changed: time, hash: hash, at: at, agreed: old.agreed, inside: old.inside, beside: old.beside)
            } else {
                ledger[p.id] = YoursLine(revision: 1, changed: time, hash: hash, at: at)
            }
            if inOrder { step += 1 }
        }
        for (id, old) in ledger where !old.gone && !here.contains(id) {
            ledger[id] = YoursLine(revision: old.revision + 1, changed: time, gone: true, hash: "", at: at, agreed: old.agreed)
        }
    }

    // MARK: Both ways

    /// All of it as it is sent: what is there, and the ids of what was taken away. Stamp it first.
    func yours() -> [JSONValue] {
        func line(_ id: String, _ what: String, _ l: YoursLine, _ value: [String: JSONValue]?) -> JSONValue {
            var o = l.beside ?? [:]
            o["id"] = .string(id)
            o["what"] = .string(what)
            o["revision"] = .int(l.revision)
            o["changed"] = .string(Self.text(l.changed))
            if let at = l.at { o["at"] = .number(at) }
            if let value { o["value"] = .object(value.merging(l.inside ?? [:]) { a, _ in a }) } else { o["gone"] = .bool(true) }
            return .object(o)
        }
        // Joins and splits are made in the order they are in.
        let here = parts().compactMap { p in ledger[p.id].map { line(p.id, p.what, $0, p.value) } }
        let gone = ledger.filter(\.value.gone).sorted { $0.key < $1.key }.map { line($0.key, String($0.key.prefix { $0 != ":" }), $0.value, nil) }
        return here + gone + foreign
    }

    /// Both sides have what this one has now.
    mutating func inStep() { for id in ledger.keys { ledger[id]!.agreed = ledger[id]!.revision } }

    /// Joins what the other side has, entry by entry: the higher revision wins, and a tie goes to the later change. A note changed on
    /// both sides keeps both texts, and one written on one side and wiped on the other stays.
    mutating func take(_ theirs: [JSONValue], now: Date = .now) {
        record(now, at: nil)
        struct Theirs { var id: String, what: String, revision: Int, changed: Int, gone: Bool, all: JSONValue }
        let order = ["idea", "moment"]
        let all = theirs.compactMap { e -> Theirs? in
            guard let id = e["id"]?.text, let what = e["what"]?.text, let revision = e["revision"]?.whole, (1...1_000_000_000).contains(revision),
                  let changed = e["changed"]?.text.flatMap(Self.thousandths) else { return nil }
            return Theirs(id: id, what: what, revision: revision, changed: changed, gone: e["gone"] == .bool(true), all: e)
        }.sorted { a, b in
            let x = order.firstIndex(of: a.what) ?? -1, y = order.firstIndex(of: b.what) ?? -1
            return (x, a.changed) < (y, b.changed)
        }
        // Joins and splits are made in order, so theirs keep the order they came in where they changed at once.
        for t in all {
            var line = YoursLine(revision: t.revision, changed: t.changed, gone: t.gone, hash: "", at: t.all["at"]?.double, agreed: t.revision)
            if case .object(let o) = t.all {
                let more = o.filter { !["id", "what", "revision", "changed", "gone", "at", "value"].contains($0.key) }
                line.beside = more.isEmpty ? nil : more
            }
            let mine = ledger[t.id], value = t.all["value"] ?? .object([:])
            if t.what == "note", let mine, mine.revision > mine.agreed, t.revision > mine.agreed, let of = value["of"]?.text ?? t.id.split(separator: ":", maxSplits: 1).last.map(String.init) {
                let a = notes[of], b = t.gone ? nil : value["text"]?.text
                if a != b {
                    let first = (mine.changed, a ?? "") < (t.changed, b ?? "")
                    let both = [first ? a : b, first ? b : a].compactMap(\.self)
                    // One that holds the other already says it all.
                    let text = both.count == 2 && both[0].contains(both[1]) ? both[0] : both.count == 2 && both[1].contains(both[0]) ? both[1] : both.joined(separator: "\n")
                    notes[of] = text
                    line.revision = max(mine.revision, t.revision) + 1
                    line.agreed = line.revision
                    line.changed = max(mine.changed, t.changed)
                    line.inside = extra(value, "note", t.id)
                    line.hash = Self.hash(["of": .string(of), "text": .string(text)])
                    ledger[t.id] = line
                    continue
                }
            }
            if let mine, (mine.revision, mine.changed, mine.gone ? 0 : 1) >= (t.revision, t.changed, t.gone ? 0 : 1) {
                // Changed at one moment to two things: the same one wins on both sides.
                let tie = mine.revision == t.revision && mine.changed == t.changed && !mine.gone && !t.gone
                var other = self
                func more(_ inside: [String: JSONValue]?, _ beside: [String: JSONValue]?) -> String { Self.hash(["inside": .object(inside ?? [:]), "beside": .object(beside ?? [:])]) }
                guard tie, other.put(t.id, t.what, value), let p = other.parts().first(where: { $0.id == t.id }),
                      (Self.hash(p.value), more(extra(value, t.what, t.id), line.beside)) > (mine.hash, more(mine.inside, mine.beside)) else {
                    ledger[t.id]!.agreed = max(mine.agreed, t.revision)
                    continue
                }
            }
            if t.gone {
                drop(t.id)
                foreign.removeAll { $0["id"]?.text == t.id }
                ledger[t.id] = line
            } else if put(t.id, t.what, value) {
                guard let p = parts().first(where: { $0.id == t.id }) else { continue }
                line.hash = Self.hash(p.value)
                line.inside = extra(value, t.what, t.id)
                ledger[t.id] = line
                if ["name", "join", "split", "line"].contains(t.what) || t.what == "out" {
                    let key = t.what == "join" ? "merge" + t.id.dropFirst(4) : t.what == "out" ? "hide" + t.id.dropFirst(3) : t.id
                    when[key] = Date(timeIntervalSince1970: Double(t.changed) / 1000)
                }
            } else if (foreign.first { $0["id"]?.text == t.id }?["revision"]?.whole ?? 0) <= t.revision {
                // Not known here: carried along as it is.
                foreign.removeAll { $0["id"]?.text == t.id }
                foreign.append(t.all)
                if ledger[t.id]?.gone == true { ledger[t.id] = nil }
            }
        }
        oneOfEachIdea()
        inOneOrder()
        record(now, at: nil)
    }

    /// Joins and splits are made one after another, so both sides need the same order: by when each changed, then by id.
    private mutating func inOneOrder() {
        func order<T>(_ all: [T], _ id: (T) -> String) -> [T] {
            all.map { one in let i = id(one); return (ledger[i]?.changed ?? .max, i, one) }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
        }
        merged = order(merged) { Self.group("join", $0).id }
        split = order(split) { Self.group("split", $0).id }
        namedFrom = order(namedFrom) { "namedby:" + ($0.first ?? "") }
        lines = order(lines) { Self.part($0).id }
        ties = order(ties) { Self.part($0).id }
    }

    /// What is in an entry that this app does not know.
    private func extra(_ value: JSONValue, _ what: String, _ id: String) -> [String: JSONValue]? {
        let known: [String: Set<String>] = ["name": ["of", "name"], "note": ["of", "text"], "kind": ["of", "kind"], "known": ["name"], "kept": ["name", "at"], "line": ["times", "said", "to", "kept"],
                                            "link": ["a", "b", "kind", "word", "taken"], "idea": ["name", "made"], "moment": ["idea", "at", "mark"]]
        guard case .object(let o) = value else { return nil }
        let more = o.filter { !(known[what] ?? ["names"]).contains($0.key) }
        return more.isEmpty ? nil : more
    }

    /// Two ideas of one name, one made on each side, become the one whose id comes first, so both sides end with the same.
    private mutating func oneOfEachIdea() {
        var first: [String: MapIdea] = [:], keys: [String: String] = [:]
        for idea in ideas.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            if let same = first[idea.name.lowercased()] { keys[idea.key] = same.key } else { first[idea.name.lowercased()] = idea }
        }
        guard !keys.isEmpty else { return }
        var out = respelled(keys)
        for idea in ideas {
            guard let to = keys[idea.key], let i = out.ideas.firstIndex(where: { $0.key == to }) else { continue }
            out.ideas[i].moments += idea.moments.filter { !out.ideas[i].moments.contains($0) }
        }
        out.ideas.removeAll { keys[$0.key] != nil }
        // Two links to what is one idea now: the one changed last, then the same one on both sides.
        var best: [String: (changed: Int, hash: String, at: Int)] = [:]
        for (i, t) in ties.enumerated() {
            let old = Self.part(t), new = Self.part(out.ties[i]), one = (changed: ledger[old.id]?.changed ?? 0, hash: Self.hash(new.value), at: i)
            if best[new.id].map({ ($0.changed, $0.hash) < (one.changed, one.hash) }) ?? true { best[new.id] = one }
        }
        let stay = Set(best.values.map(\.at))
        out.ties = out.ties.indices.filter(stay.contains).map { out.ties[$0] }
        self = out
    }
}
