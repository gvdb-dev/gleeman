import Foundation
import Testing
@testable import GleemanKit

/// A device's library as an app has it: the two real stores, and books in memory.
actor TestShelf: CloudShelf {
    let marks: MarkStore, places: PlaceStore
    var library: [UUID: Book] = [:]
    var prints: [UUID: [String]] = [:]
    var cannotRead: Set<UUID> = []
    var isAway = false
    /// The book is open, so it is not begun from another device.
    var isOpen: Set<UUID> = []
    /// Done once, just before the next marks are taken: what the listener does in that moment.
    var beforeReceiving: (@Sendable () async -> Void)?
    private(set) var marksRead = 0, placesRead = 0

    init(_ folder: URL) { (marks, places) = (MarkStore(folder: folder), PlaceStore(folder: folder)) }
    func set(_ change: @Sendable (isolated TestShelf) -> Void) { change(self) }

    func books() -> [Book]? { isAway ? nil : Array(library.values) }
    func prints(of book: Book) -> [String] { prints[book.id] ?? [] }
    func placeStamps() async -> [UUID: Date] { await places.stamps() }
    func place(of book: UUID) async -> Place? { placesRead += 1; return await places.known(for: book) }
    func markStamps() async -> [UUID: Date] { await marks.stamps() }
    func marks(of book: UUID) async throws -> (marks: [Mark], deleted: [UUID: Date]) {
        marksRead += 1
        if cannotRead.contains(book) { throw MarkError.unreadable }
        return try await marks.all(for: book)
    }
    func receive(_ news: [MarkNews], in book: UUID) async throws -> Set<UUID> {
        if let first = beforeReceiving { beforeReceiving = nil; await first() }
        return try await marks.receive(news, in: book)
    }
    func begin(_ book: UUID, at place: RemotePlace) async { if isOpen.contains(book) { return }; try? await places.save(Place(seconds: place.seconds, saved: place.at), for: book) }
    func finish(_ book: UUID, _ finished: Bool, at: Date) { library[book]?.finished = finished; library[book]?.finishedAt = at }
}

/// A clock that is set by hand.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var time: Date
    init(_ time: Date) { self.time = time }
    var now: Date { lock.withLock { time } }
    func go(_ seconds: TimeInterval) { lock.withLock { time += seconds } }
}

/// One device: its library, its way to iCloud and its rounds. It can be started again from its files.
final class TestDevice: Sendable {
    let name: String, app: String, folder: URL, shelf: TestShelf, store: MemoryCloudStore, clock: TestClock
    nonisolated(unsafe) var sync: CloudRound
    init(_ name: String, _ cloud: MemoryCloud, _ clock: TestClock, app: String? = nil) throws {
        self.app = app ?? name
        folder = try emptyFolder()
        (self.name, self.clock, shelf, store) = (name, clock, TestShelf(folder), MemoryCloudStore(cloud))
        sync = CloudRound(store: store, shelf: shelf, folder: folder, device: name, app: self.app, deviceName: name) { clock.now }
    }
    func restart() { let clock = clock; sync = CloudRound(store: store, shelf: shelf, folder: folder, device: name, app: self.app, deviceName: name) { clock.now } }
    @discardableResult func round(open: UUID? = nil) async -> CloudRound.Outcome { await sync.round(open: open) }

    func add(_ title: String = "Emma", length: Double = 36_000, prints: [String] = [], id: UUID = UUID()) async -> UUID {
        var book = Book(id: id, title: title, author: "Jane Austen", narrator: "", files: [BookFile(name: "a.m4b", duration: length, fingerprint: "")], chapters: [Chapter(title: title, start: 0)], hasCover: false)
        book.added = clock.now
        await shelf.set { [book] in $0.library[book.id] = book; $0.prints[book.id] = prints }
        return book.id
    }
    func mark(_ note: String, in book: UUID, at place: Double = 100) async throws -> UUID {
        let mark = try await shelf.marks.press(book: book, place: place, at: clock.now).mark
        try await write(note, on: mark.id, in: book)
        return mark.id
    }
    func write(_ note: String, on mark: UUID, in book: UUID) async throws {
        let now = clock.now
        _ = try await shelf.marks.update(mark, in: book, byListener: false) { $0.note = note; $0.changed = now }
    }
    func notes(_ book: UUID) async throws -> [String] { try await shelf.marks.marks(for: book).map(\.note) }
    func play(_ book: UUID, to seconds: Double) async throws { try await shelf.places.save(Place(seconds: seconds, saved: clock.now), for: book) }
}

struct CloudRoundTests {
    let cloud = MemoryCloud(), clock = TestClock(midday)

