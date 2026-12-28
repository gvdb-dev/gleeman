import Foundation
import Testing
@testable import GleemanKit

private func date(_ after: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + after) }

/// One book on an Audiobookshelf server, by the rules of its own code (3.0.1, `MediaProgress.applyProgressUpdate`):
/// it takes any place it is given, also one older than its own, and "not finished" said of a finished book puts it back to the start.
private actor Server {
    var place: (seconds: Double, finished: Bool, at: Date)?
    var isUp = true
    /// Takes the next place and says nothing back, as when the connection breaks.
    var losesAnswer = false
    /// Turns the next place away, as a server that is starting does.
    var refuses = false
    private(set) var said = 0
    init(_ seconds: Double? = nil, finished: Bool = false, at: Date = date(0)) { place = seconds.map { ($0, finished, at) } }
    func elsewhere(_ seconds: Double, finished: Bool = false, at: Date) { place = (seconds, finished, at) }
    func set(up: Bool) { isUp = up }
    func refuseNext() { refuses = true }
    func loseNextAnswer() { losesAnswer = true }

    func answer(_ method: String, _ body: Data?) throws -> (data: Data, status: Int) {
        guard isUp else { throw URLError(.notConnectedToInternet) }
        if method == "GET" {
            guard let place else { return (Data("Not Found".utf8), 404) }
            let ms = Int(place.at.timeIntervalSince1970 * 1_000)
            return (try JSONSerialization.data(withJSONObject: ["currentTime": place.seconds, "isFinished": place.finished, "lastUpdate": ms] as [String: Any]), 200)
        }
        said += 1
        if refuses { refuses = false; return (Data(), 503) }
        let new = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any] ?? [:]
        var now = place ?? (0, false, .now), seconds = new["currentTime"] as? Double
        let before = now.seconds
        if let finished = new["isFinished"] as? Bool {
            if !finished, now.finished { now.seconds = 0; seconds = nil }
            now.finished = finished
        }
        if let seconds { now.seconds = seconds }
        let nearEnd = (new["duration"] as? Double).map { $0 - now.seconds < 10 } ?? false
        if nearEnd { now.finished = true } else if now.finished, now.seconds != before { now.finished = false }
        now.at = (new["lastUpdate"] as? Double).map { Date(timeIntervalSince1970: $0 / 1_000) } ?? .now
        place = now
        if losesAnswer { losesAnswer = false; throw URLError(.networkConnectionLost) }
        return (Data(), 200)
    }
}

@Suite struct SayPlaceTests {
    let book = UUID(), folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let shared: SharedPlaces
    init() { shared = SharedPlaces(folder: folder) }

    private func say(_ seconds: Double, finished: Bool = false, at: Date, to server: Server, before: Double? = nil) async -> Saying {
        await Step.say(WaitingPlace(book: book, seconds: seconds, finished: finished, at: at), duration: 36_000, shared: shared, before: before) { try await server.answer($0, $1) }
    }

