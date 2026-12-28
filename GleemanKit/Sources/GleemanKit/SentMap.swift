import CryptoKit
import Foundation
import os

/// A map someone sent, as it was opened: which book it is for, and the file itself. It says nothing of what is in it.
public struct SentMap: Identifiable, Sendable {
    public let id = UUID()
    public let title: String
    public let author: String
    public let seconds: Double?
    let files: [String]
    let data: Data

    /// The largest map of a very long book is a few MB.
    public static let largest = 16_000_000

    /// Nil when it is no book map, one from a newer version, or one that does not say which recording it is for.
    public init?(_ data: Data) {
        guard data.count <= Self.largest, let head = try? JSONDecoder().decode(BookmapHead.self, from: data), let made = try? JSONDecoder().decode(MadeMap.self, from: data), !made.files.isEmpty else { return nil }
        let book = head.book
        title = String((book?["title"]?.text ?? "").prefix(200))
        author = String((book?["authors"]?.texts ?? []).joined(separator: ", ").prefix(200))
        seconds = book?["seconds"]?.double
        files = made.files
        self.data = data
    }
}

extension MapDoor {
    static let sentName = "sent.bookmap"
    var sentFile: URL { map.deletingLastPathComponent().appending(path: Self.sentName) }

    // MARK: Opening one

    /// One that was sent is kept already: another takes its place.
    public var hasSent: Bool { FileManager.default.fileExists(atPath: sentFile.path) }

    /// Reads which recording it is while its files are here, so it is still known once they are gone.
    public func know() { _ = prints }

    /// Whether the map is for this very recording.
    public func matches(_ sent: SentMap) -> Bool {
        let known = book.files.map(\.fingerprint)
        if known == sent.files { return true }
        // Only a book that may be it has its files read: a library can have thousands.
        guard known.contains(where: Self.standsIn), known.count == sent.files.count, let seconds = sent.seconds, abs(book.duration - seconds) < 5 else { return false }
        return prints == sent.files
    }

