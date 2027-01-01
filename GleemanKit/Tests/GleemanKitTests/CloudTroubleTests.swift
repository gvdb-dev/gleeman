import Foundation
import Testing
@testable import GleemanKit

/// Weeks of made-up trouble on three devices. What was written is never lost, all come to the same, and then it is quiet.
struct CloudTroubleTests {
    private final class Diary {
        /// Every note still wanted for each mark: written, and not replaced since on a device that had seen it.
        var wanted: [UUID: Set<String>] = [:]
        /// What each device was last shown of each mark.
        var emptied: Set<UUID> = []
    }

    private func weeks(seed: Int, steps: Int = 250, wrongClock: TimeInterval = 0) async throws {
        var dice = Dice(seed: seed)
        let cloud = MemoryCloud(), clocks = [TestClock(midday), TestClock(midday.addingTimeInterval(wrongClock)), TestClock(midday)]
        let devices = try (0..<3).map { try TestDevice("d\($0)", cloud, clocks[$0]) }
        var books: [[UUID]] = []
        for device in devices {
            books.append([await device.add("Emma"), await device.add("Persuasion", length: 20_000)])
            await device.sync.turnOn(CloudChoice())
        }
        let diary = Diary()
        var words = 0
        func line(_ what: String) -> Comment { "seed \(seed): \(what)" }

        for _ in 0..<steps {
            let pick = dice.roll(3), device = devices[pick], book = books[pick][dice.roll(2)]
            let passed = Double(dice.roll(4) == 0 ? dice.roll(400_000) : 6 + dice.roll(600))
            for clock in clocks { clock.go(passed) }
            let there = try await device.shelf.marks.all(for: book), live = there.marks.filter { $0.binned == nil }, binned = there.marks.filter { $0.binned != nil }, now = device.clock.now
            switch dice.roll(19) {
            case 0, 1:
                guard live.count < 14 else { break }
                words += 1
                let text = "<\(words)>", id = try await device.mark(text, in: book, at: Double(100 + dice.roll(19_000)))
                diary.wanted[id, default: []].insert(text)
            case 2, 3, 4:
                guard !live.isEmpty else { break }
                let mark = live[dice.roll(live.count)]
                words += 1
                let text = "<\(words)>"
                // Written in place of what was there, or behind it.
                if dice.roll(2) == 0 {
                    diary.wanted[mark.id] = diary.wanted[mark.id, default: []].filter { !mark.note.contains($0) }.union([text])
                    try await device.write(text, on: mark.id, in: book)
                } else {
                    diary.wanted[mark.id, default: []].insert(text)
                    try await device.write(mark.note + " " + text, on: mark.id, in: book)
                }
            case 5:
                guard !live.isEmpty else { break }
                let start = Double(dice.roll(90)), mark = live[dice.roll(live.count)]
                try await device.shelf.marks.update(mark.id, in: book, byListener: false) { $0.start = max(0, $0.end - 10 - start); $0.trimmed = true; $0.text = ""; $0.textFrom = .none; $0.changed = now }
            case 6:
                guard !live.isEmpty else { break }
                let mark = live[dice.roll(live.count)], from = [TextSource.phone, .book][dice.roll(2)]
                try await device.shelf.marks.update(mark.id, in: book, byListener: false) { $0.text = "heard on \(device.name)"; $0.textFrom = from }
            case 7:
                guard !live.isEmpty else { break }
                try await device.shelf.marks.bin(live[dice.roll(live.count)].id, in: book, at: now)
            case 8:
                guard !binned.isEmpty else { break }
                let mark = binned[dice.roll(binned.count)]
                try await device.shelf.marks.update(mark.id, in: book, byListener: false) { $0.binned = nil; $0.changed = now }
            case 9:
                for book in books[pick] { for mark in try await device.shelf.marks.binned(for: book) where now.timeIntervalSince(mark.binned!) > 30 * 86_400 { diary.emptied.insert(mark.id) } }
                try await device.shelf.marks.emptyBin(now: now)
            case 10: await device.store.set { $0.trouble = $0.trouble == nil ? .away : nil }
            case 11: await device.store.set { $0.losesNextAnswer = true }
            case 12: device.restart()
            case 16:
                // Another device's round in the moment before this one saves.
                let other = devices[(pick + 1) % 3]
                for one in devices { await one.store.set { $0.beforeSaving = nil } }
                await device.store.set { $0.beforeSaving = { await other.round() } }
                await device.round(open: book)
            case 17:
                // A note written while what came is being put in.
                guard !live.isEmpty else { break }
                let mark = live[dice.roll(live.count)]
                words += 1
                let text = "<\(words)>"
                diary.wanted[mark.id, default: []].insert(text)
                await device.shelf.set { $0.beforeReceiving = { try? await device.write(mark.note + " " + text, on: mark.id, in: book) } }
                await device.round(open: book)
                // No round came to it: it is written now.
                if await device.shelf.beforeReceiving != nil { await device.shelf.set { $0.beforeReceiving = nil }; try await device.write(mark.note + " " + text, on: mark.id, in: book) }
            case 13: try await device.play(book, to: Double(dice.roll(19_000)))
            default: await device.round(open: book)
            }
        }

        for device in devices { await device.store.set { $0.trouble = nil; $0.losesNextAnswer = false; $0.beforeSaving = nil } }
        for _ in 0..<4 { for device in devices { await device.round() } }
        let saves = await cloud.saves
        for _ in 0..<3 { for device in devices { await device.round() } }
        #expect(await cloud.saves == saves, line("still talking"))

        var kept: [[UUID: CloudMark]] = []
        for (device, books) in zip(devices, books) {
            var all: [UUID: CloudMark] = [:]
            for book in books { for mark in try await device.shelf.marks.all(for: book).marks { all[mark.id] = CloudMark(mark, home: "", homeLength: 0) } }
            kept.append(all)
        }
        #expect(kept[0] == kept[1] && kept[1] == kept[2], line("not the same everywhere"))
        for (id, notes) in diary.wanted where !diary.emptied.contains(id) {
            let mark = try #require(kept[0][id], line("a mark is gone"))
            for note in notes { #expect(mark.note.contains(note), line("\(note) is lost from \"\(mark.note)\"")) }
        }
    }

    /// `CLOUD_STORIES=240 swift test --filter CloudTrouble` tells many more, for when the rules change.
    private static let stories = ProcessInfo.processInfo.environment["CLOUD_STORIES"].flatMap(Int.init) ?? 10

    @Test(arguments: 1...stories) func nothingIsLost(seed: Int) async throws { try await weeks(seed: seed) }
    @Test(arguments: 1...max(1, stories / 4)) func norWithAClockAnHourWrong(seed: Int) async throws { try await weeks(seed: 9_000 + seed, wrongClock: 3_600) }

    @Test func aDeviceBackAfterSixtyDays() async throws {
        let cloud = MemoryCloud(), clock = TestClock(midday), mac = try TestDevice("mac", cloud, clock), phone = try TestDevice("phone", cloud, clock)
        let onMac = await mac.add(), onPhone = await phone.add(), kept = try await mac.mark("One", in: onMac)
        clock.go(60)
        let left = try await mac.mark("Left", in: onMac, at: 900)
        for device in [mac, phone] { await device.sync.turnOn(CloudChoice()) }
        for _ in 0..<2 { await mac.round(); await phone.round() }
        // The phone goes away. The Mac bins both, and ten days later the phone's owner writes on one of them.
        for id in [kept, left] { try await mac.shelf.marks.bin(id, in: onMac, at: clock.now) }
        await mac.round()
        clock.go(10 * 86_400)
        try await phone.write("One, and more", on: kept, in: onPhone)
        clock.go(50 * 86_400)
        try await mac.shelf.marks.emptyBin(now: clock.now)
        await mac.round()
        for _ in 0..<2 { await phone.round(); await mac.round() }
        #expect(try await mac.notes(onMac) == ["One, and more"])
        #expect(try await phone.notes(onPhone) == ["One, and more"])
        #expect(try await phone.shelf.marks.all(for: onPhone).marks.count == 1)
    }

    /// With `CLOUD_STORIES` for 5,000 books and as many marks, and the times are printed.
    private static let library = ProcessInfo.processInfo.environment["CLOUD_STORIES"] == nil ? 500 : 5_000

    @Test func aFirstRoundAtLibraryScale() async throws {
        let cloud = MemoryCloud(), clock = TestClock(midday), mac = try TestDevice("mac", cloud, clock), phone = try TestDevice("phone", cloud, clock)
        for number in 0..<Self.library {
            let book = await mac.add("Book \(number)", length: 9_000 + Double(number))
            _ = await phone.add("Book \(number)", length: 9_000 + Double(number))
            if number < Self.library / 5 { for place in 1...5 { clock.go(60); _ = try await mac.mark("x", in: book, at: Double(place * 1_000)) } }
        }
        for device in [mac, phone] { await device.sync.turnOn(CloudChoice()) }
        var times: [Duration] = []
        for device in [mac, phone, mac, phone] {
            let start = ContinuousClock.now
            await device.round()
            times.append(ContinuousClock.now - start)
        }
        #expect(await cloud.all.marks.count == Self.library)
        let quiet = ContinuousClock.now
        let last = await phone.round()
        times.append(ContinuousClock.now - quiet)
        #expect(last.state == .inStep(clock.now, books: Self.library, doubtful: []) && last.taken == 0 && last.sent == 0)
        print("SCALE", times.map { $0.formatted(.units(allowed: [.milliseconds])) })
    }
}
