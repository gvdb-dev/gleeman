import Foundation
import Testing
@testable import GleemanKit

/// The one door to a map made elsewhere: nothing from further on than the listener. Made-up books and names only.
struct MapDoorTests {
    static let length = 36_000.0

    /// "The stranger" from the first hour is told to be Elias Voss in the sixth; Marta is told to be his sister in the seventh.
    static let salt = """
    {"format": "book-map", "version": 1, "later": {"new": [1, 2.5, null, true]},
     "book": {"title": "The Salt Ledger", "seconds": 36000, "files": [{"fingerprint": "one", "seconds": 36000}]},
     "made": {"by": {"app": "VoxCarrel", "model": "large", "read": 36000}, "mood": "grim",
      "things": [
       {"kind": "person", "colour": "grey", "names": [
         {"name": "The stranger", "type": "description", "from": 3000, "said": [3000, 3100, 3200, 9000, 9100]},
         {"name": "Elias Voss", "type": "name", "from": 20000, "evidence": [19990], "said": [20000, 20100, 26000, 26100]}]},
       {"kind": "person", "names": [{"name": "Marta Voss", "type": "name", "from": 100, "said": [100, 200, 3000, 9000, 20000, 26000]}]},
       {"kind": "place", "names": [{"name": "Boarding house", "type": "name", "from": 150, "said": [150, 3050, 9050]}]},
       {"kind": "person", "names": [{"name": "Harbour master", "type": "description", "from": 8000, "said": [8000, 8100, 26050]}]},
       {"kind": "person", "names": [{"name": "Josef Crane", "type": "name", "from": 12000, "said": [12000, 12100]}]},
       {"kind": "thing", "names": [{"name": "The ledger", "type": "name", "from": 22000, "said": [22000, 26000]}]},
       {"kind": "person", "names": [{"name": "Nobody Dated", "type": "name", "said": [500, 600]}]},
       {"kind": "idea", "names": [{"name": "Debt", "type": "name", "from": 400, "said": [400]}]},
       {"kind": "weather", "names": [{"name": "Fog", "type": "name", "from": 400, "said": [400]}]},
       "not a thing"],
      "links": [
       {"a": "The stranger", "b": "Marta Voss", "word": "lodger of", "from": 3300},
       {"a": "Elias Voss", "b": "Marta Voss", "word": "brother of", "back": "sister of", "kind": "sibling", "from": 25000, "evidence": [24900, 25000]},
       {"a": "Harbour master", "b": "Josef Crane", "kind": "worksFor", "from": 12100}],
      "same": [{"a": "Harbour master", "b": "Josef Crane", "from": 30000}],
      "scenes": [{"from": 0, "to": 1000}, {"from": 2900, "to": 3400}, {"from": 7900, "to": 9500}, {"from": 19000, "to": 21000}, {"from": 25500, "to": 27000}]}}
    """

    /// What each word or name in the book gives away, and when it is told.
    static let told: [(word: String, from: Double)] = [
        ("Marta", 100), ("Boarding", 150), ("stranger", 3000), ("lodger", 3300), ("Harbour", 8000), ("Josef", 12000), ("Crane", 12000), ("works for", 12100),
        ("Elias", 20000), ("ledger", 22000), ("brother", 25000), ("sister", 25000), ("sibling", 25000), ("Dated", 35_999.5),
    ]