    /// Keeps it beside the listener's edits, in place of one sent before.
    public func use(_ sent: SentMap) throws {
        try FileManager.default.createDirectory(at: sentFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try sent.data.write(to: sentFile, options: .atomic)
        Self.forget()
    }

    // MARK: What its sender wrote

    /// The listener's edits, over what the sender of a map wrote as far as it was reached.
    public func edits(listened: Listened, place: Double) -> CastEdits { laid(over: CastEdits.read(map), listened: listened, place: place) }

    /// As above, over these edits. `settle` takes them apart again after a change.
    public func laid(over own: CastEdits, listened: Listened, place: Double) -> CastEdits {
        guard let there = senders, !there.entries.isEmpty, there.files == prints else { return own }
        let all = there.entries
        let near = Heard(stretches: listened.upTo(place), place: place).near, end = isDone(at: place)
        var out = own
        // One that does not say where it was written waits for the end, as any fact does.
        out.lay(all.filter { end || $0["at"]?.double.map(near.has) ?? false })
        return out
    }

    struct Senders: Sendable { var path: String, size: Int, changed: Date, files: [String?], entries: [JSONValue] }
    /// The last one read: the file of a long book takes a while to read.
    static let lastSenders = OSAllocatedUnfairLock<Senders?>(initialState: nil)

    /// What the sender wrote, all of it, and the recording it is for.
    private var senders: Senders? {
        guard let about = try? FileManager.default.attributesOfItem(atPath: sentFile.path), let size = (about[.size] as? NSNumber)?.intValue,
              let changed = about[.modificationDate] as? Date else { return nil }
        if let last = Self.lastSenders.withLock({ $0 }), last.path == sentFile.path, last.size == size, last.changed == changed { return last }
        guard let data = try? Data(contentsOf: sentFile), let head = try? JSONDecoder().decode(BookmapHead.self, from: data) else { return nil }
        let read = Senders(path: sentFile.path, size: size, changed: changed, files: head.files, entries: head.entries)
        Self.lastSenders.withLock { $0 = read }
        return read
    }

    // MARK: Sending one

    /// Which recording it is can be told, or nobody could open the map.
    public var canSend: Bool { !book.files.isEmpty && !prints.contains(where: Self.standsIn) }

    /// The map as far as the listener is, for someone with the same recording: what this app or the Mac found and they have seen (`people`:
    /// it shows), and if they say so their names and links, and their notes and ideas.
    func sending(listened: Listened, place: Double, words: [TimedWord]?, people: Bool, edits: CastEdits, names: Bool, notes: Bool, now: Date = .now) throws -> Data? {
        try going(listened: listened, place: place, words: words, people: people, edits: edits, now: now)?.data(names: names, notes: notes)
    }

    /// As above, with the two switches still to be chosen.
    public func going(listened: Listened, place: Double, words: [TimedWord]?, people: Bool, edits: CastEdits, now: Date = .now) -> MapToSend? {
        guard canSend else { return nil }
        let heard = Heard(stretches: listened.upTo(place), place: place), own = Story.read(folder.appending(path: Story.fileName))
        let made = people ? whole(own, heard: heard, listened: listened, words: words, finding: true, sure: true) ?? MadeMap() : MadeMap()
        var about: [String: JSONValue] = ["title": .string(book.title), "seconds": .number(book.duration),
                                          "files": .array(zip(prints, book.files).map { .object(["fingerprint": .string($0), "seconds": .number($1.duration)]) })]
        if !book.author.isEmpty { about["authors"] = .array([.string(book.author)]) }
        if !book.narrator.isEmpty { about["narrator"] = .string(book.narrator) }
        if let series = book.series { about["series"] = .string(series) }
        if let isbn = book.numbers?.isbn { about["isbn"] = .string(isbn) }
        if let asin = book.numbers?.asin { about["asin"] = .string(asin) }
        var layer = made.seen(heard, end: isDone(at: place), own: own)
        layer["by"] = .object(["app": .string("Gleeman"), "when": .string(now.ISO8601Format()), "read": .number(place)])
        var mine = edits
        let furthest = listened.furthest(place)
        mine.stamp(now, at: furthest)
        let entries = mine.leaving(upTo: place, unknown: furthest, spelled: spelling(layer, own: own, made: made, edits: edits, before: place))
        return MapToSend(root: ["format": .string(BookmapFile.format), "version": .int(BookmapFile.version), "book": .object(about), "made": .object(layer)],
                         entries: entries, now: now,
                         typed: Set((edits.kept.map(\.spelling) + edits.known + edits.lines.compactMap(\.to)).map(Self.bare)).subtracting(Self.names(layer).map(Self.bare)), counts: MapGoing(entries))
    }

    private static func bare(_ s: String) -> String { CastEdits.withoutArticle(s).lowercased() }
    private static func names(_ layer: [String: JSONValue]) -> [String] { (layer["things"]?.list ?? []).flatMap { ($0["names"]?.list ?? []).compactMap { $0["name"]?.text } } }

    /// How a spelling is written in a map that goes: one that is in it, or was typed, as it is; one still to come as one of the same
    /// person that is there. Nil when they have none. What is kept on someone can be under a name the listener has not heard yet.
    private func spelling(_ layer: [String: JSONValue], own: Story?, made: MadeMap, edits: CastEdits, before place: Double) -> (String) -> String? {
        let bare = Self.bare, there = Self.names(layer) + edits.kept.filter { $0.at <= place }.map(\.spelling) + edits.known
        let known = Set(there), loose = Set(there.map(bare))
        func has(_ s: String) -> Bool { s.isEmpty || s.hasPrefix("idea:") || known.contains(s) || loose.contains(bare(s)) }
        var other: [String: String] = [:]
        for names in (own?.people ?? []).map(CastEdits.ordered) + made.things.map({ $0.names.map(\.name) }) {
            guard let one = names.first(where: known.contains) else { continue }
            for n in names where !has(n) && other[n] == nil { other[n] = one }
        }
        return { has($0) ? $0 : other[$0] }
    }

    /// "The Salt Ledger.bookmap".
    public static func fileName(for title: String) -> String {
        var name = Sending.safe(title)
        // A file's name has room for 255 bytes, fewer once it is copied about.
        while name.utf8.count > 180 { name.removeLast() }
        return "\(name.isEmpty ? "Book map" : name).bookmap"
    }
}

extension Heard {
    /// With the short parts passed over counted in.
    var near: Heard {
        var reached: [ClosedRange<Double>] = [], passed = 0.0
        for s in stretches {
            let last = reached.last
            passed += max(0, s.lowerBound - (last?.upperBound ?? 0))
            if passed > MapDoor.skip { reached.append(s) }
            else if let last { reached[reached.count - 1] = last.lowerBound...max(last.upperBound, s.upperBound) }
            else { reached.append(0...s.upperBound) }
            if s.upperBound - s.lowerBound >= MapDoor.skip { passed = 0 }
        }
        return Heard(stretches: reached, place: place)
    }
}

extension MadeMap {
    /// With what the phone found by itself after `read`, the place this map was made up to: those it has go on, and, with `finding`,
    /// people it does not have are added. A map made from part of a book never hides the rest of it. `sure` leaves out someone whose story
    /// does not say which of their names was said when.
    func extended(by own: Story, after read: Double, heard: Heard, finding: Bool, sure: Bool = false) -> MadeMap {
        var out = self, holder: [String: Int] = [:]
        for (i, t) in things.enumerated() { for n in t.names where holder[n.name] == nil { holder[n.name] = i } }
        for p in own.people {
            let known = CastEdits.ordered(p)
            guard let lead = known.first, !sure || known.count == 1 || p.mentionSpellings.count == p.mentions.count else { continue }
            let all = zip(p.mentions, CastEdits.said(p)).filter { heard.has($0.0) && (!sure || known.count == 1 || !$0.1.isEmpty) }.map { (at: $0.0, name: $0.1.isEmpty ? lead : $0.1) }
            let at = known.lazy.compactMap({ holder[$0] }).first
            guard at != nil || finding else { continue }
            // A map from before families were told apart has her uses as the surname's: those are not said twice.
            func there(_ use: (at: Double, name: String)) -> Bool {
                guard let surname = Spelling.words(use.name).last, Families.call(use.name, surname) != nil, let i = holder[surname],
                      let said = things.indices.contains(i) ? things[i].names.first(where: { $0.name == surname })?.said : nil else { return false }
                return Story.first(said, from: use.at - 0.6, to: use.at + 0.6) != nil
            }
            let said = Dictionary(grouping: at == nil ? all.filter { !there($0) } : all.filter { $0.at > read }, by: \.name).mapValues { $0.map(\.at).sorted() }.sorted { $0.key < $1.key }
            guard !said.isEmpty else { continue }
            let i = at ?? out.things.count
            if at == nil { out.things.append(Thing(kind: MapKind.person.rawValue, names: [])) }
            for (name, times) in said {
                if let j = out.things[i].names.firstIndex(where: { $0.name == name }) { out.things[i].names[j].said = Set(out.things[i].names[j].said + times).sorted() }
                else if holder[name] == nil { out.things[i].names.append(Name(name: name, proper: true, told: Told(places: [times[0]]), said: times)); holder[name] = i }
            }
        }
        out.read = nil
        return out
    }

