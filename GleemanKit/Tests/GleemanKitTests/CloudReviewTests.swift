import Foundation
import Testing
@testable import GleemanKit

/// What the review of the rounds found.
struct CloudReviewTests {
    let cloud = MemoryCloud(), clock = TestClock(midday)
    private func rounds(_ devices: TestDevice..., times: Int = 3) async { for _ in 0..<times { for device in devices { await device.round() } } }

    /// The app's own join: the whole keeps the first part's id, and the other parts' marks are moved into it.
    private func join(_ device: TestDevice, _ one: UUID, _ two: UUID, lengthOfOne: Double, lengthOfTwo: Double) async throws {
        await device.shelf.set { $0.library[one]?.files.append(BookFile(name: "b.m4b", duration: lengthOfTwo, fingerprint: "")); $0.library[two] = nil }
        try await device.shelf.marks.transfer(from: two) { Joining.moved($0, into: one, by: lengthOfOne) }
    }

    @Test func aMarkInTheSecondPartStillGoesOutAfterAJoin() async throws {
        let mac = try TestDevice("mac", cloud, clock), phone = try TestDevice("phone", cloud, clock)
        let one = await mac.add("Emma CD1", length: 5_000), two = await mac.add("Emma CD2", length: 6_000)
        _ = await phone.add("Emma CD1", length: 5_000); _ = await phone.add("Emma CD2", length: 6_000)
        for device in [mac, phone] { await device.sync.turnOn(CloudChoice()) }
        let id = try await mac.mark("Here", in: two, at: 100)
        await rounds(mac, phone)
        try await join(mac, one, two, lengthOfOne: 5_000, lengthOfTwo: 6_000)
        await rounds(mac, phone)
        clock.go(60)
        try await mac.write("Here, and more", on: id, in: one)
        await rounds(mac, phone)
        let sent = try #require(await cloud.all.marks.first { $0.id == id })
        #expect(sent.note == "Here, and more", "the note written after the join never leaves the Mac")
        #expect(sent.home == CloudBook.name(device: "mac", book: one) && sent.start == 5_070, "new times, home and length are to be saved together: \(sent.home) \(sent.start) \(sent.homeLength)")
    }

    @Test func joinedOnBothTheyAreInStepAgain() async throws {
        let mac = try TestDevice("mac", cloud, clock), phone = try TestDevice("phone", cloud, clock)
        let one = await mac.add("Emma CD1", length: 5_000), two = await mac.add("Emma CD2", length: 6_000)
        let pOne = await phone.add("Emma CD1", length: 5_000), pTwo = await phone.add("Emma CD2", length: 6_000)
        for device in [mac, phone] { await device.sync.turnOn(CloudChoice()) }
        let a = try await mac.mark("A", in: one, at: 100), b = try await mac.mark("B", in: two, at: 200)
        let c = try await phone.mark("C", in: pOne, at: 300), d = try await phone.mark("D", in: pTwo, at: 400)
        await rounds(mac, phone)
        let before = try await (mac.notes(one).count, phone.notes(pTwo).count)
        #expect(before.0 == 2 && before.1 == 2)
        try await join(mac, one, two, lengthOfOne: 5_000, lengthOfTwo: 6_000)
        await rounds(mac, phone)
        try await join(phone, pOne, pTwo, lengthOfOne: 5_000, lengthOfTwo: 6_000)
        await rounds(mac, phone)
        let after = try await (mac.notes(one).count, phone.notes(pOne).count)
        #expect(after.0 == 4 && after.1 == 4, "nothing lost by joining: \(after)")
        clock.go(60)
        for (id, name) in [(a, "A"), (b, "B"), (c, "C"), (d, "D")] { try await mac.write(name + " from the Mac", on: id, in: one) }
        await rounds(mac, phone)
        let onPhone = try await phone.notes(pOne).sorted()
        #expect(onPhone == ["A from the Mac", "B from the Mac", "C from the Mac", "D from the Mac"], "on the phone: \(onPhone)")
        clock.go(60)
        for (id, name) in [(a, "A"), (b, "B"), (c, "C"), (d, "D")] { try await phone.write(name + " from the phone", on: id, in: pOne) }
        await rounds(phone, mac)
        let onMac = try await mac.notes(one).sorted()
        #expect(onMac == ["A from the phone", "B from the phone", "C from the phone", "D from the phone"], "on the Mac: \(onMac)")
        let starts = try await (mac.shelf.marks.marks(for: one).map(\.start), phone.shelf.marks.marks(for: pOne).map(\.start))
        #expect(starts.0 == starts.1, "times \(starts)")
    }