    /// A phone and a Mac, both on, each with the same book.
    private func pair(length: Double = 36_000) async throws -> (mac: TestDevice, phone: TestDevice, onMac: UUID, onPhone: UUID) {
        let mac = try TestDevice("mac", cloud, clock), phone = try TestDevice("phone", cloud, clock)
        let one = await mac.add(length: length), two = await phone.add()
        await mac.sync.turnOn(CloudChoice())
        await phone.sync.turnOn(CloudChoice())
        return (mac, phone, one, two)
    }
    private func rounds(_ devices: TestDevice..., times: Int = 2) async { for _ in 0..<times { for device in devices { await device.round() } } }

    @Test func aMarkMadeOnOneIsOnTheOther() async throws {
        let (mac, phone, onMac, onPhone) = try await pair()
        _ = try await mac.mark("A note", in: onMac)
        #expect(await mac.round().state == .waiting, "nobody else yet")
        guard case .inStep = await phone.round().state else { Issue.record("not in step"); return }
        #expect(try await phone.notes(onPhone) == ["A note"])
    }

    @Test func aNoteTrimAndBinGoAcross() async throws {
        let (mac, phone, onMac, onPhone) = try await pair(), id = try await mac.mark("One", in: onMac)
        await rounds(mac, phone)
        clock.go(60)
        try await phone.write("Two", on: id, in: onPhone)
        let now = clock.now
        try await mac.shelf.marks.update(id, in: onMac, byListener: false) { $0.start = 40; $0.trimmed = true; $0.changed = now }
        await rounds(phone, mac)
        for (device, book) in [(mac, onMac), (phone, onPhone)] {
            let mark = try #require(try await device.shelf.marks.marks(for: book).first)
            #expect(mark.note == "Two" && mark.start == 40 && mark.trimmed == true)
        }
        clock.go(60)
        try await phone.shelf.marks.bin(id, in: onPhone, at: clock.now)
        await rounds(phone, mac)
        #expect(try await mac.shelf.marks.binned(for: onMac).count == 1)
        // Emptied there, it goes here.
        _ = try await phone.shelf.marks.emptyBin(olderThan: 0, now: clock.now.addingTimeInterval(1))
        await rounds(phone, mac)
        #expect(try await mac.shelf.marks.all(for: onMac).marks.isEmpty)
        #expect(await cloud.all.marks.map(\.note) == [""], "and no word of it is left in iCloud")
    }

    @Test func aMarkForABookNotHereWaitsAndComesWithIt() async throws {
        let mac = try TestDevice("mac", cloud, clock), phone = try TestDevice("phone", cloud, clock), onMac = await mac.add()
        _ = try await mac.mark("Waits", in: onMac)
        await mac.sync.turnOn(CloudChoice())
        await phone.sync.turnOn(CloudChoice())
        await rounds(mac, phone)
        phone.restart()
        let onPhone = await phone.add()
        await phone.round()
        #expect(try await phone.notes(onPhone) == ["Waits"])
    }

    @Test func aPlaceIsOfferedAndABookNeverBegunTakesIt() async throws {
        let (mac, phone, onMac, onPhone) = try await pair()
        try await mac.play(onMac, to: 3_000)
        await rounds(mac, phone)
        #expect(await phone.shelf.places.place(for: onPhone).seconds == 3_000)
        #expect(await phone.shelf.places.place(for: onPhone).saved == midday, "it keeps the time the listener was there")
        clock.go(600)
        try await mac.play(onMac, to: 3_600)
        await mac.round()
        let offer = await phone.round(open: onPhone).offer
        #expect(offer?.seconds == 3_600 && offer?.device == "mac")
        await phone.sync.answered(onPhone, offer!, stay: true)
        #expect(await phone.round(open: onPhone).offer == nil)
    }

    /// Play pressed on the lock screen, with no round before it.
    @Test func playingFirstDoesNotHideTheOffer() async throws {
        let (mac, phone, onMac, onPhone) = try await pair()
        try await phone.play(onPhone, to: 1_000)
        await rounds(phone, mac, phone)
        clock.go(3_600)
        try await mac.play(onMac, to: 5_000)
        await mac.round()
        clock.go(3_600)
        phone.restart()
        try await phone.play(onPhone, to: 1_300)
        #expect(await phone.round(open: onPhone).offer?.seconds == 5_000)
    }