    /// The scenes begun before the place: the phone's own, which know their last lines, and the map's where the phone has none.
    func scenes(with own: Story?, before place: Double) -> [Scene] {
        var out = (own?.scenes ?? []).filter { $0.start < place }
        let there = out
        out += scenes.filter { s in s.from < place && !there.contains { $0.start < s.to && $0.end > s.from } }
            .map { Scene(start: $0.from, end: $0.to, people: [], lastLine: "", lastLineStart: -1) }
        for i in out.indices where out[i].end > place {
            // Its last line is still to come: what was heard of it is looked up by whoever needs it.
            out[i].end = place
            out[i].lastLine = ""
            out[i].lastLineStart = -1
        }
        return out.sorted { $0.start < $1.start }
    }

    /// What was told and heard, written out. Only fields this app knows: one it does not know could give something away.
    func seen(_ heard: Heard, end: Bool, own: Story?) -> [String: JSONValue] {
        let near = heard.near
        func told(_ t: Told) -> Bool { end || (t.places?.allSatisfy(near.has) ?? false) }
        func dated(_ o: [String: JSONValue], _ t: Told) -> JSONValue {
            var o = o
            if let from = t.from, let places = t.places { o["from"] = .number(from); o["evidence"] = .array(places.map(JSONValue.number)) }
            return .object(o)
        }
        var owner: [String: Int] = [:], twice = Set<String>()
        for (i, t) in things.enumerated() { for n in t.names { if let other = owner[n.name], other != i { twice.insert(n.name) } else { owner[n.name] = i } } }
        var here = Set<String>()
        let shown = things.compactMap { t -> JSONValue? in
            guard let kind = MapKind(rawValue: t.kind), kind != .idea else { return nil }
            let names = t.names.filter { told($0.told) }
            guard !names.isEmpty else { return nil }
            // A link can name them by a name still to come, so it goes by one that is told.
            here.formUnion(names.map(\.name))
            return .object(["kind": .string(t.kind), "names": .array(names.map { n in
                dated(["name": .string(n.name), "type": .string(n.proper ? "name" : "description"), "said": .array(n.said.filter(heard.has).map(JSONValue.number))], n.told)
            })])
        }
        func name(_ s: String) -> String? {
            guard !twice.contains(s), let i = owner[s] else { return nil }
            return here.contains(s) ? s : things[i].names.first { here.contains($0.name) && !twice.contains($0.name) }?.name
        }
        let tied = links.compactMap { l -> JSONValue? in
            guard told(l.told), let a = name(l.a), let b = name(l.b) else { return nil }
            var o: [String: JSONValue] = ["a": .string(a), "b": .string(b)]
            if let w = l.word { o["word"] = .string(w) }
            if let w = l.back { o["back"] = .string(w) }
            if let k = l.kind { o["kind"] = .string(k.rawValue) }
            return dated(o, l.told)
        }
        let one = same.compactMap { s -> JSONValue? in
            guard told(s.told), let a = name(s.a), let b = name(s.b) else { return nil }
            return dated(["a": .string(a), "b": .string(b)], s.told)
        }
        return ["things": .array(shown), "links": .array(tied), "same": .array(one),
                "scenes": .array(scenes(with: own, before: heard.place).map { .object(["from": .number($0.start), "to": .number($0.end)]) })]
    }
}

extension CastEdits {
    enum Going { case names, notes, never }

