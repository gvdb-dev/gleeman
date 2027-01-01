import Foundation
import Testing
@testable import GleemanKit

/// The made-up weeks again, with the app ended in the middle of a round: before what came is put in, just after, and just after a save got there.
struct CloudKillTests {
    private final class Diary { var wanted: [UUID: Set<String>] = [:]; var emptied: Set<UUID> = [] }
    private static let files = ["in-step-cloud.whole.json", "in-step-cloud.whole.last.json", "in-step-cloud.changes.json", "in-step-cloud.changes.last.json", "in-step-cloud.on"]

    private static func copy(_ from: URL, _ to: URL) {
        try? FileManager.default.removeItem(at: to)
        try? FileManager.default.copyItem(at: from, to: to)
    }

    private func weeks(seed: Int, steps: Int = 250) async throws {
        var dice = Dice(seed: seed)
        let cloud = MemoryCloud(), clocks = [TestClock(midday), TestClock(midday), TestClock(midday)]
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
            let aside = device.folder.deletingLastPathComponent().appending(path: "aside-\(device.folder.lastPathComponent)")
            switch dice.roll(24) {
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
            case 13: try await device.play(book, to: Double(dice.roll(19_000)))
            case 14, 15:
                // Ended just before what came is put in (14), or just after and before anything is remembered of it (15).
                let whole = dice.roll(2) == 0, was = await device.store.trouble
                guard was == nil else { break }
                let folder = device.folder, store = device.store
                await device.shelf.set { $0.beforeReceiving = {
                    if whole { Self.copy(folder, aside) } else {
                        try? FileManager.default.createDirectory(at: aside, withIntermediateDirectories: true)
                        for name in Self.files { Self.copy(folder.appending(path: name), aside.appending(path: name)) }
                    }
                    await store.set { $0.trouble = .away }
                } }
                await device.round(open: book)
                if await device.shelf.beforeReceiving != nil { await device.shelf.set { $0.beforeReceiving = nil }; break }
                await device.store.set { $0.trouble = nil }
                if whole {
                    for name in (try? FileManager.default.contentsOfDirectory(atPath: aside.path)) ?? [] { Self.copy(aside.appending(path: name), folder.appending(path: name)) }
                } else {
                    for name in Self.files { Self.copy(aside.appending(path: name), folder.appending(path: name)) }
                }
                device.restart()
            case 16, 17:
                // Ended just after a save got there: nothing after it is written.
                guard await device.store.trouble == nil else { break }
                for one in devices { await one.store.set { $0.beforeSaving = nil } }
                let folder = device.folder, store = device.store
                await device.store.set { $0.beforeSaving = { Self.copy(folder, aside); await store.set { $0.losesNextAnswer = true } } }
                await device.round(open: book)
                if await device.store.beforeSaving != nil { await device.store.set { $0.beforeSaving = nil }; break }
                await device.store.set { $0.losesNextAnswer = false }
                for name in (try? FileManager.default.contentsOfDirectory(atPath: aside.path)) ?? [] { Self.copy(aside.appending(path: name), folder.appending(path: name)) }
                device.restart()
            case 18:
                let other = devices[(pick + 1) % 3]
                for one in devices { await one.store.set { $0.beforeSaving = nil } }
                await device.store.set { $0.beforeSaving = { await other.round() } }
                await device.round(open: book)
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
            guard let mark = kept[0][id] else { Issue.record(line("a mark is gone")); continue }
            for note in notes { #expect(mark.note.contains(note), line("\(note) is lost from \"\(mark.note)\"")) }
        }
    }

    @Test(arguments: 1...(ProcessInfo.processInfo.environment["CLOUD_STORIES"].flatMap(Int.init) ?? 6)) func endedHalfWay(seed: Int) async throws { try await weeks(seed: 40_000 + seed) }
}
