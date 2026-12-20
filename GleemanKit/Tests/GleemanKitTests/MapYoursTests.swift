import Foundation
import Testing
@testable import GleemanKit

/// What the listener keeps on a map, going both ways between two apps.
struct MapYoursTests {
    func person(_ name: String, _ kind: MapKind = .person) -> Person {
        var p = Person(id: 1, name: name, spellings: [name: 3], mentions: [1, 2, 3], narrator: false, narrated: [], mentionSpellings: [name, name, name])
        p.kind = kind
        return p
    }
    func day(_ n: Double) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + n * 86_400) }

    /// One of everything.
    func full() -> CastEdits {
        var e = CastEdits()
        e.rename(person("Clark"), to: "Mr Clark")
        e.merged = [["Brandt", "Emil"], ["Ada", "Ada Lee"]]
        e.split = [["Tom"]]
        e.namedFrom = [["Brandt"]]
        e.hidden = [["London"]]
        e.keep("harbour", at: 30, as: .place)
        e.known = ["Nils"]
        e.lines = [CastLineFix(times: [12.5], said: ["Clark"], to: "Brandt", kept: [CastKept(at: 12.6, spelling: "Clark")])]
        e.setNote("Keeps bees", for: person("Clark"))
        e.tie(person("Clark"), to: person("Brandt"), .friend)
        e.ties.append(CastTie(a: "Ada", b: "Tom", kind: nil, word: "", taken: "lodger of"))
        e.keepIdea("Loss", at: 40)
        e.keepIdea("Loss", at: 900, mark: UUID())
        return e
    }

    func same(_ a: CastEdits, _ b: CastEdits) -> Bool {
        func bare(_ e: CastEdits) -> [String: [String: JSONValue]] { Dictionary(e.parts().map { ($0.id, $0.value) }, uniquingKeysWith: { a, _ in a }) }
        return bare(a) == bare(b)
    }

    @Test func allOfItGoesAcrossAndBack() throws {
        var a = full(), b = CastEdits()
        a.stamp(day(1))
        // As it goes: through text.
        let sent = try JSONDecoder().decode([JSONValue].self, from: JSONEncoder().encode(a.yours()))
        b.take(sent)
        #expect(same(a, b))
        #expect(b.merged == a.merged && b.ideas.map(\.moments.count) == [2])
        b.stamp(day(2))
        #expect(b.yours() == a.yours())
        let again = try JSONDecoder().decode(CastEdits.self, from: JSONEncoder().encode(b))
        #expect(again == b)
    }

    @Test func onlyWhatChangedGetsANewRevision() {
        var e = full()
        e.stamp(day(1))
        let before = e.ledger
        e.stamp(day(2))
        #expect(e.ledger == before)
        e.setNote("Keeps wasps", for: person("Clark"))
        e.stamp(day(3), at: 500)
        #expect(e.ledger["note:Clark"]?.revision == 2 && e.ledger["note:Clark"]?.at == 500)
        #expect(e.ledger.filter { $0.value.revision > 1 }.count == 1)
    }

    @Test func aTakenAwayOneIsWipedAndStaysGone() throws {
        var a = full(), b = CastEdits()
        a.stamp(day(1))
        b.take(a.yours())
        a.setNote("", for: person("Clark"))
        a.stamp(day(2))
        let text = try String(decoding: JSONEncoder().encode(a.yours()), as: UTF8.self)
        #expect(!text.contains("bees") && a.ledger["note:Clark"]?.gone == true)
        b.take(a.yours())
        #expect(b.notes.isEmpty)
        // An old copy of it does not bring it back.
        var old = full()
        old.stamp(day(1))
        b.take(old.yours())
        #expect(b.notes.isEmpty)
    }

    @Test func theHigherRevisionWinsAndATieGoesToTheLater() {
        func named(_ names: [String], _ d: Double) -> CastEdits {
            var e = CastEdits()
            for (i, n) in names.enumerated() { e.names["Clark"] = n; e.stamp(day(d + Double(i) / 10)) }
            return e
        }
        for (x, y, wins) in [(named(["A", "B"], 1), named(["C"], 9), "B"), (named(["A"], 1), named(["C"], 2), "C")] {
            var a = x, b = y
            a.take(y.yours()); b.take(x.yours())
            #expect(a.names["Clark"] == wins && b.names["Clark"] == wins)
        }
    }

    @Test func aNoteChangedOnBothSidesKeepsBoth() {
        var a = CastEdits(), b = CastEdits()
        a.setNote("Kind", for: person("Clark")); a.stamp(day(1))
        b.take(a.yours()); a.inStep()
        a.setNote("Kind, at first", for: person("Clark")); a.stamp(day(2))
        b.setNote("Owes money", for: person("Clark")); b.stamp(day(3))
        let (x, y) = (a, b)
        a.take(y.yours()); b.take(x.yours())
        #expect(a.notes["Clark"] == "Kind, at first\nOwes money" && b.notes == a.notes)
        a.stamp(day(4)); b.stamp(day(4))
        #expect(a.yours() == b.yours())
        // And settled: nothing is added twice.
        a.take(b.yours()); b.take(a.yours())
        #expect(a.notes["Clark"] == "Kind, at first\nOwes money" && b.notes == a.notes)
    }

    @Test func aNoteChangedOnOneSideIsReplaced() {
        var a = CastEdits(), b = CastEdits()
        a.setNote("Kind", for: person("Clark")); a.stamp(day(1))
        b.take(a.yours()); a.inStep()
        b.setNote("Cruel", for: person("Clark")); b.stamp(day(2))
        a.take(b.yours())
        #expect(a.notes["Clark"] == "Cruel")
        b.inStep()
        a.setNote("Cruel and old", for: person("Clark")); a.stamp(day(3))
        b.take(a.yours())
        #expect(b.notes["Clark"] == "Cruel and old")
    }

    @Test func aNoteWrittenHereAndWipedThereIsKept() {
        var a = CastEdits(), b = CastEdits()
        a.setNote("Kind", for: person("Clark")); a.stamp(day(1))
        b.take(a.yours()); a.inStep()
        a.setNote("", for: person("Clark")); a.stamp(day(2)); a.setNote("", for: person("Clark")); a.stamp(day(3))
        b.setNote("Kind, and clever", for: person("Clark")); b.stamp(day(2))
        let (x, y) = (a, b)
        a.take(y.yours()); b.take(x.yours())
        #expect(a.notes["Clark"] == "Kind, and clever" && b.notes == a.notes)
    }

    @Test func oneIdeaMadeOnBothIsOne() {
        var a = CastEdits(), b = CastEdits()
        a.keepIdea("Loss", at: 10); a.stamp(day(1))
        b.keepIdea("loss", at: 20); b.notes[b.ideas[0].key] = "The sea"; b.stamp(day(2))
        let (x, y) = (a, b)
        a.take(y.yours()); b.take(x.yours())
        for e in [a, b] { #expect(e.ideas.count == 1 && Set(e.ideas[0].moments.map(\.at)) == [10, 20] && e.notes[e.ideas[0].key] == "The sea") }
        #expect(a.ideas[0].id == b.ideas[0].id)
    }

    @Test func whatANewerAppKeepsIsCarriedAlong() throws {
        let theirs = try JSONDecoder().decode([JSONValue].self, from: Data("""
        [{"id": "song:1", "what": "song", "revision": 3, "changed": "2026-12-01T10:00:00.000Z", "value": {"tune": "low"}},
         {"id": "note:Clark", "what": "note", "revision": 1, "changed": "2026-12-01T10:00:00.000Z", "by": "Mac", "value": {"of": "Clark", "text": "Kind", "tint": "blue"}},
         {"id": "note:X", "revision": "many"}, 7]
        """.utf8))
        var e = CastEdits()
        e.take(theirs)
        e = try JSONDecoder().decode(CastEdits.self, from: JSONEncoder().encode(e))
        #expect(e.notes == ["Clark": "Kind"] && !e.isEmpty)
        let back = e.yours()
        #expect(back.contains(theirs[0]) && back.contains(theirs[1]))
        e.setNote("Kinder", for: person("Clark")); e.stamp(day(9))
        #expect(e.yours().first { $0["id"]?.text == "note:Clark" }?["value"]?["tint"]?.text == "blue")
    }

    @Test func anEmptyMapIsEmptyWhateverItsRecordSays() {
        var e = CastEdits()
        #expect(e.isEmpty)
        e.setNote("Kind", for: person("Clark")); e.stamp(day(1))
        #expect(!e.isEmpty)
        e.setNote("", for: person("Clark")); e.stamp(day(2))
        #expect(e.isEmpty && e != CastEdits())
    }

    @Test func joinedOrTakenApartTheRecordStartsAgain() {
        var e = full()
        e.stamp(day(1))
        #expect(CastEdits.joined([(e, 0), (e, 100)]).ledger.isEmpty && e.part(0..<100).ledger.isEmpty)
    }

    // MARK: Found in review

    func exchange(_ a: inout CastEdits, _ b: inout CastEdits) {
        for i in 0..<4 {
            let (x, y) = (a, b)
            a.take(y.yours(), now: day(10 + Double(i))); b.take(x.yours(), now: day(10.5 + Double(i)))
            a.inStep(); b.inStep()
        }
    }

    @Test func joinsMadeOnBothEndTheSame() {
        let people = ["Brandt", "Emil", "Ada"].map { person($0) }
        var a = CastEdits(), b = CastEdits()
        a.merged = [["Brandt", "Emil"]]; a.stamp(day(1))
        b.merged = [["Ada", "Emil"]]; b.stamp(day(2))
        exchange(&a, &b)
        #expect(a.merged == b.merged && a.merged.count == 2)
        #expect(a.apply(to: people).map(\.name) == b.apply(to: people).map(\.name))
    }

    @Test func linksOnOneIdeaMadeOnBothEndTheSame() {
        var a = CastEdits(), b = CastEdits()
        a.keepIdea("Loss", at: 10); a.ties = [CastTie(a: "Clark", b: a.ideas[0].key, kind: .fears, word: "")]; a.stamp(day(1))
        b.keepIdea("loss", at: 20); b.ties = [CastTie(a: "Clark", b: b.ideas[0].key, kind: .wants, word: "")]; b.stamp(day(2))
        exchange(&a, &b)
        #expect(a.ties == b.ties && a.ties.map(\.kind) == [.wants])
    }

    @Test func whatANewerAppAddedEndsTheSame() throws {
        func one(_ tint: String) throws -> [JSONValue] {
            try JSONDecoder().decode([JSONValue].self, from: Data("[{\"id\":\"note:C\",\"what\":\"note\",\"revision\":1,\"changed\":\"2026-12-01T10:00:00.000Z\",\"value\":{\"of\":\"C\",\"text\":\"Kind\",\"tint\":\"\(tint)\"}}]".utf8))
        }
        var a = CastEdits(), b = CastEdits()
        a.take(try one("blue")); b.take(try one("red"))
        exchange(&a, &b)
        #expect(a.yours() == b.yours())
    }

    @Test func aNewerAppsEntryIsKeptOnceAndGoesWhenItIsGone() throws {
        func song(_ rest: String) throws -> [JSONValue] { try JSONDecoder().decode([JSONValue].self, from: Data("[{\"id\":\"song:1\",\"what\":\"song\",\"changed\":\"2026-12-01T10:00:00.000Z\",\(rest)}]".utf8)) }
        var e = CastEdits()
        e.take(try song("\"revision\":3,\"value\":{}"))
        #expect(CastEdits.joined([(e.part(0..<100), 0), (e.part(100..<200), 100)]).foreign.count == 1)
        e.take(try song("\"revision\":4,\"gone\":true"))
        #expect(e.foreign.isEmpty && e.yours().count == 1)
    }

    @Test func aNameTypedAndClearedLeavesNothing() {
        var e = CastEdits()
        e.rename(person("Clark"), to: "Bob"); e.stamp(day(1))
        e.rename(person("Clark"), to: ""); e.stamp(day(2))
        #expect(e.isEmpty)
    }

    @Test func nestingWithoutEndIsLeftOut() throws {
        let deep = String(repeating: "[", count: 300) + String(repeating: "]", count: 300)
        let e = try JSONDecoder().decode(CastEdits.self, from: Data("{\"notes\":{\"A\":\"n\"},\"foreign\":[\(deep)]}".utf8))
        #expect(e.notes == ["A": "n"] && e.foreign.isEmpty)
    }
}