    /// Which of the two switches an entry goes by. All the listener typed goes by one of them.
    private func going(_ p: Part) -> Going {
        func idea(_ k: String) -> Bool { p.value[k]?.text?.hasPrefix("idea:") == true }
        switch p.what {
        case "name", "kept", "kind", "join", "split", "namedby", "out", "line": return .names
        case "link": return idea("a") || idea("b") ? .notes : .names
        case "note", "idea", "moment": return .notes
        default: return .never
        }
    }

    /// Where an entry is about, which can be further on than where it was written.
    private static func place(_ p: Part) -> Double {
        max(p.value["at"]?.double ?? 0, p.value["times"]?.list?.compactMap(\.double).max() ?? 0, p.value["kept"]?.list?.compactMap { $0["at"]?.double }.max() ?? 0)
    }

    /// What would go with each switch on, from what was written up to the place.
    func sendable(upTo place: Double) -> MapGoing { MapGoing(leaving(upTo: place, unknown: place) { $0 }) }

    /// An entry that can be sent, with the place it opens at.
    struct Leaving: Sendable { var id: String, what: String, value: [String: JSONValue], at: Double, by: Going }

    /// The entries that can be sent. Nothing written or about further on than `place`, and nothing this app does not know; one that does
    /// not say where it was written counts as written at `unknown`. A mark stays home: only its place goes.
    func leaving(upTo place: Double, unknown: Double, spelled: (String) -> String?) -> [Leaving] {
        var seen = Set<String>()
        return parts().compactMap { p in
            let at = max(ledger[p.id]?.at ?? unknown, Self.place(p)), by = going(p)
            guard at <= place, by != .never, var p = Self.respelled(p, spelled) else { return nil }
            if p.what == "moment", p.value.removeValue(forKey: "mark") != nil, let idea = p.value["idea"]?.text, let t = p.value["at"]?.double { p.id = "moment:\(idea):" + String(format: "%.2f", t) }
            guard seen.insert(p.id).inserted else { return nil }
            return Leaving(id: p.id, what: p.what, value: p.value, at: at, by: by)
        }
    }