    @Test func forgottenWhileARoundIsSavingStillGoesFromICloud() async throws {
        let mac = try TestDevice("mac", cloud, clock), phone = try TestDevice("phone", cloud, clock)
        let onMac = await mac.add(), onPhone = await phone.add()
        for device in [mac, phone] { await device.sync.turnOn(CloudChoice()) }
        let id = try await phone.mark("Private", in: onPhone)
        await rounds(phone, mac)
        clock.go(60)
        try await phone.write("Private, and more", on: id, in: onPhone)
        // Forget this book is pressed while the round is saving.
        await phone.store.set { $0.beforeSaving = { await phone.sync.forget([id]) } }
        await phone.round()
        try await phone.shelf.marks.forget(onPhone)
        await phone.shelf.set { $0.library[onPhone] = nil }
        await rounds(phone, mac)
        #expect(await cloud.all.marks.map(\.note) == [""], "its words are still in iCloud")
        #expect(try await mac.notes(onMac).isEmpty, "and it is still on the Mac")
    }

    @Test func forgottenAfterALostAnswerStillGoesFromICloud() async throws {
        let mac = try TestDevice("mac", cloud, clock), phone = try TestDevice("phone", cloud, clock)
        let onMac = await mac.add(), onPhone = await phone.add()
        for device in [mac, phone] { await device.sync.turnOn(CloudChoice()) }
        await rounds(phone, mac)
        let id = try await phone.mark("Private", in: onPhone)
        await phone.store.set { $0.losesNextAnswer = true }
        await phone.round()
        #expect(await cloud.all.marks.map(\.note) == ["Private"], "it did get there")
        await phone.sync.forget([id])
        try await phone.shelf.marks.forget(onPhone)
        await phone.shelf.set { $0.library[onPhone] = nil }
        await rounds(phone, mac)
        #expect(await cloud.all.marks.map(\.note) == [""], "its words are still in iCloud")
        #expect(try await mac.notes(onMac).isEmpty, "and it is on the Mac")
    }

    @Test func playAfterARestIsRememberedWhenTheAppIsEnded() async throws {
        let mac = try TestDevice("mac", cloud, clock), phone = try TestDevice("phone", cloud, clock)
        let onMac = await mac.add(), onPhone = await phone.add()
        for device in [mac, phone] { await device.sync.turnOn(CloudChoice()) }
        try await mac.play(onMac, to: 1_000); try await phone.play(onPhone, to: 1_000)
        await rounds(mac, phone)
        clock.go(600)
        try await phone.play(onPhone, to: 3_000)
        await phone.round()
        let offer = try #require(await mac.round(open: onMac).offer)
        await mac.sync.answered(onMac, offer, stay: true)
        clock.go(7_200)
        try await phone.play(onPhone, to: 5_000)
        await phone.round()
        await mac.sync.played(onMac, after: 7_200)
        mac.restart()
        #expect(await mac.round(open: onMac).offer != nil, "Stay here still holds after a rest of two hours")
    }

