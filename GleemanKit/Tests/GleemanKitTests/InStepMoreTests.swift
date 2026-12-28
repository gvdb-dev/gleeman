import Foundation
import Testing
@testable import GleemanKit

private func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + seconds) }
private func book(narrator: String = "", sound: Sound? = nil) -> Book {
    Book(title: "Walden", author: "Henry David Thoreau", narrator: narrator, files: [], chapters: [], hasCover: false, sound: sound)
}

@Suite struct FinishedFlagTests {
    @Test func settingFinishedNotesWhen() {
        var walden = book()
        walden.setFinished(true, at: date(10))
        #expect(walden.finished && walden.finishedAt == date(10))
        walden.setFinished(false, at: date(20))
        #expect(!walden.finished && walden.finishedAt == date(20))
        walden.setFinished(false, at: date(30))
        #expect(walden.finishedAt == date(20), "nothing changed, so the time stands")
    }

    @Test func theNewerSideWins() {
        let theirs = FinishedFlag(value: true, setAt: date(50), device: "Mac")
        #expect(Step.finished(mine: false, mineAt: date(10), theirs: theirs, sent: nil) == FlagStep(take: theirs, send: false))
        #expect(Step.finished(mine: false, mineAt: date(90), theirs: theirs, sent: nil) == FlagStep(take: nil, send: true))
        let cleared = FinishedFlag(value: false, setAt: date(50), device: "Mac")
        #expect(Step.finished(mine: true, mineAt: date(10), theirs: cleared, sent: nil).take == cleared, "back to not finished travels too")
    }

    @Test func equalTimesGoToTheMac() {
        let theirs = FinishedFlag(value: true, setAt: date(50), device: nil)
        #expect(Step.finished(mine: false, mineAt: date(50), theirs: theirs, sent: nil).take == theirs)
    }

    @Test func nothingIsDoneWhenBothAgree() {
        let theirs = FinishedFlag(value: true, setAt: date(50), device: nil)
        #expect(Step.finished(mine: true, mineAt: date(90), theirs: theirs, sent: nil) == FlagStep(take: nil, send: false))
        #expect(Step.finished(mine: true, mineAt: nil, theirs: theirs, sent: nil) == FlagStep(take: nil, send: false))
    }

    @Test func aFlagTheMacHasNotGotIsSaidOnce() {
        #expect(Step.finished(mine: true, mineAt: date(10), theirs: nil, sent: nil).send)
        #expect(!Step.finished(mine: true, mineAt: date(10), theirs: nil, sent: date(10)).send)
        #expect(!Step.finished(mine: false, mineAt: nil, theirs: nil, sent: nil).send, "never set here: nothing to say")
    }