    /// An entry with other spellings in it. Nil when nothing is left of what it says.
    private static func respelled(_ p: Part, _ spelled: (String) -> String?) -> Part? {
        func text(_ k: String) -> String? { p.value[k]?.text.flatMap(spelled) }
        var out = p
        switch p.what {
        case "name", "note", "kind":
            guard let of = text("of") else { return nil }
            out.value["of"] = .string(of)
            out.id = p.what + ":" + of
        case "link":
            guard let a = text("a"), let b = text("b"), a != b else { return nil }
            out.value["a"] = .string(a)
            out.value["b"] = .string(b)
            out.id = "link:" + [a, b].sorted().joined(separator: "|")
        case "join", "split", "namedby", "out":
            // A join is of whoever has each of them; the others are of these very spellings.
            var had = Set<String>()
            let names = (p.value["names"]?.texts ?? []).compactMap { s in p.what == "join" ? spelled(s) : spelled(s) == s ? s : nil }.filter { had.insert($0).inserted }
            guard names.count > (p.what == "join" ? 1 : 0) else { return nil }
            out = p.what == "namedby" ? ("namedby:" + names[0], p.what, ["names": .array(names.map(JSONValue.string))]) : group(p.what, names)
        case "line":
            let times = (p.value["times"]?.list ?? []).compactMap(\.double), said = (p.value["said"]?.texts ?? []).compactMap(spelled)
            let kept = (p.value["kept"]?.list ?? []).compactMap { k in k["at"]?.double.flatMap { at in k["name"]?.text.map { CastKept(at: at, spelling: $0) } } }
            guard said.count == times.count, p.value["to"] == nil || text("to") != nil else { return nil }
            out = part(CastLineFix(times: times, said: said, to: text("to"), kept: kept))
        default: break
        }
        return out
    }

    /// Lays what a sender wrote under these: anything said here already stays.
    mutating func lay(_ theirs: [JSONValue]) {
        // What they changed or took away of a sender's stays that way.
        let ids = Set(theirs.compactMap { $0["id"]?.text })
        // A note goes under the name they were known by: once another is heard, a newer map has it under that.
        let moved = Set(refused.compactMap { r -> String? in
            let parts = r.split(separator: "#", maxSplits: 2).map(String.init)
            return parts.count == 3 && parts[0] == "text" && !ids.contains(parts[2]) ? parts[1] : nil
        })
        let theirs = theirs.filter { e in
            guard let id = e["id"]?.text, !refused.contains(id) else { return false }
            return moved.isEmpty || e["what"]?.text != "note" || !(e["value"]?["text"]?.text.map { moved.contains(Self.mark($0)) } ?? false)
        }
        let order = ["idea": 0, "moment": 2], had = Set(parts().map(\.id)), own = ties
        var ideas: [String: String] = [:]
        ties = []
        for e in theirs.enumerated().sorted(by: { (order[$0.element["what"]?.text ?? ""] ?? 1, $0.offset) < (order[$1.element["what"]?.text ?? ""] ?? 1, $1.offset) }).map(\.element) {
            guard let old = e["id"]?.text, let what = e["what"]?.text, case .object(var value)? = e["value"] else { continue }
            // An idea of the same name is one idea, the listener's.
            if what == "idea", let name = value["name"]?.text, let mine = idea(named: name), old != "idea:" + mine.id.uuidString {
                ideas[String(old.dropFirst(5))] = mine.id.uuidString
                sent["idea:" + mine.id.uuidString] = old
                continue
            }
            // Only an idea's whole key is changed for the listener's: a part of a longer text never is, or a text could grow at each.
            func now(_ s: Substring) -> String { s.hasPrefix("idea:") ? ideas[String(s.dropFirst(5))].map { "idea:" + $0 } ?? String(s) : String(s) }
            for k in ["of", "a", "b"] { if let s = value[k]?.text { value[k] = .string(now(s[...])) } }
            if let s = value["idea"]?.text { value["idea"] = .string(ideas[s] ?? s) }
            // Its idea is not told yet, so it waits for it.
            if what == "moment", !self.ideas.contains(where: { $0.id.uuidString == value["idea"]?.text }) { continue }
            let id: String, rest = old.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).last ?? ""
            switch what {
            case "link": id = "link:" + [value["a"]?.text ?? "", value["b"]?.text ?? ""].sorted().joined(separator: "|")
            case "note", "name", "kind": id = what + ":" + now(rest)
            case "moment":
                let parts = rest.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                id = ideas[String(parts[0])].map { mine in "moment:" + ([mine[...]] + parts.dropFirst()).joined(separator: ":") } ?? old
            default: id = old
            }
            guard !had.contains(id) else { sent[id] = old; continue }
            guard !fromSender.contains(id) else { continue }
            if put(id, what, .object(value), fresh: true) { sent[id] = old; fromSender.insert(id) }
        }
        // Of two links between the same two, the last counts: the listener's.
        ties += own
        laid = Dictionary(parts().filter { fromSender.contains($0.id) }.map { ($0.id, $0.value) }, uniquingKeysWith: { a, _ in a })
    }