    /// Turned on with both at a place of their own, and Play pressed with the question on the screen.
    @Test func aQuestionNotAnsweredStaysWhilePlaying() async throws {
        let (mac, phone, onMac, onPhone) = try await pair()
        try await mac.play(onMac, to: 3_600)
        clock.go(10_000)
        try await phone.play(onPhone, to: 18_000)
        await phone.round()
        clock.go(80_000)
        #expect(await mac.round(open: onMac).offer?.seconds == 18_000)
        for minute in 1...5 {
            clock.go(60)
            try await mac.play(onMac, to: 3_600 + Double(minute) * 60)
            #expect(await mac.round(open: onMac).offer?.seconds == 18_000, "after \(minute) min")
        }
        mac.restart()
        clock.go(60)
        try await mac.play(onMac, to: 4_000)
        #expect(await mac.round(open: onMac).offer?.seconds == 18_000)
        try await mac.play(onMac, to: 18_100)
        #expect(await mac.round(open: onMac).offer == nil, "played past it")
    }

    /// Never begun here, and opened while the round was still under way.
    @Test func aBookOpenedDuringTheFirstRoundIsStillAskedAbout() async throws {
        let (mac, phone, onMac, onPhone) = try await pair()
        try await phone.play(onPhone, to: 18_000)
        await phone.round()
        clock.go(3_600)
        await mac.shelf.set { $0.isOpen = [onMac] }
        await mac.round()
        clock.go(120)
        try await mac.play(onMac, to: 120)
        #expect(await mac.round(open: onMac).offer?.seconds == 18_000)
    }

    /// Begun from the other's place, and then taken back by the listener: that is no question.
    @Test func goingBackInABookBegunFromTheOtherIsNotAskedAbout() async throws {
        let (mac, phone, onMac, onPhone) = try await pair()
        try await mac.play(onMac, to: 3_000)
        await rounds(mac, phone, times: 1)
        clock.go(30)
        try await phone.play(onPhone, to: 100)
        #expect(await phone.round(open: onPhone).offer == nil)
    }

    @Test func anOldFinishedDoesNotFinishABookHeardAgain() async throws {
        let (mac, phone, onMac, onPhone) = try await pair(), first = clock.now
        await phone.shelf.set { $0.finish(onPhone, true, at: first) }
        clock.go(86_400)
        try await mac.play(onMac, to: 9_000)
        await rounds(phone, mac)
        #expect(await mac.shelf.library[onMac]?.finished != true)
        // Finished there after it was heard here, it is.
        clock.go(60)
        let last = clock.now
        await phone.shelf.set { $0.finish(onPhone, false, at: last); $0.finish(onPhone, true, at: last.addingTimeInterval(1)) }
        clock.go(60)
        await rounds(phone, mac)
        #expect(await mac.shelf.library[onMac]?.finished == true)
    }

    @Test func aSecondOfTheSameAppIsNotTheOther() async throws {
        let (mac, _, _, _) = try await pair()
        await mac.round()
        let second = try TestDevice("mac2", cloud, clock, app: "mac")
        _ = await second.add()
        await second.sync.turnOn(CloudChoice())
        #expect(await second.round().state == .waiting)
        #expect(await second.sync.others.isEmpty)
    }

    @Test func aNoteClearedHereAndChangedThereIsTheOneThere() async throws {
        let (mac, phone, onMac, onPhone) = try await pair(), id = try await mac.mark("One", in: onMac)
        await rounds(mac, phone)
        clock.go(60)
        try await phone.write("", on: id, in: onPhone)
        try await mac.write("Two", on: id, in: onMac)
        await rounds(phone, mac)
        #expect(try await mac.notes(onMac) == ["Two"])
        #expect(try await phone.notes(onPhone) == ["Two"])
    }

    @Test func aPlaceIsSaidAtOnce() async throws {
        let (mac, phone, onMac, _) = try await pair()
        await rounds(mac, phone)
        try await mac.play(onMac, to: 700)
        await mac.sync.say(onMac)
        #expect(await cloud.all.books.first { $0.device == "mac" }?.seconds == 700)
        let saves = await cloud.saves
        await mac.round()
        #expect(await cloud.saves == saves, "and not said twice")
    }

    @Test func finishedAndNotFinishedGoAcross() async throws {
        let (mac, phone, onMac, onPhone) = try await pair()
        let first = clock.now
        await mac.shelf.set { $0.finish(onMac, true, at: first) }
        await rounds(mac, phone)
        #expect(await phone.shelf.library[onPhone]?.finished == true)
        clock.go(60)
        let second = clock.now
        await phone.shelf.set { $0.finish(onPhone, false, at: second) }
        await rounds(phone, mac)
        #expect(await mac.shelf.library[onMac]?.finished == false)
    }