    @Test func aPlaceIsNotSaidIntoAPlaceMadeAgain() async throws {
        let mac = try TestDevice("mac", cloud, clock), phone = try TestDevice("phone", cloud, clock)
        _ = await mac.add(); let onPhone = await phone.add()
        for device in [mac, phone] { await device.sync.turnOn(CloudChoice()) }
        try await phone.play(onPhone, to: 100)
        for _ in 0..<2 { await mac.round(); await phone.round() }
        try await mac.sync.removeFromCloud()
        await mac.sync.turnOn(CloudChoice())
        await mac.round()
        clock.go(600)
        try await phone.play(onPhone, to: 700)
        await phone.sync.say(onPhone)
        let there = await cloud.all.books.filter { $0.device == "phone" }
        #expect(there.isEmpty, "the phone wrote \(there.count) book into what was made again, before it was turned on there")
        #expect(await phone.round().state == .removed)
    }

    @Test func afterAJoinAQuietRoundReadsNoMarks() async throws {
        let mac = try TestDevice("mac", cloud, clock), phone = try TestDevice("phone", cloud, clock)
        let one = await mac.add("Emma CD1", length: 5_000), two = await mac.add("Emma CD2", length: 6_000)
        let pOne = await phone.add("Emma CD1", length: 5_000); _ = await phone.add("Emma CD2", length: 6_000)
        for device in [mac, phone] { await device.sync.turnOn(CloudChoice()) }
        let id = try await mac.mark("A", in: one, at: 100)
        for _ in 0..<3 { await mac.round(); await phone.round() }
        await mac.shelf.set { $0.library[one]?.files.append(BookFile(name: "b.m4b", duration: 6_000, fingerprint: "")); $0.library[two] = nil }
        try await mac.shelf.marks.transfer(from: two) { Joining.moved($0, into: one, by: 5_000) }
        clock.go(60)
        try await mac.write("A, more", on: id, in: one)
        for _ in 0..<3 { await mac.round(); await phone.round() }
        let read = await phone.shelf.marksRead, saves = await cloud.saves
        for _ in 0..<5 { await mac.round(); await phone.round() }
        let after = await phone.shelf.marksRead
        #expect(await cloud.saves == saves, "still talking")
        #expect(after == read, "the phone read marks \(after - read) times in 5 quiet rounds")
        let has = try await phone.notes(pOne)
        // Only the Mac joined them, so the two no longer run together. The phone keeps its mark as it is.
        #expect(has == ["A"])
    }

    /// Joined on the Mac while a note was being written on the phone: the note belongs to the mark, wherever it is now.
    @Test func aNoteFromBeforeTheJoinIsStillTaken() async throws {
        let mac = try TestDevice("mac", cloud, clock), phone = try TestDevice("phone", cloud, clock)
        let one = await mac.add("Emma CD1", length: 5_000), two = await mac.add("Emma CD2", length: 6_000)
        _ = await phone.add("Emma CD1", length: 5_000); let pTwo = await phone.add("Emma CD2", length: 6_000)
        for device in [mac, phone] { await device.sync.turnOn(CloudChoice()) }
        let id = try await mac.mark("Here", in: two, at: 100)
        await rounds(mac, phone)
        clock.go(60)
        try await phone.write("From the phone", on: id, in: pTwo)
        await phone.round()
        try await join(mac, one, two, lengthOfOne: 5_000, lengthOfTwo: 6_000)
        await rounds(mac, phone)
        let mark = try #require(try await mac.shelf.marks.marks(for: one).first)
        #expect(mark.note == "From the phone" && mark.start == 5_070)
        let saves = await cloud.saves
        await rounds(mac, phone)
        #expect(await cloud.saves == saves)
    }