    /// Enough to know a text again by, without keeping it.
    private static func mark(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() }

    /// After a change to edits with a sender's under them: leaves only the listener's, with what they changed of the sender's, and gives the
    /// ids of what is the sender's no longer, which it keeps as refused.
    @discardableResult public mutating func settle() -> Set<String> {
        let now = Dictionary(parts().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // An idea of theirs with a moment, a note or a link of the listener's, or with another name, is the listener's now.
        func theirs(_ id: String) -> Bool { fromSender.contains(id) && now[id].map { $0.value == laid[id] } ?? false }
        let added = Set(now.values.filter { !theirs($0.id) }.flatMap { p -> [String] in
            if p.what == "moment" { return p.value["idea"]?.text.map { ["idea:" + $0] } ?? [] }
            return ["of", "a", "b"].compactMap { p.value[$0]?.text }.filter { $0.hasPrefix("idea:") }
        })
        var gone = Set<String>(), out: [String] = []
        for (id, old) in sent {
            if now[id] == nil { gone.insert(old) }
            else if fromSender.contains(id) { if theirs(id), !added.contains(id) { out.append(id) } else { gone.insert(old) } }
        }
        drop(Set(out))
        refused.formUnion(gone)
        for (id, old) in sent where gone.contains(old) && old.hasPrefix("note:") { if let text = laid[id]?["text"]?.text { refused.insert("text#\(Self.mark(text))#\(old)") } }
        (sent, fromSender, laid) = ([:], [], [:])
        return gone
    }

    /// The sender of a map wrote some of this.
    public var hasTheirs: Bool { !fromSender.isEmpty }

    /// Whether the sender of a map said this, not the listener.
    func isTheirs(_ what: String, _ key: String) -> Bool { !fromSender.isEmpty && fromSender.contains(what + ":" + key) }
    func isTheirs(_ t: CastTie) -> Bool { !fromSender.isEmpty && fromSender.contains(Self.part(t).id) }
    func isTheirs(_ k: CastKept) -> Bool { !fromSender.isEmpty && fromSender.contains(Self.part(k).id) }
    func isTheirs(_ m: MapMoment, _ idea: UUID) -> Bool { !fromSender.isEmpty && fromSender.contains(Self.part(m, idea).id) }

    /// The first of a person's spellings said something about, the listener's before a sender's.
    func first(_ p: Person, _ what: String, _ has: (String) -> Bool) -> String? {
        let all = Self.ordered(p).lazy.filter(has)
        return (fromSender.isEmpty ? nil : all.first { !self.isTheirs(what, $0) }) ?? all.first
    }
}

/// A map ready to send but for the two switches.
public struct MapToSend: Sendable {
    let root: [String: JSONValue], entries: [CastEdits.Leaving], now: Date
    /// Names kept by hand that the app did not find.
    let typed: Set<String>
    /// With both switches on.
    public let counts: MapGoing