    func door(_ json: String = salt, print: String = "one") throws -> MapDoor {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: root.appending(path: MapDoor.fileName))
        return MapDoor(book(print), folder: root, map: root.appending(path: CastEdits.fileName))
    }

    func book(_ print: String = "one", finished: Bool = false) -> Book {
        Book(title: "The Salt Ledger", author: "", narrator: "", files: [BookFile(name: "a.m4b", duration: Self.length, fingerprint: print)],
             chapters: [Chapter(title: "Chapter 1", start: 0)], hasCover: false, finished: finished)
    }

    func heard(_ to: Double) -> Listened { var l = Listened(); l.add(from: 0, to: to); return l }

    func entries(_ door: MapDoor, at place: Double, _ edits: CastEdits = CastEdits(), listened: Listened? = nil) -> [CastEntry] {
        let l = listened ?? heard(Self.length)
        guard let story = door.story(listened: l, place: place, words: nil) else { return [] }
        return bookMap(story, listened: l, place: place, edits: edits, words: nil)
    }

    // MARK: Nothing from further on

    @Test func atEveryPlaceNothingLaterIsInWhatTheDoorGives() throws {
        let door = try door()
        for place in stride(from: 0.0, through: 35_900, by: 50) + Self.told.map(\.from) {
            let story = try #require(door.story(listened: heard(Self.length), place: place, words: nil))
            var said = ""
            dump(story, to: &said)
            dump(entries(door, at: place), to: &said)
            for t in Self.told where t.from >= place { #expect(!said.localizedCaseInsensitiveContains(t.word), "\(t.word) at \(place)") }
            for hidden in ["Debt", "Fog", "weather", "grim"] { #expect(!said.contains(hidden)) }
            #expect(story.people.flatMap(\.mentions).allSatisfy { $0 < place })
            #expect(story.scenes.allSatisfy { $0.start < place && $0.end <= place })
        }
    }

    @Test func everythingIsThereOnceItIsTold() throws {
        let door = try door()
        var said = ""
        // Before the harbour master and Josef Crane are told to be one, which ends the link between them.
        dump(entries(door, at: 29_000), to: &said)
        for t in Self.told where t.from < 29_000 && t.word != "lodger" && t.word != "sibling" { #expect(said.localizedCaseInsensitiveContains(t.word), "\(t.word)") }
    }

    @Test func theStrangerIsTheStrangerUntilHeIsNamed() throws {
        let door = try door()
        #expect(entries(door, at: 10_000).map(\.person.name).sorted() == ["Boarding house", "Harbour master", "Marta Voss", "The stranger"])
        let late = try #require(entries(door, at: 28_000).first { $0.person.name == "Elias Voss" })
        #expect(late.count == 9)
        #expect(late.earlier?.name == "The stranger" && late.earlier?.until == 20_000)
        #expect(entries(door, at: 10_000).allSatisfy { $0.earlier == nil })
    }

    @Test func twoBecomeOneWhenTheBookSaysSo() throws {
        let door = try door()
        #expect(Set(entries(door, at: 29_000).map(\.person.name)).isSuperset(of: ["Harbour master", "Josef Crane"]))
        let one = try #require(entries(door, at: 31_000).first { $0.person.name == "Josef Crane" })
        #expect(one.count == 5 && one.earlier?.name == "Harbour master" && one.earlier?.until == 30_000)
        #expect(!entries(door, at: 31_000).contains { $0.person.name == "Harbour master" })
    }

    @Test func goingBackHidesItAgain() throws {
        let door = try door()
        #expect(entries(door, at: 28_000).contains { $0.person.name == "Elias Voss" })
        #expect(!entries(door, at: 10_000).contains { $0.person.name == "Elias Voss" })
    }

    @Test func aPartNotHeardTellsNothing() throws {
        var l = Listened()
        l.add(from: 0, to: 10_000)
        l.add(from: 22_500, to: 28_000)
        let all = entries(try door(), at: 28_000, listened: l)
        // He was named in what was skipped.
        #expect(all.contains { $0.person.name == "The stranger" } && !all.contains { $0.person.name == "Elias Voss" })
        #expect(!all.contains { $0.person.name == "Josef Crane" })
    }

    @Test func aPressOfSkipOverANameDoesNotHideItForGood() throws {
        var l = Listened()
        l.add(from: 0, to: 19_980)
        l.add(from: 20_010, to: 28_000)
        #expect(entries(try door(), at: 28_000, listened: l).contains { $0.person.name == "Elias Voss" })
    }

    @Test func aFactWithNoDateWaitsForTheEnd() throws {
        let one = try door()
        #expect(!entries(one, at: 35_000).contains { $0.person.name == "Nobody Dated" })
        var done = one
        done.book.finished = true
        #expect(entries(done, at: Self.length).contains { $0.person.name == "Nobody Dated" })
        // Finished, and heard again from the start.
        #expect(!entries(done, at: 10_000).contains { $0.person.name == "Nobody Dated" })
    }

    @Test func evidenceHeardLaterThanFromHoldsItBack() throws {
        let j = Self.salt.replacingOccurrences(of: "\"evidence\": [19990]", with: "\"evidence\": [24000]")
        #expect(!entries(try door(j), at: 23_000).contains { $0.person.name == "Elias Voss" })
        #expect(entries(try door(j), at: 24_500).contains { $0.person.name == "Elias Voss" })
        let broken = Self.salt.replacingOccurrences(of: "\"evidence\": [19990]", with: "\"evidence\": \"page 9\"")
        #expect(!entries(try door(broken), at: 35_000).contains { $0.person.name == "Elias Voss" })
    }

    @Test func aDescriptionIsShortenedWithoutItsArticle() {
        #expect(initials("The stranger") == "S" && initials("Marta Voss") == "MV" && initials("Clark") == "C" && initials("") == "")
        #expect(shortName("The stranger") == "The stranger" && shortName("Marta Voss") == "Marta")
    }

    // MARK: Whose map it is

    @Test func anotherRecordingsMapIsNotUsed() throws {
        let door = try door(print: "two")
        #expect(door.story(listened: heard(Self.length), place: 30_000, words: nil) == nil)
        #expect(!door.isMade && door.kind == nil)
    }

    @Test func withoutOneThePhonesOwnStoryIsGiven() throws {
        let one = try door("{\"format\": \"something\"}")
        let p = Person(id: 1, name: "Anna", spellings: ["Anna": 1], mentions: [5], narrator: false, narrated: [], mentionSpellings: ["Anna"])
        try Story(people: [p], scenes: [], links: [], kind: .off, madeFrom: 9, music: false).write(to: one.folder.appending(path: Story.fileName))
        #expect(one.story(listened: heard(100), place: 50, words: nil)?.people == [p])
        #expect(one.kind == .off && !one.isMade)
    }

    @Test func aNewerVersionIsNotGuessedAt() throws {
        #expect(try !door(Self.salt.replacingOccurrences(of: "\"version\": 1", with: "\"version\": 2")).isMade)
    }

    @Test func aBookFromAFolderIsMatchedByItsFiles() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appending(path: "a.m4b")
        try Data("some audio".utf8).write(to: file)
        let print = try fingerprint(of: file)
        try Data(Self.salt.replacingOccurrences(of: "\"one\"", with: "\"\(print)\"").utf8).write(to: root.appending(path: MapDoor.fileName))
        let door = MapDoor(book("link:Books/a.m4b"), folder: root, map: root.appending(path: CastEdits.fileName))
        #expect(door.isMade)
        // Its copy freed, the answer is remembered.
        try FileManager.default.removeItem(at: file)
        #expect(door.isMade)
        #expect(try !self.door(print: "link:Books/a.m4b").isMade)
    }

    // MARK: Yours over Made

    func one(_ name: String, _ door: MapDoor, at place: Double, _ e: CastEdits = CastEdits()) throws -> CastEntry {
        try #require(entries(door, at: place, e).first { $0.person.name == name })
    }

    @Test func aNoteAndANameStayWhenGoingBack() throws {
        let door = try door()
        var e = CastEdits()
        let he = try one("Elias Voss", door, at: 28_000).person
        e.setNote("Not to be trusted", for: he)
        #expect(try one("The stranger", door, at: 5_000, e).note == "Not to be trusted")
        e.rename(he, to: "Our man")
        #expect(try one("Our man", door, at: 5_000, e).note == "Not to be trusted")
        #expect(try one("Our man", door, at: 28_000, e).earlier == nil)
    }

    @Test func kindsComeFromTheMapUnlessTheListenerSaysOtherwise() throws {
        let door = try door()
        let house = try one("Boarding house", door, at: 5_000).person
        #expect(house.kind == .place)
        var e = CastEdits()
        e.setKind(house, to: .person)
        let now = try one("Boarding house", door, at: 5_000, e).person
        #expect(now.kind == .person)
        e.setKind(now, to: .place)
        #expect(e == CastEdits())
    }

    @Test func aMadeLinkIsNotYouSaid() throws {
        let door = try door()
        let he = try one("The stranger", door, at: 5_000)
        let link = try #require(he.linked.first { $0.name == "Marta Voss" })
        #expect(link.phrase == "Lodger of Marta Voss" && link.row == "Lodger of Marta Voss" && link.made != nil)
        // From her side there is only his word for it.
        #expect(try one("Marta Voss", door, at: 5_000).linked.first { $0.name == "The stranger" }?.row == "Lodger of Marta Voss")
        // The newest said of them, with its other side.
        #expect(try one("Elias Voss", door, at: 28_000).linked.first { $0.name == "Marta Voss" }?.row == "Brother of Marta Voss")
        #expect(try one("Marta Voss", door, at: 28_000).linked.first { $0.name == "Elias Voss" }?.row == "Sister of Elias Voss")
    }

    @Test func aMadeLinkTakenAwayStaysAwayAndALaterOneStillComes() throws {
        let door = try door()
        let he = try one("The stranger", door, at: 5_000), she = try one("Marta Voss", door, at: 5_000)
        var e = CastEdits()
        e.untie(he.person, she.person, made: he.linked.first { $0.id == she.id }?.made)
        e = try JSONDecoder().decode(CastEdits.self, from: JSONEncoder().encode(e))
        #expect(try one("The stranger", door, at: 5_000, e).linked.first { $0.name == "Marta Voss" }?.label == nil)
        #expect(try one("Elias Voss", door, at: 28_000, e).linked.first { $0.name == "Marta Voss" }?.label == "brother of")
    }

    @Test func theListenersLinkWins() throws {
        let door = try door()
        let he = try one("The stranger", door, at: 5_000), she = try one("Marta Voss", door, at: 5_000)
        var e = CastEdits()
        e.tie(he.person, to: she.person, .against)
        let link = try one("The stranger", door, at: 5_000, e).linked.first { $0.name == "Marta Voss" }
        #expect(link?.row == "Against Marta Voss, you said" && link?.made == nil)
    }

    @Test func aPlaceKeptByHandIsTheMadeOne() throws {
        var e = CastEdits()
        e.keep("the boarding house", at: 170, as: .place)
        let all = entries(try door(), at: 5_000, e).filter { $0.person.kind == .place }
        #expect(all.count == 1 && all.first?.person.kept.count == 1)
    }

    @Test func aNoteOnANameTheMacDoesNotHaveIsNotLost() throws {
        var e = CastEdits()
        e.notes["Old Tam"] = "Feeds the gulls"
        let door = try door()
        let words = [TimedWord(text: "Old", start: 60, end: 60.4), TimedWord(text: "Tam", start: 60.5, end: 61), TimedWord(text: "left.", start: 61.1, end: 62)]
        let story = try #require(door.story(listened: heard(9000), place: 5_000, words: words))
        #expect(bookMap(story, listened: heard(9000), place: 5_000, edits: e, words: words).first { $0.person.name == "Old Tam" }?.note == "Feeds the gulls")
    }

    // MARK: The file

    @Test func whatIsNotKnownIsKeptAndWrittenBack() throws {
        let file = try #require(BookmapFile(Data(Self.salt.utf8)))
        let again = try JSONDecoder().decode(JSONValue.self, from: file.data())
        #expect(try again == JSONDecoder().decode(JSONValue.self, from: Data(Self.salt.utf8)))
    }

    @Test(arguments: ["", "[]", "{}", "null", "{\"format\":\"book-map\"}", "{\"format\":\"book-map\",\"version\":1,\"made\":7}",
                      "{\"format\":\"book-map\",\"version\":1,\"book\":{\"files\":[{\"fingerprint\":\"one\"}]},\"made\":{\"things\":{},\"links\":3,\"same\":null,\"scenes\":\"x\"}}"])
    func nonsenseNeverStopsTheBook(_ json: String) throws {
        _ = entries(try door(json), at: 5_000)
    }

    @Test func twoOfOneNameAreNotMixedUp() throws {
        let j = Self.salt.replacingOccurrences(of: "\"Harbour master\", \"type\"", with: "\"Marta Voss\", \"type\"")
        let all = entries(try door(j), at: 10_000)
        #expect(all.filter { $0.person.name == "Marta Voss" }.count == 1)
        #expect(all.first { $0.person.name == "Marta Voss" }?.count == 4)
        // Who a link to that name means is not known.
        #expect(all.first { $0.person.name == "The stranger" }?.linked.allSatisfy { $0.label == nil } == true)
    }

    // MARK: Found in review

    @Test func manyPressesOfSkipAreNotHearing() throws {
        var l = heard(10_000)
        for i in 1...400 { let t = 10_000 + Double(i) * 30; l.add(from: t, to: t + 0.2) }
        let all = entries(try door(), at: 22_000.1, listened: l)
        #expect(all.contains { $0.person.name == "The stranger" } && !all.contains { $0.person.name == "Elias Voss" || $0.person.name == "Josef Crane" })
    }

    @Test func withPeopleOffTheMacsPlacesAreOffToo() throws {
        let story = try #require(door().story(listened: heard(36_000), place: 5_000, words: nil))
        var e = CastEdits()
        e.keepIdea("Loss", at: 10)
        e.keep("harbour", at: 170, as: .place)
        #expect(Set(bookMap(story, listened: heard(36_000), place: 5_000, edits: e, words: nil, showPeople: false).map(\.person.kind)) == [.idea, .place])
        e = CastEdits()
        e.keepIdea("Loss", at: 10)
        #expect(bookMap(story, listened: heard(36_000), place: 5_000, edits: e, words: nil, showPeople: false).map(\.person.name) == ["Loss"])
        // One with a note of the listener's own stays.
        e.setNote("Damp", for: try one("Boarding house", door(), at: 5_000).person)
        #expect(bookMap(story, listened: heard(36_000), place: 5_000, edits: e, words: nil, showPeople: false).count == 2)
    }

    @Test func aPlaceKeptByHandKeepsTheMacsLinks() throws {
        let j = Self.salt.replacingOccurrences(of: "\"links\": [", with: "\"links\": [{\"a\": \"Marta Voss\", \"b\": \"Boarding house\", \"word\": \"lives at\", \"from\": 200},")
        var e = CastEdits()
        e.keep("the boarding house", at: 170, as: .place)
        #expect(try one("Marta Voss", door(j), at: 5_000, e).linked.contains { $0.label == "lives at" })
    }

    @Test func keptAsAPersonItIsOne() throws {
        var e = CastEdits()
        e.keep("Boarding house", at: 170, as: .person, made: .place)
        #expect(try one("Boarding house", door(), at: 5_000, e).person.kind == .person)
    }

    @Test func calledAPersonItStaysWholeWhenItIsNamed() throws {
        let j = Self.salt.replacingOccurrences(of: "{\"kind\": \"person\", \"colour\"", with: "{\"kind\": \"thing\", \"colour\"")
        var e = CastEdits()
        e.setKind(try one("The stranger", door(j), at: 5_000).person, to: .person)
        #expect(try one("Elias Voss", door(j), at: 28_000, e).person.kind == .person)
        #expect(try one("Elias Voss", door(j), at: 28_000, e).count == 9)
    }

    @Test func aNewFileOfTheSameNameIsAnotherRecording() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appending(path: "a.m4b")
        try Data("old audio".utf8).write(to: file)
        try Data(Self.salt.replacingOccurrences(of: "\"one\"", with: "\"\(fingerprint(of: file))\"").utf8).write(to: root.appending(path: MapDoor.fileName))
        let door = MapDoor(book("link:B/a"), folder: root, map: root.appending(path: CastEdits.fileName))
        #expect(door.isMade)
        try Data("another recording".utf8).write(to: file)
        #expect(!door.isMade)
    }

    @Test func takingOnesOwnLinkAwayDoesNotBringTheMacsBack() throws {
        let door = try door(), he = try one("The stranger", door, at: 5_000), she = try one("Marta Voss", door, at: 5_000)
        var e = CastEdits()
        e.untie(he.person, she.person, made: he.linked.first { $0.id == she.id }?.made)
        e.tie(he.person, to: she.person, .friend)
        e.untie(he.person, she.person)
        #expect(try one("The stranger", door, at: 5_000, e).linked.first { $0.name == "Marta Voss" }?.label == nil)
    }

    @Test func theOrderOfTheFileSaysNothing() throws {
        func names(_ order: [String]) throws -> [String] {
            let t = order.map { "{\"kind\":\"person\",\"names\":[{\"name\":\"\($0)\",\"from\":100,\"said\":[100]}]}" }.joined(separator: ",")
            return entries(try door("{\"format\":\"book-map\",\"version\":1,\"book\":{\"files\":[{\"fingerprint\":\"one\"}]},\"made\":{\"things\":[\(t)]}}"), at: 5_000).map(\.person.name)
        }
        #expect(try names(["Zed", "Abe"]) == names(["Abe", "Zed"]))
    }

    @Test func onlyTheIsLeftOutOfInitials() {
        #expect(initials("An Nguyen") == "AN" && shortName("An Nguyen") == "An")
    }
}