    /// And taken apart again, into books of their own.
    @Test func splitOnBothTheyAreInStepAgain() async throws {
        let mac = try TestDevice("mac", cloud, clock), phone = try TestDevice("phone", cloud, clock)
        let whole = await mac.add("Emma", length: 11_000), pWhole = await phone.add("Emma", length: 11_000)
        for device in [mac, phone] { await device.sync.turnOn(CloudChoice()) }
        let id = try await mac.mark("Here", in: whole, at: 7_000)
        await rounds(mac, phone)
        var parts: [UUID] = []
        for (device, book) in [(mac, whole), (phone, pWhole)] {
            _ = await device.add("Emma CD1", length: 5_000)
            let two = await device.add("Emma CD2", length: 6_000)
            await device.shelf.set { $0.library[book] = nil }
            try await device.shelf.marks.transfer(from: book) { var mark = $0; mark.book = two; mark.start -= 5_000; mark.end -= 5_000; mark.pressed -= 5_000; return mark }
            parts.append(two)
            await rounds(mac, phone)
        }
        clock.go(60)
        try await phone.write("There", on: id, in: parts[1])
        await rounds(phone, mac)
        #expect(try await mac.notes(parts[0]) == ["There"])
        #expect(try await mac.shelf.marks.marks(for: parts[0]).map(\.start) == [1_970])
    }

    @Test func aMarkForgottenBeforeItWasEverSentStaysHere() async throws {
        let phone = try TestDevice("phone", cloud, clock), book = await phone.add()
        await phone.sync.turnOn(CloudChoice())
        await phone.round()
        let id = try await phone.mark("Private", in: book)
        await phone.sync.forget([id])
        await phone.round()
        #expect(await cloud.all.marks.isEmpty)
    }

    /// A later version can change what the records mean. This one then leaves them alone.
    @Test func whatALaterVersionMadeIsLeftAlone() async throws {
        let mac = try TestDevice("mac", cloud, clock), phone = try TestDevice("phone", cloud, clock), onMac = await mac.add()
        _ = await phone.add()
        for device in [mac, phone] { await device.sync.turnOn(CloudChoice()) }
        await rounds(mac, phone)
        await cloud.set { $0.needs(2) }
        let saves = await cloud.saves
        _ = try await mac.mark("New", in: onMac)
        try await mac.play(onMac, to: 900)
        #expect(await mac.round().state == .trouble(.newer, last: midday))
        await mac.sync.say(onMac)
        mac.restart()
        #expect(await mac.round().state == .trouble(.newer, last: midday))
        let new = try TestDevice("new", cloud, clock)
        await new.sync.turnOn(CloudChoice())
        #expect(await new.round().state == .trouble(.newer, last: nil))
        #expect(await cloud.saves == saves)
        #expect(try await mac.notes(onMac) == ["New"])
    }

    @Test func whatIsThereOfAnotherAccountIsNotRemoved() async throws {
        let mac = try TestDevice("mac", cloud, clock)
        _ = await mac.add()
        await mac.sync.turnOn(CloudChoice())
        await mac.round()
        await mac.store.set { $0.user = "two" }
        await #expect(throws: CloudTrouble.otherAccount) { try await mac.sync.removeFromCloud() }
        #expect(await cloud.isMade)
        await mac.round()
        await #expect(throws: CloudTrouble.otherAccount) { try await mac.sync.removeFromCloud() }
        #expect(await cloud.isMade)
    }

    @Test func aFullICloudStillBringsMarks() async throws {
        let mac = try TestDevice("mac", cloud, clock), phone = try TestDevice("phone", cloud, clock), onMac = await mac.add(), onPhone = await phone.add()
        for device in [mac, phone] { await device.sync.turnOn(CloudChoice()) }
        await rounds(mac, phone)
        _ = try await mac.mark("From the Mac", in: onMac)
        await mac.round()
        _ = await phone.add("Persuasion", length: 20_000)
        await cloud.set { $0.limit = 3 }
        #expect(await phone.round().state == .trouble(.full, last: midday))
        #expect(try await phone.notes(onPhone) == ["From the Mac"])
    }