    @Test func aPlaceHeardOfflineNeverStandsOverALaterOneElsewhere() async {
        let server = Server()
        #expect(await say(3_000, at: date(0), to: server) == .arrived)
        // An hour in, offline, on this phone; then five hours in on another; then this phone is back.
        await server.elsewhere(18_000, at: date(9_000))
        #expect(await say(3_600, at: date(600), to: server) == .apart(RemotePlace(seconds: 18_000, at: date(9_000), finished: false)))
        #expect(await server.place?.seconds == 18_000)
    }
    @Test func aBookBegunHereDoesNotStandOverThePlaceTheServerHas() async {
        let server = Server(18_000)
        #expect(await say(8, at: date(100), to: server) == .apart(RemotePlace(seconds: 18_000, at: date(0), finished: false)))
        #expect(await server.place?.seconds == 18_000)
    }
    @Test func aPlaceFurtherBackElsewhereIsAskedAboutToo() async {
        let server = Server()
        _ = await say(3_000, at: date(0), to: server)
        await server.elsewhere(600, at: date(50))
        #expect(await say(9_000, at: date(100), to: server) == .apart(RemotePlace(seconds: 600, at: date(50), finished: false)))
        #expect(await server.place?.seconds == 600)
    }
    @Test func clocksThatAreWrongChangeNothing() async {
        let server = Server()
        _ = await say(3_000, at: date(0), to: server)
        // The other device's clock is a day behind.
        await server.elsewhere(18_000, at: date(-86_400))
        #expect(await say(3_600, at: date(600), to: server) == .apart(RemotePlace(seconds: 18_000, at: date(-86_400), finished: false)))
    }
    @Test func listeningOnHereIsSaidWithoutAsking() async {
        let server = Server()
        for (index, seconds) in [3_000.0, 3_020, 9_000, 120].enumerated() { #expect(await say(seconds, at: date(Double(index)), to: server) == .arrived) }
        #expect(await server.place?.seconds == 120)
    }
    @Test func aPlaceCloseToMineIsNotWorthAsking() async {
        let server = Server()
        _ = await say(3_000, at: date(0), to: server)
        await server.elsewhere(3_610, at: date(500))
        #expect(await say(3_600, at: date(600), to: server) == .arrived)
        #expect(await server.place?.seconds == 3_600)
    }
    @Test func onceTheListenerHasChosenMineIsSaid() async throws {
        let server = Server(18_000)
        _ = await say(3_600, at: date(100), to: server)
        try await shared.settle(book, at: 18_000)
        #expect(await say(3_620, at: date(120), to: server) == .arrived)
        #expect(await server.place?.seconds == 3_620)
    }
    @Test func aPlaceThatMovesAgainAfterTheChoiceIsAskedAboutAgain() async throws {
        let server = Server(18_000)
        _ = await say(3_600, at: date(100), to: server)
        try await shared.settle(book, at: 18_000)
        await server.elsewhere(20_000, at: date(110))
        #expect(await say(3_620, at: date(120), to: server) == .apart(RemotePlace(seconds: 20_000, at: date(110), finished: false)))
    }
    @Test func anAnswerThatNeverCameIsNotTakenForAnotherDevice() async {
        let server = Server()
        _ = await say(3_000, at: date(0), to: server)
        await server.loseNextAnswer()
        #expect(await say(3_600, at: date(600), to: server) == .waits)
        #expect(await server.place?.seconds == 3_600)
        #expect(await say(5_000, at: date(2_000), to: server) == .arrived)
    }
    @Test func aServerThatCannotBeAskedIsToldNothing() async {
        let server = Server(18_000)
        await server.set(up: false)
        #expect(await say(3_600, at: date(600), to: server) == .waits)
        #expect(await server.said == 0)
    }
    @Test func whatWasSharedIsStillKnownAfterARestart() async {
        let server = Server()
        _ = await say(3_000, at: date(0), to: server)
        let again = SharedPlaces(folder: folder)
        let said = await Step.say(WaitingPlace(book: book, seconds: 9_000, finished: false, at: date(700)), duration: 36_000, shared: again) { try await server.answer($0, $1) }
        #expect(said == .arrived)
    }
    @Test func thePlaceAnEarlierGleemanSaidCounts() async {
        let server = Server(3_000)
        #expect(await say(9_000, at: date(600), to: server, before: 3_000) == .arrived)
        #expect(await server.place?.seconds == 9_000)
    }
    @Test func aBookFinishedElsewhereIsNotPutBackToTheStart() async {
        let server = Server()
        _ = await say(3_000, at: date(0), to: server)
        // Ticked as finished there, which leaves the place as it was; this phone's place is from before that.
        await server.elsewhere(3_000, finished: true, at: date(900))
        #expect(await say(3_600, at: date(600), to: server) == .arrived)
        #expect(await server.place?.finished == true)
        #expect(await server.place?.seconds == 3_000)
    }
    @Test func listeningAgainToAFinishedBookKeepsItsPlace() async {
        let server = Server()
        _ = await say(35_995, finished: true, at: date(0), to: server)
        #expect(await server.place?.finished == true)
        #expect(await say(600, at: date(5_000), to: server) == .arrived)
        #expect(await server.place?.seconds == 600)
    }
    @Test func finishingHereLeavesAPlaceFromElsewhere() async {
        let server = Server()
        _ = await say(3_000, at: date(0), to: server)
        await server.elsewhere(18_000, at: date(900))
        let theirs = RemotePlace(seconds: 18_000, at: date(900), finished: false)
        await Step.sayFinished(book, seconds: 35_995, duration: 36_000, at: date(600), theirs: theirs, shared: shared) { try await server.answer($0, $1) }
        #expect(await server.place?.finished == true)
        #expect(await server.place?.seconds == 18_000)
    }
    @Test func finishingHereSaysThePlaceAndIsNotAskedAboutLater() async {
        let server = Server()
        _ = await say(3_000, at: date(0), to: server)
        let theirs = RemotePlace(seconds: 3_000, at: date(0), finished: false)
        await Step.sayFinished(book, seconds: 35_995, duration: 36_000, at: date(600), theirs: theirs, shared: shared) { try await server.answer($0, $1) }
        #expect(await server.place?.seconds == 35_995)
        #expect(await say(600, at: date(5_000), to: server) == .arrived)
    }
    @Test func theCardSaysWhenTheOtherPlaceIsFurtherBack() {
        let back = RemotePlace(seconds: 600, at: date(0), finished: false)
        #expect(Step.title(back, mine: 9_000) == "You also listened elsewhere")
        #expect(Step.title(back, mine: 60) == "You are further on elsewhere")
        #expect(Step.spot(960, chapters: [Chapter(title: "Economy", start: 0), Chapter(title: "The Ponds", start: 600)]) == "The Ponds, 6 min in")
    }
    @Test func aPlaceTurnedAwayRightAfterAnUpdateIsNotAskedAboutLater() async {
        let server = Server(3_000)
        await server.refuseNext()
        #expect(await say(9_000, at: date(600), to: server, before: 3_000) == .waits)
        #expect(await say(9_100, at: date(700), to: server, before: 3_000) == .arrived)
    }
    @Test func nothingIsSaidWhileWhatWasSharedCannotBeRead() async throws {
        let server = Server()
        _ = await say(3_000, at: date(0), to: server)
        let file = folder.appending(path: "shared-places.json")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let locked = SharedPlaces(folder: folder)
        func tell(_ seconds: Double) async -> Saying {
            await Step.say(WaitingPlace(book: book, seconds: seconds, finished: false, at: date(700)), duration: 36_000, shared: locked) { try await server.answer($0, $1) }
        }
        #expect(await tell(9_000) == .waits)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(await tell(9_000) == .arrived)
    }
}