    @Test func theSampleIsNeverSent() async throws {
        let mac = try TestDevice("mac", cloud, clock), book = await mac.add("Walden")
        await mac.shelf.set { $0.library[book]?.sample = true }
        _ = try await mac.mark("In the sample", in: book)
        await mac.sync.turnOn(CloudChoice())
        await mac.round()
        #expect(await cloud.all.books.isEmpty)
        #expect(await cloud.all.marks.isEmpty)
    }

    @Test func aMarksFileThatCannotBeReadIsLeftAlone() async throws {
        let (mac, phone, onMac, onPhone) = try await pair(), other = await mac.add("Persuasion", length: 20_000), otherPhone = await phone.add("Persuasion", length: 20_000)
        _ = try await mac.mark("First", in: onMac)
        _ = try await mac.mark("Second", in: other)
        await phone.shelf.set { $0.cannotRead = [onPhone] }
        await rounds(mac, phone)
        #expect(try await phone.notes(onPhone).isEmpty)
        #expect(try await phone.notes(otherPhone) == ["Second"])
        await phone.shelf.set { $0.cannotRead = [] }
        await phone.round()
        #expect(try await phone.notes(onPhone) == ["First"])
    }

    /// A drive that is away is not a library that was emptied.
    @Test func aLibraryThatCannotBeReadRemovesNothing() async throws {
        let (mac, _, _, _) = try await pair()
        await mac.round()
        await mac.shelf.set { $0.isAway = true }
        await mac.round()
        #expect(await cloud.all.books.allSatisfy { $0.removed == nil })
    }

    @Test func aBookThatLeftIsSaidToHaveLeft() async throws {
        let (mac, phone, onMac, onPhone) = try await pair()
        try await mac.play(onMac, to: 3_000)
        await mac.round()
        await mac.shelf.set { $0.library[onMac] = nil }
        await mac.round()
        #expect(await cloud.all.books.map(\.removed) == [clock.now])
        await phone.round()
        #expect(await phone.shelf.places.place(for: onPhone).seconds == 0, "its place is no place to go to")
    }

    @Test func aRoundWithNoNewsReadsNoMarks() async throws {
        let mac = try TestDevice("mac", cloud, clock)
        for number in 0..<500 {
            let book = await mac.add("Book \(number)", length: 9_000 + Double(number * 20))
            _ = try await mac.mark("x", in: book)
        }
        await mac.sync.turnOn(CloudChoice())
        await mac.round()
        let read = await mac.shelf.marksRead, places = await mac.shelf.placesRead, saves = await cloud.saves
        #expect(read == 500 && saves == 1_000)
        await mac.round()
        #expect(await mac.shelf.marksRead == read)
        #expect(await mac.shelf.placesRead == places)
        #expect(await cloud.saves == saves)
    }

    @Test func removedOnOneTurnsTheOtherOff() async throws {
        let (mac, phone, onMac, onPhone) = try await pair()
        _ = try await mac.mark("Stays", in: onMac)
        await rounds(mac, phone)
        try await mac.sync.removeFromCloud()
        #expect(await phone.round().state == .removed)
        #expect(await mac.round().state == .removed)
        #expect(await cloud.isMade == false)
        #expect(try await phone.notes(onPhone) == ["Stays"])
        #expect(try await mac.notes(onMac) == ["Stays"])
        phone.restart()
        #expect(await phone.round().state == .removed, "still, after a new start")
    }

    /// The other device was asleep while it was removed and turned on again: it does not pour everything back.
    @Test func removedAndMadeAgainIsStillRemoved() async throws {
        let (mac, phone, onMac, _) = try await pair()
        _ = try await mac.mark("x", in: onMac)
        await rounds(mac, phone)
        try await mac.sync.removeFromCloud()
        await mac.sync.turnOn(CloudChoice())
        await mac.round()
        #expect(await phone.round().state == .removed)
        #expect(await cloud.all.books.map(\.device) == ["mac"])
        await phone.sync.turnOn(CloudChoice())
        guard case .inStep = await phone.round().state else { Issue.record("not in step"); return }
    }

    @Test func aResetIsBuiltAgainFromTheDevices() async throws {
        let (mac, phone, onMac, onPhone) = try await pair()
        _ = try await mac.mark("Kept", in: onMac)
        _ = try await phone.mark("Also", in: onPhone, at: 900)
        await rounds(mac, phone)
        await mac.store.set { $0.trouble = .reset }
        await rounds(mac, phone)
        #expect(await Set(cloud.all.marks.map(\.note)) == ["Kept", "Also"])
        #expect(await cloud.all.books.count == 2)
        guard case .inStep = await phone.round().state else { Issue.record("not in step"); return }
        #expect(try await phone.notes(onPhone) == ["Kept", "Also"])
    }