    /// A record that could not be read, for instance before the keys came to a new phone, is asked for again another day.
    @Test func whatCouldNotBeReadIsReadLater() async throws {
        let mac = try TestDevice("mac", cloud, clock), phone = try TestDevice("phone", cloud, clock), onMac = await mac.add(), onPhone = await phone.add()
        let id = try await mac.mark("Locked", in: onMac)
        for device in [mac, phone] { await device.sync.turnOn(CloudChoice()) }
        await mac.round()
        await phone.store.set { $0.cannotRead = [id] }
        #expect(await phone.round().passed == 1)
        await phone.store.set { $0.cannotRead = [] }
        await phone.round()
        #expect(try await phone.notes(onPhone).isEmpty)
        clock.go(90_000)
        await phone.round()
        #expect(try await phone.notes(onPhone) == ["Locked"])
        let saves = await cloud.saves
        await rounds(phone, mac)
        #expect(await cloud.saves == saves)
    }

    @Test func aFieldOfALaterVersionStaysInTheMark() {
        // There is none yet. What is taken over is written into the mark that is here.
        var here = cloudMark("One").mark(in: UUID())
        here.trimmed = false
        #expect(cloudMark("One", id: here.id).mark(in: here.book, over: here) == here)
    }

    /// A first save of a large library takes minutes. The network going away in between does not start it over.
    @Test func whatWentBeforeTheNetworkWasGoneIsRemembered() async throws {
        let mac = try TestDevice("mac", cloud, clock)
        for number in 0..<250 { _ = await mac.add("Book \(number)", length: 9_000 + Double(number) * 20) }
        let book = await mac.add("Marked", length: 90_000)
        for number in 0..<250 { clock.go(10); _ = try await mac.mark("Note \(number)", in: book, at: 100 + Double(number) * 60) }
        await mac.sync.turnOn(CloudChoice())
        await mac.store.set { $0.savesLeft = 2 }
        #expect(await mac.round().state == .trouble(.away, last: nil))
        #expect(await cloud.saves == 200)
        mac.restart()
        // 51 books are left, in one save, and one save of marks.
        await mac.store.set { $0.savesLeft = 2 }
        let half = await mac.round()
        #expect(half.state == .trouble(.away, last: nil) && half.sent == 100)
        #expect(await cloud.saves == 351)
        mac.restart()
        await mac.store.set { $0.savesLeft = nil }
        #expect(await mac.round().sent == 150)
        #expect(await cloud.saves == 501)
        await mac.round()
        #expect(await cloud.saves == 501)
    }

    /// The other device plays on, minute after minute, beside a large library.
    @Test func aQuietMinuteWritesLittle() async throws {
        let mac = try TestDevice("mac", cloud, clock), phone = try TestDevice("phone", cloud, clock)
        var first: UUID?
        for number in 0..<350 {
            let book = await mac.add("Book \(number)", length: 9_000 + Double(number) * 20)
            _ = await phone.add("Book \(number)", length: 9_000 + Double(number) * 20)
            first = first ?? book
        }
        try await mac.play(first!, to: 50)
        for device in [mac, phone] { await device.sync.turnOn(CloudChoice()) }
        await rounds(mac, phone)
        func sizes() throws -> [String: (Int, Date)] {
            var out: [String: (Int, Date)] = [:]
            for url in try FileManager.default.contentsOfDirectory(at: phone.folder, includingPropertiesForKeys: nil) where url.lastPathComponent.hasPrefix("in-step-cloud") {
                let about = try FileManager.default.attributesOfItem(atPath: url.path)
                out[url.lastPathComponent] = (about[.size] as! Int, about[.modificationDate] as! Date)
            }
            return out
        }
        let before = try sizes()
        clock.go(60)
        try await mac.play(first!, to: 110)
        await rounds(mac, phone, times: 1)
        let written = try sizes().filter { $0.value.1 != before[$0.key]?.1 }.reduce(0) { $0 + $1.value.0 }
        #expect(written > 0 && written < 10_000, "\(written) bytes")
        phone.restart()
        let asked = await cloud.saves
        await phone.round()
        #expect(await cloud.saves == asked, "and it is all there after a new start")
    }
}