    @Test func theFlagIsSaidWithThePlaceAndReadBack() throws {
        let flag = FinishedFlag(value: false, setAt: date(7), device: "Phone")
        let body = try Step.body(seconds: 60, duration: 600, finished: false, at: date(5), flag: flag)
        let said = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let inner = try #require(said["voxcarrelFinished"] as? [String: Any])
        #expect(inner["value"] as? Bool == false && inner["setAt"] as? Int == 1_800_000_007_000 && inner["device"] as? String == "Phone")
        #expect(said["isFinished"] as? Bool == false)

        let answer = Data(#"{"mediaProgress":[{"libraryItemId":"12","currentTime":60,"isFinished":false,"lastUpdate":1800000005000,"voxcarrelFinished":{"value":true,"setAt":1800000050000,"device":"Mac"}},{"libraryItemId":"13","currentTime":5,"isFinished":true,"lastUpdate":1}]}"#.utf8)
        let places = try Shelf.places(inSignIn: answer)
        #expect(places["12"]?.flag == FinishedFlag(value: true, setAt: date(50), device: "Mac"))
        #expect(places["13"]?.flag == nil)
    }

    @Test func whatTheMacOffersIsRead() {
        let about = Data(#"{"app":"voxcarrel","interface":2,"capabilities":["marks.v1","place.finished.v1"]}"#.utf8)
        #expect(Shelf.capabilities(inAbout: about) == ["marks.v1", "place.finished.v1"])
        #expect(Shelf.capabilities(inAbout: Data(#"{"app":"voxcarrel","marks":true}"#.utf8)).isEmpty)
    }

    @Test func onlyAnAnswerThatSaysSoIsVoxCarrel() {
        #expect(Shelf.isVoxCarrel(about: Data(#"{"app":"voxcarrel","marks":true}"#.utf8)))
        // A web app, or a proxy before it, may answer any address with a page of its own.
        #expect(!Shelf.isVoxCarrel(about: Data("<!DOCTYPE html><title>Audiobookshelf</title>".utf8)))
        #expect(!Shelf.isVoxCarrel(about: Data(#"{"app":"audiobookshelf"}"#.utf8)))
    }
}

@Suite struct ListeningTests {
    @Test func speedChangedHereAndSoundChangedThereAreBothKept() {
        let base = Listening(speed: 1.0, sound: Sound(.warmer))
        let mine = Listening(speed: 1.5, sound: Sound(.warmer)), theirs = Listening(speed: 1.0, sound: Sound(.lessBoom))
        let settled = Step.settle(base: base, mine: mine, theirs: theirs)
        #expect(settled.value == Listening(speed: 1.5, sound: Sound(.lessBoom)))
        #expect(settled.send, "the speed still has to be said")
    }

    @Test func whatOnlyTheyChangedIsTakenAndNotSentBack() {
        let base = Listening(speed: 1.0, sound: nil)
        let settled = Step.settle(base: base, mine: base, theirs: Listening(speed: 1.2, sound: Sound(.softer)))
        #expect(settled.value == Listening(speed: 1.2, sound: Sound(.softer)) && !settled.send)
    }

    @Test func theSameValueChangedOnBothSidesKeepsMine() {
        let settled = Step.settle(base: Listening(speed: 1.0, sound: nil), mine: Listening(speed: 1.5, sound: nil), theirs: Listening(speed: 2.0, sound: nil))
        #expect(settled.value.speed == 1.5 && settled.send)
    }
}

@Suite struct ReachingTests {
    @Test func aMacFoundOnTheNetworkKeepsItsNameBesideItsNumber() {
        let addresses = Connecting.addresses(ip: URL(string: "http://192.168.1.20:8085"), host: "Guys-MacBook-Pro.local.", port: 8085)
        #expect(addresses.map(\.absoluteString) == ["http://192.168.1.20:8085", "http://Guys-MacBook-Pro.local:8085"])
        #expect(Connecting.addresses(ip: nil, host: "mac.local", port: 8085).map(\.absoluteString) == ["http://mac.local:8085"])
        #expect(Connecting.addresses(ip: URL(string: "http://192.168.1.20:8085"), host: nil, port: 8085).count == 1)
        #expect(Connecting.addresses(ip: nil, host: " ", port: 8085).isEmpty)
    }

    @Test func theThreeFailuresAreToldApart() {
        #expect(Step.trouble(mac: true, problem: .unreachable) == "Your Mac cannot be reached just now. Check that it is awake and that VoxCarrel is open.")
        #expect(Step.trouble(mac: true, problem: .notServing) == "VoxCarrel on your Mac is not serving players just now.")
        #expect(Step.trouble(mac: true, problem: .noLibrary) == "No library is open in VoxCarrel on your Mac.")
        #expect(Step.trouble(mac: true, problem: .refused).hasPrefix("VoxCarrel no longer knows this iPhone."))
        #expect(Step.trouble(mac: false, problem: .notServing) == "The server cannot be reached just now. Check that it is running, and that this iPhone is on a network that reaches it.", "only VoxCarrel answers this way")
        #expect(Step.trouble(mac: false, problem: .refused, at: URL(string: "http://nas.local:13378")) == "The server has signed Gleeman out. Add it again as http://nas.local:13378: nothing here is lost.")
    }

    @Test func whatAnAnswerMeans() {
        #expect(StepTrouble(status: 404) == .notServing)
        #expect(StepTrouble(status: 503) == .noLibrary)
        #expect(StepTrouble(status: 401) == .refused && StepTrouble(status: 403) == .refused)
        #expect(StepTrouble(status: 500) == .unreachable)
    }

    @Test func wordsOutOfReachAreAskedForAgain() {
        // VoxCarrel says 503 when the drive with the library is away: the words are still there, only not now.
        #expect(Step.wordsAway(status: 503))
        #expect(!Step.wordsAway(status: 404), "a book with no words")
        #expect(!Step.wordsAway(status: 200) && !Step.wordsAway(status: 500))
    }
}

@Suite struct SeveralNarratorsTests {
    @Test func namesAreCounted() {
        #expect(Narrators.names("Gordon Griffin") == ["Gordon Griffin"])
        #expect(Narrators.names("Juliet Stevenson, Samuel West") == ["Juliet Stevenson", "Samuel West"])
        #expect(Narrators.names("Juliet Stevenson & Samuel West").count == 2)
        #expect(Narrators.names("Juliet Stevenson and Samuel West; A Third").count == 3)
        #expect(Narrators.names("Alexander Scourby").count == 1, "the and inside a name is not a join")
        #expect(Narrators.names("  ").isEmpty)
    }

    @Test func aBookWithTwoNarratorsHasNoNarratorSound() {
        var choices = SoundChoices()
        choices.all = Sound(.warmer)
        var pair = book(narrator: "Juliet Stevenson, Samuel West")
        #expect(!choices.hasNarrator(pair))
        choices.choose(Sound(.lessBoom), for: .narrator, book: &pair)
        #expect(pair.sound == Sound(.lessBoom) && choices.narrators.isEmpty, "it becomes the book's own sound")
        #expect(choices.scope(for: pair) == .book)
    }

    @Test func aSoundOnceKeptForAPairIsNoLongerPlayed() {
        var choices = SoundChoices()
        choices.all = Sound(.warmer)
        choices.narrators["juliet stevenson, samuel west"] = Sound(.softer)
        let pair = book(narrator: "Juliet Stevenson, Samuel West")
        #expect(choices.sound(for: pair) == Sound(.warmer) && choices.scope(for: pair) == .all)
    }

    @Test func evenVolumeCanBeTheBooksOwn() {
        var walden = book()
        #expect(walden.evens(app: true) && !walden.evens(app: false))
        walden.evenVolume = false
        #expect(!walden.evens(app: true))
        walden.evenVolume = true
        #expect(walden.evens(app: false))
    }
}

@Suite struct SuggestedSoundTests {
    @Test func aTagInTheFileIsReadAsASound() {
        let tag = #"{"preset":"lessBoom","bands":[-8,-6,-2,0,0,0],"from":"lessBoom","setBy":"voxcarrel","setAt":1765531000000,"basis":"boomy room"}"#
        #expect(Sound.suggestion(fromTag: tag) == Sound(.lessBoom))
        var custom = Sound(.custom)
        custom.bands = [-3, 0, 0, 4.5, 12, -12]
        custom.from = .clearerVoice
        #expect(Sound.suggestion(fromTag: #"{"preset":"custom","bands":[-3,0,0,4.6,40,-40],"from":"clearerVoice"}"#) == custom, "sliders are kept within reach and to half steps")
    }

    @Test func aTagThatMakesNoSenseIsNoSuggestion() {
        #expect(Sound.suggestion(fromTag: "louder please") == nil)
        #expect(Sound.suggestion(fromTag: #"{"preset":"disco"}"#) == nil)
        #expect(Sound.suggestion(fromTag: #"{"preset":"custom","bands":[1,2]}"#) == nil, "custom needs its six sliders")
        #expect(Sound.suggestion(fromTag: #"{"preset":"warmer"}"#) == Sound(.warmer), "a named preset needs no more")
    }

    @Test func customStartsFromASuggestionThatIsCustom() {
        var suggested = Sound(.custom)
        suggested.bands = [0, -4, 0, 3, 0, 0]
        #expect(Sound(.warmer).customising(suggested: suggested) == suggested)
        #expect(Sound(.warmer).customising(suggested: Sound(.lessBoom)) == Sound(.warmer).customised(), "a named suggestion has its own row")
        var mine = Sound(.custom)
        mine.bands = [1, 1, 1, 1, 1, 1]
        #expect(mine.customising(suggested: suggested) == mine, "sliders already set are never replaced")
    }

    @Test func theSuggestionIsKeptWithTheBookAndIsNotPlayed() async throws {
        var walden = book()
        walden.suggested = Sound(.lessBoom)
        var choices = SoundChoices()
        choices.all = Sound(.warmer)
        #expect(choices.sound(for: walden) == Sound(.warmer))
        let kept = try JSONDecoder().decode(Book.self, from: JSONEncoder().encode(walden))
        #expect(kept.suggested == Sound(.lessBoom))
    }
}

@Suite struct NotHereYetTests {
    @Test func aServerBookWithOnlyItsCoverIsNotOnThisPhone() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let library = try Library(folder: folder), connection = UUID()
        let listed = ShelfBook(id: "12", title: "The Odyssey", author: "Homer", narrator: "", series: nil, seriesNumber: nil, duration: 300, size: nil)
        let book = Shelf.book(for: listed, connection: connection, id: UUID())
        try await library.add(book)
        #expect(!library.hasAudio(book))
        // Its cover arrives before any of its audio does.
        let own = library.folder(for: book.id)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        try Data("jpeg".utf8).write(to: own.appending(path: "cover.jpg"))
        #expect(!library.hasAudio(book), "a cover is not the book")
        library.free(book)
        #expect(FileManager.default.fileExists(atPath: own.appending(path: "cover.jpg").path), "freeing a book that was never fetched leaves its cover")
    }
}