    @Test func anotherAccountTurnsItOffAndSendsNothing() async throws {
        let (mac, _, onMac, _) = try await pair()
        await mac.round()
        _ = try await mac.mark("Private", in: onMac)
        let saves = await cloud.saves
        await mac.store.set { $0.user = "two" }
        #expect(await mac.round().state == .otherAccount)
        await mac.sync.say(onMac)
        await mac.store.set { $0.user = "one" }
        #expect(await mac.round().state == .otherAccount)
        #expect(await cloud.saves == saves)
    }

    @Test func aFullICloudKeepsWhatWaits() async throws {
        let (mac, phone, onMac, onPhone) = try await pair()
        await rounds(mac, phone)
        await cloud.set { $0.limit = 2 }
        _ = try await mac.mark("Waits", in: onMac)
        #expect(await mac.round().state == .trouble(.full, last: midday))
        await cloud.set { $0.limit = 99 }
        await rounds(mac, phone)
        #expect(try await phone.notes(onPhone) == ["Waits"])
    }

    @Test func oneMarkICloudWillNotTakeHoldsUpNoOther() async throws {
        let (mac, phone, onMac, onPhone) = try await pair(), bad = try await mac.mark("Too much", in: onMac)
        clock.go(60)
        _ = try await mac.mark("Fine", in: onMac, at: 900)
        await cloud.set { $0.refuses = [bad] }
        await rounds(mac, phone)
        #expect(try await phone.notes(onPhone) == ["Fine"])
        let read = await mac.store.asked
        await mac.round()
        #expect(await mac.store.asked == read + 2, "only whose iCloud it is, and the news")
        await cloud.set { $0.refuses = [] }
        clock.go(5)
        try await mac.write("Shorter", on: bad, in: onMac)
        await rounds(mac, phone)
        #expect(try await phone.notes(onPhone).contains("Shorter"))
    }

    @Test func aRecordOutOfRangeChangesNothingHere() async throws {
        let (mac, phone, onMac, onPhone) = try await pair(), id = try await mac.mark("Good", in: onMac)
        await rounds(mac, phone)
        var bad = try #require(await cloud.all.marks.first)
        (bad.start, bad.note) = (.nan, "Bad")
        await cloud.put(bad)
        var book = try #require(await cloud.all.books.first { $0.device == "mac" })
        (book.seconds, book.saved) = (.infinity, midday.addingTimeInterval(60))
        await cloud.put(book)
        await phone.round()
        #expect(try await phone.notes(onPhone) == ["Good"])
        #expect(await phone.shelf.places.place(for: onPhone).seconds == 0)
        clock.go(60)
        try await phone.write("Better", on: id, in: onPhone)
        await phone.round()
        #expect(await cloud.all.marks.map(\.note) == ["Bad"], "and it is not written over")
    }

    @Test func aDamagedMemoryTakesTheOther() async throws {
        let (mac, phone, onMac, onPhone) = try await pair()
        _ = try await mac.mark("One", in: onMac)
        await rounds(mac, phone)
        try Data("not json".utf8).write(to: phone.folder.appending(path: "in-step-cloud.changes.json"))
        phone.restart()
        clock.go(60)
        _ = try await mac.mark("Two", in: onMac, at: 900)
        await rounds(mac, phone)
        #expect(try await phone.notes(onPhone) == ["One", "Two"])
    }

    @Test func withBothDamagedItIsOffAndMakesNothing() async throws {
        let (mac, phone, _, onPhone) = try await pair()
        await rounds(mac, phone)
        for name in ["in-step-cloud.whole.json", "in-step-cloud.whole.last.json"] { try Data("not json".utf8).write(to: phone.folder.appending(path: name)) }
        phone.restart()
        await cloud.remove()
        #expect(await phone.round().state == .damaged)
        #expect(await cloud.isMade == false)
        #expect(await phone.shelf.library[onPhone] != nil)
        phone.restart()
        #expect(await phone.round().state == .damaged)
    }

    @Test func marksOffSendsOnlyPlaces() async throws {
        let mac = try TestDevice("mac", cloud, clock), book = await mac.add()
        _ = try await mac.mark("Mine alone", in: book)
        try await mac.play(book, to: 500)
        await mac.sync.turnOn(CloudChoice(places: true, marks: false))
        await mac.round()
        #expect(await cloud.all.marks.isEmpty)
        #expect(await cloud.all.books.map(\.seconds) == [500])
    }