    /// What each switch would send. A note on someone they typed says who that is, so it goes only with their names.
    public func counts(names: Bool) -> MapGoing {
        guard !sendsNames(names) else { return counts }
        var out = MapGoing(entries.filter { !isOnTyped($0) })
        (out.names, out.links, out.fixes) = (counts.names, counts.links, counts.fixes)
        return out
    }
    private func sendsNames(_ on: Bool) -> Bool { on && counts.namesWords != nil }
    private func isOnTyped(_ e: CastEdits.Leaving) -> Bool { ["of", "a", "b"].contains { e.value[$0]?.text.map { typed.contains(CastEdits.withoutArticle($0).lowercased()) } ?? false } }

    /// Whether someone or something is on the map only because the sender kept it by hand, so it goes with their names.
    public func isTyped(_ who: Person) -> Bool { !who.spellings.isEmpty && who.spellings.keys.allSatisfy { typed.contains(CastEdits.withoutArticle($0).lowercased()) } }

    public func data(names: Bool, notes: Bool) throws -> Data {
        var root = root
        let when = CastEdits.text(CastEdits.thousandths(now))
        // A switch that has nothing to send says so, and is off.
        let counts = counts(names: names), names = sendsNames(names), notes = notes && counts.notesWords != nil
        root["yours"] = .array(entries.filter { $0.by == .names && names || $0.by == .notes && notes && (names || !isOnTyped($0)) }.map { e in
            // When each was written is the sender's own business: all say when the map was made.
            var value = e.value
            if value["made"] != nil { value["made"] = .string(when) }
            return .object(["id": .string(e.id), "what": .string(e.what), "value": .object(value), "at": .number(e.at), "revision": .int(1), "changed": .string(when)])
        })
        return try BookmapFile(root: root).data()
    }
}

/// What of the listener's own can go with a map they send.
public struct MapGoing: Equatable, Sendable {
    public var names, links, fixes, notes, ideas: Int

    init(names: Int, links: Int, fixes: Int, notes: Int, ideas: Int) { (self.names, self.links, self.fixes, self.notes, self.ideas) = (names, links, fixes, notes, ideas) }

    init(_ all: [CastEdits.Leaving]) {
        func n(_ what: Set<String>, _ by: CastEdits.Going, _ also: (CastEdits.Leaving) -> Bool = { _ in true }) -> Int { all.count { what.contains($0.what) && $0.by == by && also($0) } }
        func said(_ e: CastEdits.Leaving) -> Bool { e.value["kind"] != nil || e.value["word"] != nil }
        func article(_ e: CastEdits.Leaving) -> Bool { CastEdits.onlyArticle(e.value["of"]?.text ?? "", e.value["name"]?.text ?? "") }
        // A name kept by hand is one they gave, once, with or without its article. A link only taken away is a fix, and so is what
        // someone the app found was said to be.
        let kept = Set(all.filter { $0.what == "kept" }.compactMap { $0.value["name"]?.text })
        let named = kept.union(all.filter { $0.what == "name" && !article($0) }.compactMap { $0.value["of"]?.text })
        let called = all.count { $0.what == "kind" && !named.contains($0.value["of"]?.text ?? "") }
        self.init(names: named.count, links: n(["link"], .names, said), fixes: called + n(["join", "split", "line", "out"], .names) + n(["link"], .names) { !said($0) },
                  notes: n(["note"], .notes), ideas: n(["idea"], .notes))
    }

    /// "2 names you gave and 1 link". Nil with none.
    public var namesWords: String? { Self.list([Self.n(names, "name you gave", "names you gave"), Self.n(links, "link", "links"), Self.n(fixes, "fix", "fixes")]) }
    /// "4 notes and 1 idea". Nil with none.
    public var notesWords: String? { Self.list([Self.n(notes, "note", "notes"), Self.n(ideas, "idea", "ideas")]) }

    private static func n(_ count: Int, _ one: String, _ many: String) -> String? { count == 0 ? nil : "\(count) \(count == 1 ? one : many)" }

    static func list(_ parts: [String?]) -> String? {
        let parts = parts.compactMap(\.self)
        guard let last = parts.last else { return nil }
        return parts.count == 1 ? last : parts.dropLast().joined(separator: ", ") + " and " + last
    }
}
