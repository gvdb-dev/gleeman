import Foundation
import Testing
@testable import GleemanKit

/// A map sent by hand: only what its sender has reached goes, and it opens for the next listener only as far as they have. Made-up names only.
struct SentMapTests {
    let base = MapDoorTests()
    func day(_ n: Double) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + n * 86_400) }

    /// The sender at 21,000 s, with something of their own of each kind, each made where `at` says.
    func sender(_ door: MapDoor) throws -> CastEdits {
        var e = CastEdits()
        let marta = try base.one("Marta Voss", door, at: 5_000).person, he = try base.one("The stranger", door, at: 5_000).person
        e.setNote("Runs the boarding house", for: marta); e.stamp(day(1), at: 5_000)
        e.keep("the old quay", at: 6_000, as: .place); e.stamp(day(1), at: 6_000)
        e.keepIdea("Loss", at: 7_000); e.stamp(day(1), at: 7_000)
        e.tie(marta, to: he, .friend); e.stamp(day(1), at: 9_500)
        e.rename(marta, to: "Aunt Marta"); e.stamp(day(1), at: 20_500)
        e.keepIdea("Loss", at: 20_800, mark: UUID()); e.stamp(day(1), at: 20_900)
        e.setNote("It was him all along", for: he); e.stamp(day(1), at: 30_000)
        return e
    }

    func sent(at place: Double = 21_000, names: Bool = true, notes: Bool = true, json: String = MapDoorTests.salt) throws -> Data {
        let door = try base.door(json)
        return try #require(try door.sending(listened: base.heard(MapDoorTests.length), place: place, words: nil, people: true, edits: sender(door), names: names, notes: notes, now: day(2)))
    }

    /// The same recording on another phone, with the map taken.
    func receiver(_ data: Data, own: Story? = nil) throws -> MapDoor {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try own?.write(to: root.appending(path: Story.fileName))
        let door = MapDoor(base.book(), folder: root, map: root.appending(path: "Maps/cast-edits.json"))
        let map = try #require(SentMap(data))
        #expect(door.matches(map))
        try door.use(map)
        return door
    }

    func map(_ door: MapDoor, at place: Double, listened: Listened? = nil) throws -> [CastEntry] {
        let l = listened ?? base.heard(MapDoorTests.length), edits = door.edits(listened: l, place: place)
        return bookMap(door.story(listened: l, place: place, words: nil) ?? Story(people: [], scenes: [], links: [], kind: .on, madeFrom: 0, music: false), listened: l, place: place, edits: edits, words: nil)
    }

    // MARK: What goes

    @Test func nothingFromFurtherOnIsInTheFile() throws {
        for place in [0.0, 120, 2_999, 5_000, 12_050, 19_999, 21_000, 24_000, 29_000] {
            let text = String(decoding: try sent(at: place), as: UTF8.self)
            for t in MapDoorTests.told where t.from >= place && t.word != "ledger" { #expect(!text.contains(t.word), "\(t.word) at \(place)") }
            for hidden in ["Debt", "Fog", "grim", "mood", "grey", "later", "all along"] where !(hidden == "all along" && place >= 30_000) { #expect(!text.contains(hidden), "\(hidden) at \(place)") }
            if place < 20_500 { #expect(!text.contains("Aunt")) }
        }
    }

    @Test func aPartTheSenderSkippedIsNotInTheFile() throws {
        var l = Listened(); l.add(from: 0, to: 10_000); l.add(from: 22_500, to: 28_000)
        let data = try #require(try base.door().sending(listened: l, place: 28_000, words: nil, people: true, edits: CastEdits(), names: true, notes: true, now: day(2)))
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("Elias") && !text.contains("Josef") && text.contains("Marta"))
    }

    @Test func theSwitchesKeepThingsHome() throws {
        let none = String(decoding: try sent(names: false, notes: false), as: UTF8.self)
        #expect(!none.contains("Aunt") && !none.contains("Runs") && !none.contains("Loss") && !none.contains("friend") && none.contains("old quay"))
        let names = String(decoding: try sent(notes: false), as: UTF8.self)
        #expect(names.contains("Aunt Marta") && names.contains("friend") && !names.contains("Runs") && !names.contains("Loss"))
        let door = try base.door(), counts = try sender(door).sendable(upTo: 21_000)
        #expect(counts.names == 1 && counts.links == 1 && counts.notes == 1 && counts.ideas == 1)
    }

    @Test func theSheetSaysWhatEachSwitchSends() {
        #expect(MapGoing(names: 2, links: 1, fixes: 0, notes: 4, ideas: 1).namesWords == "2 names you gave and 1 link")
        #expect(MapGoing(names: 1, links: 0, fixes: 3, notes: 1, ideas: 0).namesWords == "1 name you gave and 3 fixes")
        #expect(MapGoing(names: 1, links: 2, fixes: 1, notes: 4, ideas: 1).namesWords == "1 name you gave, 2 links and 1 fix")
        #expect(MapGoing(names: 2, links: 1, fixes: 0, notes: 4, ideas: 1).notesWords == "4 notes and 1 idea")
        #expect(MapGoing(names: 0, links: 0, fixes: 0, notes: 0, ideas: 0).namesWords == nil && MapGoing(names: 0, links: 0, fixes: 0, notes: 0, ideas: 0).notesWords == nil)
    }

    @Test func aFixIsCountedWithTheNames() throws {
        let door = try base.door()
        var e = try sender(door)
        e.hide(try base.one("Marta Voss", door, at: 5_000).person); e.stamp(day(1), at: 20_000)
        #expect(e.sendable(upTo: 21_000).fixes == 1)
        // What was kept further on is not counted, as it does not go.
        #expect(e.sendable(upTo: 19_000).fixes == 0)
    }

    @Test func marksStayHomeAndOnlyTheirPlaceGoes() throws {
        #expect(!String(decoding: try sent(), as: UTF8.self).contains("\"mark\""))
    }

    @Test func aPhonesOwnMapGoesTooAsFarAsHeard() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        func p(_ id: Int, _ name: String, _ at: [Double]) -> Person { Person(id: id, name: name, spellings: [name: at.count], mentions: at, narrator: false, narrated: [], mentionSpellings: at.map { _ in name }) }
        try Story(people: [p(1, "Anna", [50, 900, 5_000]), p(2, "Ruth", [8_000])], scenes: [], links: [], kind: .on, madeFrom: 1, music: false).write(to: root.appending(path: Story.fileName))
        let door = MapDoor(base.book(), folder: root, map: root.appending(path: CastEdits.fileName))
        let data = try #require(try door.sending(listened: base.heard(36_000), place: 6_000, words: nil, people: true, edits: CastEdits(), names: true, notes: true, now: day(2)))
        #expect(!String(decoding: data, as: UTF8.self).contains("Ruth"))
        let there = try receiver(data)
        #expect(try map(there, at: 40).isEmpty)
        #expect(try map(there, at: 1_000).map(\.count) == [2])
        #expect(try map(there, at: 20_000).map(\.person.name) == ["Anna"])
        // People are off: none go.
        let off = try #require(try door.sending(listened: base.heard(36_000), place: 6_000, words: nil, people: false, edits: CastEdits(), names: true, notes: true, now: day(2)))
        #expect(!String(decoding: off, as: UTF8.self).contains("Anna"))
    }

    @Test func aBookKnownOnlyByAStandInCannotBeSent() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        #expect(!MapDoor(base.book("shelf:m/1"), folder: root, map: root.appending(path: CastEdits.fileName)).canSend)
        #expect(try base.door().canSend)
    }

    // MARK: What opens

    @Test func itOpensAsTheNextListenerReachesIt() throws {
        let door = try receiver(try sent())
        for place in stride(from: 0.0, through: 35_900, by: 100) {
            var said = ""
            dump(door.story(listened: base.heard(36_000), place: place, words: nil), to: &said)
            dump(door.edits(listened: base.heard(36_000), place: place), to: &said)
            for t in MapDoorTests.told where t.from >= place && t.from < 21_000 { #expect(!said.localizedCaseInsensitiveContains(t.word), "\(t.word) at \(place)") }
            for (word, at) in [("Runs the", 5_000.0), ("old quay", 6_000), ("Loss", 7_000), ("Aunt", 20_500)] { #expect(said.contains(word) == (place > at), "\(word) at \(place)") }
        }
        let late = try map(door, at: 22_000)
        #expect(late.contains { $0.person.name == "Aunt Marta" && $0.note == "Runs the boarding house" })
        #expect(late.contains { $0.person.name == "Elias Voss" })
        #expect(late.first { $0.person.kind == .idea }?.count == 2)
    }

    @Test func itNeverSaysYouSaidIt() throws {
        let door = try receiver(try sent()), all = try map(door, at: 22_000)
        let link = try #require(all.first { $0.person.name == "Aunt Marta" }?.linked.first { $0.name == "Elias Voss" })
        #expect(link.label == "friend of" && !link.row.contains("you said") && !link.isYours)
        #expect(all.flatMap(\.passages).allSatisfy { !$0.kept || $0.theirs })
    }

    @Test func aPartSkippedHidesWhatTheSenderWroteThere() throws {
        var l = Listened(); l.add(from: 0, to: 15_000); l.add(from: 21_500, to: 30_000)
        #expect(try !map(try receiver(try sent()), at: 30_000, listened: l).contains { $0.person.name == "Aunt Marta" })
    }

    @Test func yoursComesFirst() throws {
        let door = try receiver(try sent())
        var own = CastEdits()
        let marta = try base.one("Marta Voss", base.door(), at: 5_000).person
        own.rename(marta, to: "Marta V"); own.setNote("My own words", for: marta); own.stamp(day(3), at: 5_000)
        try own.write(to: door.map)
        let there = try #require(try map(door, at: 22_000).first { $0.person.name == "Marta V" })
        #expect(there.note == "My own words")
        // Nothing of theirs got into the listener's own file.
        #expect(CastEdits.read(door.map) == own)
    }

    @Test func theirMapNeverTakesAwayWhatThePhoneFinds() throws {
        func p(_ id: Int, _ name: String, _ at: [Double]) -> Person { Person(id: id, name: name, spellings: [name: at.count], mentions: at, narrator: false, narrated: [], mentionSpellings: at.map { _ in name }) }
        let own = Story(people: [p(1, "Marta Voss", [100, 200, 25_000, 26_000]), p(2, "Ines", [24_000, 24_500])], scenes: [], links: [], kind: .on, madeFrom: 1, music: false)
        let door = try receiver(try sent(), own: own), all = try map(door, at: 30_000)
        #expect(all.contains { $0.person.name == "Ines" && $0.count == 2 })
        #expect(all.first { $0.person.name == "Aunt Marta" }?.times.suffix(2) == [25_000, 26_000])
        #expect(try !map(door, at: 21_500).contains { $0.person.name == "Ines" })
    }

    @Test func aMacsWholeMapWinsOverASentOne() throws {
        let door = try receiver(try sent())
        #expect(door.isSent)
        try Data(MapDoorTests.salt.utf8).write(to: door.map.deletingLastPathComponent().appending(path: MapDoor.fileName))
        #expect(!door.isSent && door.isMade)
        // What the sender wrote still shows, on the Mac's map.
        #expect(try map(door, at: 28_000).contains { $0.person.name == "The ledger" })
        #expect(try map(door, at: 28_000).contains { $0.person.name == "Aunt Marta" })
    }

    // MARK: Changing what was sent

    /// Makes a change as the app does: on both, then each kept in its own file.
    func change(_ door: MapDoor, at place: Double, _ edit: (inout CastEdits) -> Void) throws {
        var both = door.laid(over: CastEdits.read(door.map), listened: base.heard(36_000), place: place)
        edit(&both)
        let gone = both.settle()
        both.stamp(day(5), at: place)
        try both.write(to: door.map)
        try door.dropSent(gone)
    }

    @Test func aChangeToTheirsBecomesYoursAndTheRestStaysTheirs() throws {
        let door = try receiver(try sent()), marta = try #require(try map(door, at: 22_000).first { $0.person.name == "Aunt Marta" }).person
        try change(door, at: 22_000) { $0.rename(marta, to: "Mrs Voss") }
        #expect(CastEdits.read(door.map).names.count == 1 && CastEdits.read(door.map).notes.isEmpty && CastEdits.read(door.map).ideas.isEmpty)
        #expect(try map(door, at: 22_000).first { $0.person.name == "Mrs Voss" }?.note == "Runs the boarding house")
        // Taken away, it stays away.
        try change(door, at: 22_000) { $0.setNote("", for: marta) }
        #expect(try map(door, at: 22_000).first { $0.person.name == "Mrs Voss" }?.note == nil)
    }

    @Test func theirIdeaCanBeAddedToRenamedAndDeleted() throws {
        let one = try receiver(try sent())
        try change(one, at: 22_000) { $0.keepIdea("loss", at: 21_500) }
        #expect(try map(one, at: 22_000).filter { $0.person.kind == .idea }.map(\.count) == [3])
        #expect(CastEdits.read(one.map).ideas.map(\.moments.count) == [1])
        // Going back hides their moments, and what the listener added is further on as well.
        let two = try receiver(try sent()), id = try #require(try map(two, at: 22_000).first { $0.person.kind == .idea }?.person.spellings.keys.first.flatMap { UUID(uuidString: String($0.dropFirst(5))) })
        try change(two, at: 22_000) { $0.forgetIdea(id) }
        #expect(try !map(two, at: 22_000).contains { $0.person.kind == .idea })
        #expect(try !map(two, at: 36_000).contains { $0.person.kind == .idea })
        let three = try receiver(try sent()), who = try #require(try map(three, at: 22_000).first { $0.person.kind == .idea }).person
        try change(three, at: 22_000) { $0.rename(who, to: "Grief") }
        #expect(try map(three, at: 22_000).filter { $0.person.kind == .idea }.map { "\($0.person.name) \($0.count)" } == ["Grief 2"])
    }

    @Test func anIdeaYouHaveAlreadyTakesTheirMoments() throws {
        let door = try receiver(try sent())
        try change(door, at: 3_000) { $0.keepIdea("loss", at: 2_500) }
        #expect(try map(door, at: 22_000).filter { $0.person.kind == .idea }.map(\.count) == [3])
        #expect(try map(door, at: 3_000).filter { $0.person.kind == .idea }.map(\.count) == [1])
    }

    @Test func aChangeOfNothingLeavesBothFilesAlone() throws {
        let door = try receiver(try sent()), file = door.map.deletingLastPathComponent().appending(path: MapDoor.sentName), before = try Data(contentsOf: file)
        try change(door, at: 22_000) { _ in }
        #expect(CastEdits.read(door.map).isEmpty)
        #expect(try Data(contentsOf: file) == before)
    }

    // MARK: Which book

    @Test func aMapForAnotherRecordingIsNotForThisBook() throws {
        let map = try #require(SentMap(try sent()))
        #expect(map.title == "The Salt Ledger" && map.seconds == MapDoorTests.length)
        #expect(!MapDoor(base.book("two"), folder: .temporaryDirectory, map: .temporaryDirectory.appending(path: "none/cast-edits.json")).matches(map))
    }

    @Test func whatIsNoMapIsRefused() throws {
        #expect(SentMap(Data("hello".utf8)) == nil)
        #expect(SentMap(Data(#"{"format":"book-map","version":2,"book":{"files":[{"fingerprint":"one"}]},"made":{}}"#.utf8)) == nil)
        #expect(SentMap(Data(#"{"format":"book-map","version":1,"made":{}}"#.utf8)) == nil)
    }

    // MARK: Found in review

    /// Someone with a name heard early and a fuller one, said more often, still to come.
    private func marcus(said: Bool = true) -> [Person] {
        func p(_ id: Int, _ names: [(String, [Double])]) -> Person {
            let all = names.flatMap { n in n.1.map { ($0, n.0) } }.sorted { $0.0 < $1.0 }
            return Person(id: id, name: names[0].0, spellings: Dictionary(uniqueKeysWithValues: names.map { ($0.0, $0.1.count) }), mentions: all.map(\.0), narrator: false, narrated: [], mentionSpellings: said ? all.map(\.1) : [])
        }
        return [p(1, [("Marcus", [100, 200]), ("Marcus Corvane", [20_000, 20_100, 20_200])]), p(2, [("Anna", [150, 300])])]
    }

    private func phone(_ people: [Person], book: Book? = nil, kind: CastShown = .on) throws -> MapDoor {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Story(people: people, scenes: [], links: [], kind: kind, madeFrom: 1, music: false).write(to: root.appending(path: Story.fileName))
        return MapDoor(book ?? base.book(), folder: root, map: root.appending(path: "Maps/cast-edits.json"))
    }

    private func send(_ d: MapDoor, _ e: CastEdits, at place: Double, names: Bool = true, notes: Bool = true, heard: Double = MapDoorTests.length) throws -> Data {
        try #require(try d.sending(listened: base.heard(heard), place: place, words: nil, people: true, edits: e, names: names, notes: notes, now: day(2)))
    }

    @Test(arguments: ["kind", "note", "rename", "merge", "split", "hide", "tie"]) func aNameNotYetSaidNeverGoesWithAnEdit(_ what: String) throws {
        let d = try phone(marcus()), all = try map(d, at: 5_000)
        let m = try #require(all.first { $0.spellings.contains { $0.spelling == "Marcus" } }).person, a = try #require(all.first { $0.person.name == "Anna" }).person
        var e = CastEdits()
        switch what {
        case "kind": e.setKind(m, to: .place)
        case "note": e.setNote("nice", for: m)
        case "rename": e.rename(m, to: "Mark")
        case "merge": e.merge(a, into: m, people: try #require(d.story(listened: base.heard(36_000), place: 5_000, words: nil)).people)
        case "split": e.split = [["Marcus", "Marcus Corvane"]]
        case "hide": e.hide(m)
        default: e.tie(m, to: a, .friend)
        }
        e.stamp(day(1), at: 5_000)
        let data = try send(d, e, at: 5_000)
        #expect(!String(decoding: data, as: UTF8.self).contains("Corvane"))
        // What was said of him still does what it did, under the name heard.
        let there = try map(try receiver(data), at: 6_000)
        switch what {
        case "kind": #expect(there.contains { $0.person.name == "Marcus" && $0.person.kind == .place })
        case "note": #expect(there.contains { $0.person.name == "Marcus" && $0.note == "nice" })
        case "rename": #expect(there.contains { $0.person.name == "Mark" })
        case "merge": #expect(there.count == 1)
        case "hide": #expect(there.map(\.person.name) == ["Anna"])
        case "tie": #expect(there.first { $0.person.name == "Marcus" }?.linked.first?.name == "Anna")
        default: break
        }
    }

    @Test func someoneWhoseNamesWereNotKeptApartStaysHome() throws {
        // An older story does not say which name was said when.
        let text = String(decoding: try send(try phone(marcus(said: false)), CastEdits(), at: 5_000), as: UTF8.self)
        #expect(!text.contains("Corvane") && text.contains("Anna"))
    }

    @Test func aMadeUpLengthDoesNoHarm() throws {
        let json = MapDoorTests.salt.replacingOccurrences(of: "\"files\":", with: "\"seconds\": 1e300, \"files\":")
        _ = try #require(SentMap(Data(json.utf8))).seconds.map(lengthWords)
        #expect(!lengthWords(1e300).isEmpty && !clockWords(1e300).isEmpty && !clockWords(.infinity).isEmpty && !lengthWords(.nan).isEmpty)
    }

    @Test func whatIsWrittenAfterGoingBackIsAsFarOnAsWasHeard() throws {
        #expect(base.heard(30_000).furthest(5_000) == 30_000 && base.heard(3_000).furthest(5_000) == 5_000 && Listened().furthest(7) == 7)
        // A note from before places were kept: where it was written is not known.
        let d = try base.door()
        var e = CastEdits(); e.setNote("LATERNOTE", for: try base.one("Marta Voss", d, at: 5_000).person)
        #expect(!String(decoding: try send(d, e, at: 5_000, heard: 30_000), as: UTF8.self).contains("LATERNOTE"))
        #expect(String(decoding: try send(d, e, at: 5_000, heard: 5_000), as: UTF8.self).contains("LATERNOTE"))
        let old = try JSONDecoder().decode(CastEdits.self, from: JSONEncoder().encode({ var o = e; o.stamp(day(1)); return o }()))
        #expect(!String(decoding: try send(d, old, at: 5_000, heard: 30_000), as: UTF8.self).contains("LATERNOTE"))
    }

    @Test func aMomentWaitsForItsIdeaAndIsNotLost() throws {
        let d = try base.door()
        var e = CastEdits(); e.keepIdea("Loss", at: 7_000); e.stamp(day(1), at: 7_000)
        e.ideas[0].name = "Grief"; e.stamp(day(1), at: 20_000)
        let r = try receiver(try send(d, e, at: 21_000))
        try change(r, at: 10_000) { _ in }
        #expect(try map(r, at: 22_000).first { $0.person.kind == .idea }?.count == 1)
    }

    @Test func aSwitchThatSaysNoneSendsNone() throws {
        let d = try base.door(), st = try base.one("The stranger", d, at: 5_000).person, ma = try base.one("Marta Voss", d, at: 5_000).person
        var e = CastEdits(); e.untie(st, ma, made: "lodger of"); e.stamp(day(1), at: 5_000)
        let going = try #require(d.going(listened: base.heard(36_000), place: 6_000, words: nil, people: true, edits: e))
        #expect(going.counts.namesWords == "1 fix" && going.counts.notesWords == nil)
        #expect(String(decoding: try going.data(names: true, notes: false), as: UTF8.self).contains("taken"))
        // With Cast off nobody goes, so nothing said of them does, and it says so.
        var n = CastEdits(); n.rename(ma, to: "Aunt Marta"); n.setNote("Kind", for: ma); n.stamp(day(1), at: 5_000)
        let off = try #require(d.going(listened: base.heard(36_000), place: 6_000, words: nil, people: false, edits: n))
        #expect(off.counts.namesWords == nil && off.counts.notesWords == nil)
        let text = String(decoding: try off.data(names: true, notes: true), as: UTF8.self)
        #expect(!text.contains("Marta") && !text.contains("Kind"))
    }

    @Test func theirIdeaWithYourNoteIsYours() throws {
        let r = try receiver(try sent()), idea = try #require(try map(r, at: 22_000).first { $0.person.kind == .idea }).person
        try change(r, at: 22_000) { $0.setNote("my thought", for: idea) }
        try r.use(try #require(SentMap(try sent(notes: false))))
        #expect(try map(r, at: 22_000).contains { $0.person.name == "Loss" && $0.note == "my thought" })
    }

    @Test func aSentMapNeverHidesWhoThePhoneFound() throws {
        var b = base.book(); b.showCast = true
        let ines = Person(id: 1, name: "Ines", spellings: ["Ines": 2], mentions: [1_000, 1_500], narrator: false, narrated: [], mentionSpellings: ["Ines", "Ines"])
        let on = try phone([ines], book: b, kind: .off)
        try on.use(try #require(SentMap(try sent())))
        #expect(try map(on, at: 30_000).contains { $0.person.name == "Ines" })
        // One that does not say how much of the book it was made from.
        let d = try phone([ines]), json = #"{"format":"book-map","version":1,"book":{"files":[{"fingerprint":"one"}]},"made":{"things":[{"kind":"person","names":[{"name":"X","from":35000,"said":[35000]}]}]}}"#
        try d.use(try #require(SentMap(Data(json.utf8))))
        #expect(try map(d, at: 30_000).map { "\($0.person.name) \($0.count)" } == ["Ines 2"])
    }
}