    @Test func placesOffSaysNoPlace() async throws {
        let mac = try TestDevice("mac", cloud, clock), book = await mac.add()
        _ = try await mac.mark("A mark", in: book)
        try await mac.play(book, to: 500)
        await mac.sync.turnOn(CloudChoice(places: false, marks: true))
        await mac.round()
        await mac.sync.say(book)
        #expect(await cloud.all.marks.count == 1)
        #expect(await cloud.all.books.map(\.seconds) == [0])
    }

    @Test func whatChangedWhileItWasOffGoesLater() async throws {
        let (mac, phone, onMac, onPhone) = try await pair(), id = try await mac.mark("One", in: onMac)
        await rounds(mac, phone)
        await phone.sync.turnOff()
        #expect(await phone.round().state == .off)
        clock.go(60)
        try await phone.write("Two", on: id, in: onPhone)
        await phone.sync.turnOn(CloudChoice())
        await rounds(phone, mac)
        #expect(try await mac.notes(onMac) == ["Two"], "and not both, one under the other")
    }

    /// The phone forgets the book, as the app does: it was removed first, and its marks go.
    private func forget(_ book: UUID, on device: TestDevice) async throws {
        let all = try await device.shelf.marks.all(for: book).marks.map(\.id)
        await device.shelf.set { $0.library[book] = nil }
        await device.sync.forget(all)
        try await device.shelf.marks.forget(book)
    }

    @Test func forgettingABookLeavesItsMarksOnTheOtherDevice() async throws {
        let (mac, phone, onMac, onPhone) = try await pair()
        _ = try await mac.mark("From the Mac", in: onMac)
        _ = try await phone.mark("From the phone", in: onPhone, at: 900)
        await rounds(mac, phone)
        try await forget(onPhone, on: phone)
        for _ in 0..<3 { clock.go(86_400); await rounds(phone, mac) }
        #expect(try await mac.notes(onMac).sorted() == ["From the Mac", "From the phone"])
        #expect(try await phone.shelf.marks.all(for: onPhone).marks.isEmpty)
        // A change there does not bring one back here, and its words are not kept waiting on the phone.
        let id = try #require(try await mac.shelf.marks.marks(for: onMac).first?.id)
        try await mac.write("Changed", on: id, in: onMac)
        await rounds(mac, phone)
        #expect(await phone.round().waiting == 0)
        #expect(try await mac.notes(onMac).contains("Changed"))
    }

    @Test func forgettingWhileItIsOffTakesNothingFromTheOtherLater() async throws {
        let (mac, phone, onMac, onPhone) = try await pair()
        _ = try await mac.mark("Stays", in: onMac)
        await rounds(mac, phone)
        await phone.sync.turnOff()
        try await forget(onPhone, on: phone)
        clock.go(7 * 86_400)
        await phone.sync.turnOn(CloudChoice())
        await rounds(phone, mac)
        #expect(try await mac.notes(onMac) == ["Stays"])
    }

    @Test func aForgottenBookAddedAgainHasTheMarksThatAreInICloud() async throws {
        let (mac, phone, onMac, onPhone) = try await pair()
        _ = try await mac.mark("From the Mac", in: onMac)
        _ = try await phone.mark("From the phone", in: onPhone, at: 900)
        await rounds(mac, phone)
        try await forget(onPhone, on: phone)
        await rounds(phone, mac)
        phone.restart()
        clock.go(86_400)
        let again = await phone.add(), now = clock.now
        await phone.shelf.set { $0.library[again]?.added = now }
        await rounds(phone, mac)
        #expect(try await phone.notes(again).sorted() == ["From the Mac", "From the phone"])
        #expect(try await mac.notes(onMac).count == 2)
        let saves = await cloud.saves
        await rounds(phone, mac)
        #expect(await cloud.saves == saves, "and then it is quiet")
    }

    @Test func forgottenMarksStayAwayAfterICloudIsEmptiedAndTurnedOnAgain() async throws {
        let (mac, phone, onMac, onPhone) = try await pair()
        _ = try await mac.mark("Forgotten", in: onMac)
        await rounds(mac, phone)
        let other = await phone.add("Another book", length: 9_000)
        try await forget(onPhone, on: phone)
        try await mac.sync.removeFromCloud()
        await phone.round()
        clock.go(3 * 86_400)
        await phone.sync.turnOn(CloudChoice())
        await phone.round()
        clock.go(3 * 86_400)
        await mac.sync.turnOn(CloudChoice())
        await rounds(mac, phone)
        #expect(await phone.round().waiting == 0)
        #expect(try await phone.notes(other).isEmpty)
        #expect(try await mac.notes(onMac) == ["Forgotten"])
    }

    @Test func aMarkThatCouldNotBeDeletedGoesOutOnceItsBookIsAddedAgain() async throws {
        let (mac, phone, onMac, onPhone) = try await pair()
        await rounds(mac, phone)
        // Never sent, and its file could not be deleted.
        let id = try await phone.mark("Still here", in: onPhone)
        await phone.shelf.set { $0.library[onPhone] = nil }
        await phone.sync.forget([id])
        clock.go(60)
        _ = await phone.add(id: onPhone)
        let now = clock.now
        await phone.shelf.set { $0.library[onPhone]?.added = now }
        await rounds(phone, mac)
        #expect(try await mac.notes(onMac) == ["Still here"])
    }

    @Test func onlyMarksThatAreInICloudAreSaidToStayThere() async throws {
        let (mac, phone, _, onPhone) = try await pair()
        await rounds(mac, phone)
        let sent = try await phone.mark("Sent", in: onPhone)
        await phone.round()
        let not = try await phone.mark("Not yet", in: onPhone, at: 900)
        #expect(await phone.sync.inCloud([sent, not]) == 1)
        await phone.sync.turnOn(CloudChoice(places: true, marks: false))
        #expect(await phone.sync.inCloud([sent, not]) == 0, "they would not come back")
        await phone.sync.turnOn(CloudChoice())
        try await phone.sync.removeFromCloud()
        #expect(await phone.sync.inCloud([sent, not]) == 0)
    }

    @Test func aSecondCopyThatWasThereAllAlongDoesNotTakeForgottenMarks() async throws {
        let (mac, phone, onMac, onPhone) = try await pair()
        _ = try await mac.mark("Forgotten", in: onMac)
        await rounds(mac, phone)
        try await forget(onPhone, on: phone)
        let other = await phone.add(), before = clock.now.addingTimeInterval(-86_400)
        await phone.shelf.set { $0.library[other]?.added = before }
        await rounds(phone, mac)
        #expect(try await phone.notes(other).isEmpty)
    }

    @Test func aMarkRefusedOnceIsTriedAgainADayLater() async throws {
        let (mac, phone, onMac, onPhone) = try await pair()
        await rounds(mac, phone)
        let id = try await mac.mark("Refused once", in: onMac)
        await cloud.set { $0.refuses = [id] }
        #expect(await mac.round().refused == 1)
        await cloud.set { $0.refuses = [] }
        await rounds(mac, phone)
        #expect(try await phone.notes(onPhone).isEmpty, "not at every round")
        clock.go(86_401)
        await rounds(mac, phone)
        #expect(try await phone.notes(onPhone) == ["Refused once"])
    }

    @Test func playingAMarkThatIsBinnedElsewhereLeavesItInTheBin() async throws {
        let (mac, phone, onMac, onPhone) = try await pair(), id = try await mac.mark("Binned", in: onMac)
        await rounds(mac, phone)
        try await mac.shelf.marks.bin(id, in: onMac, at: clock.now)
        await mac.round()
        clock.go(300)
        try await phone.shelf.marks.looked(at: id, in: onPhone)
        await rounds(phone, mac)
        #expect(try await mac.shelf.marks.binned(for: onMac).count == 1)
        #expect(try await phone.notes(onPhone).isEmpty)
    }

    @Test func aSwitchThatIsChangedDoesNotSayTheOtherAppIsOff() async throws {
        let (mac, phone, _, _) = try await pair()
        await rounds(mac, phone)
        await phone.sync.turnOn(CloudChoice(places: true, marks: false))
        guard case .inStep = await phone.sync.state else { Issue.record("said \(await phone.sync.state)"); return }
    }

    @Test func joinedPartsSendTheirNewTimes() async throws {
        let (mac, phone, onMac, onPhone) = try await pair(), id = try await mac.mark("Here", in: onMac)
        await rounds(mac, phone)
        // On the Mac the book is now the second part of a longer one.
        await mac.shelf.set { $0.library[onMac]?.files.insert(BookFile(name: "0.m4b", duration: 5_000, fingerprint: ""), at: 0) }
        try await mac.shelf.marks.update(id, in: onMac, byListener: false) { $0.start += 5_000; $0.end += 5_000; $0.pressed += 5_000 }
        clock.go(60)
        try await phone.write("There", on: id, in: onPhone)
        await rounds(phone, mac)
        let sent = try #require(await cloud.all.marks.first)
        #expect(sent.homeLength == 41_000 && sent.start == 5_070 && sent.note == "There")
        #expect(try await phone.shelf.marks.marks(for: onPhone).map(\.start) == [70], "the phone keeps its own times")
        #expect(try await mac.notes(onMac) == ["There"])
        let saves = await cloud.saves
        await rounds(phone, mac)
        #expect(await cloud.saves == saves)
    }

    @Test func aLostAnswerDoesNotDoubleANote() async throws {
        let (mac, phone, onMac, _) = try await pair(), id = try await mac.mark("One", in: onMac)
        await rounds(mac, phone)
        clock.go(60)
        try await mac.write("Two", on: id, in: onMac)
        await mac.store.set { $0.losesNextAnswer = true }
        #expect(await mac.round().state == .trouble(.away, last: midday))
        mac.restart()
        clock.go(60)
        try await mac.write("Three", on: id, in: onMac)
        await mac.round()
        #expect(await cloud.all.marks.map(\.note) == ["Three"])
    }

    @Test func bothSavingAtOnceKeepsBoth() async throws {
        let (mac, phone, onMac, onPhone) = try await pair(), id = try await mac.mark("One", in: onMac)
        await rounds(mac, phone)
        clock.go(60)
        try await mac.write("Mac", on: id, in: onMac)
        clock.go(60)
        try await phone.write("Phone", on: id, in: onPhone)
        // The phone is first, after the Mac read the news and before it saved.
        await mac.store.set { $0.beforeSaving = { await phone.round() } }
        await mac.round()
        await phone.round()
        #expect(try await mac.notes(onMac) == ["Mac\n\nPhone"])
        #expect(try await phone.notes(onPhone) == ["Mac\n\nPhone"])
        #expect(await cloud.all.marks.map(\.note) == ["Mac\n\nPhone"])
    }

    @Test func aNoteWrittenDuringARoundStays() async throws {
        let (mac, phone, onMac, onPhone) = try await pair(), id = try await mac.mark("One", in: onMac)
        await rounds(mac, phone)
        clock.go(60)
        try await mac.write("Mac", on: id, in: onMac)
        await mac.round()
        clock.go(60)
        await phone.shelf.set { $0.beforeReceiving = { try? await phone.write("Phone", on: id, in: onPhone) } }
        await rounds(phone, mac)
        #expect(try await phone.notes(onPhone) == ["Mac\n\nPhone"])
        #expect(try await mac.notes(onMac) == ["Mac\n\nPhone"])
    }

    @Test func aTimeFarAheadIsLookedAtAgainWhenItComes() async throws {
        let (mac, phone, _, onPhone) = try await pair()
        await rounds(mac, phone)
        let home = CloudBook.name(device: "mac", book: await mac.shelf.library.keys.first!)
        await cloud.put(cloudMark("Early", home: home, changed: midday.addingTimeInterval(5 * 86_400)))
        await phone.round()
        #expect(try await phone.notes(onPhone).isEmpty)
        clock.go(4.5 * 86_400)
        await phone.round()
        #expect(try await phone.notes(onPhone) == ["Early"])
    }

    @Test func askedToWaitItWaits() async throws {
        let (mac, _, _, _) = try await pair()
        await mac.store.set { $0.trouble = .wait(100) }
        await mac.round()
        let asked = await mac.store.asked
        await mac.round()
        #expect(await mac.store.asked == asked)
        await mac.store.set { $0.trouble = nil }
        clock.go(101)
        #expect(await mac.round().state == .waiting)
    }

    @Test func theBinWaitsUntilICloudWasReadToday() async throws {
        let (mac, _, _, _) = try await pair()
        #expect(await mac.sync.readToday == false)
        await mac.round()
        #expect(await mac.sync.readToday)
        clock.go(26 * 3_600)
        #expect(await mac.sync.readToday == false)
        await mac.sync.turnOff()
        #expect(await mac.sync.readToday, "off, it is as it always was")
    }

    @Test func aDevicesNameIsMadeOnce() {
        let kept = TestKept()
        let first = CloudDevice.id(read: { kept.value }, write: { kept.value = $0; return true })
        #expect(first != nil && CloudDevice.id(read: { kept.value }, write: { _ in false }) == first)
        #expect(CloudDevice.id(read: { nil }, write: { _ in false }) == nil)
    }

    @Test func turnedOffHalfWayItStops() async throws {
        let (mac, _, onMac, _) = try await pair()
        _ = try await mac.mark("x", in: onMac)
        async let one = mac.round()
        await mac.sync.turnOff()
        _ = await one
        #expect(await mac.sync.round(open: nil).state == .off)
    }
}

private final class TestKept: @unchecked Sendable { var value: String? }
