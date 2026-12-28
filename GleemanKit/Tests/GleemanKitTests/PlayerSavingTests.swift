import Foundation
@testable import GleemanKit
import Testing

/// What the player saves while a book plays, and how often.
@Suite struct PlayerSavingTests {
    private func emptyFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Told by the book's own seconds, one save could be missed or come twice, and a book at twice the speed saved twice as often.
    @Test func aSaveIsDueOnceInFiveSecondsWhateverTheTicks() {
        var saves = Spaced(every: .seconds(5))
        let start = ContinuousClock.now
        let due = [0, 0.1, 0.5, 4.9, 5.2, 5.2, 9.9, 10.3, 30, 30.5].filter { saves.isDue(at: start + .seconds($0)) }
        #expect(due == [0, 5.2, 10.3, 30])
    }

    @Test func anOlderRecordNeverStandsOverANewerOne() async throws {
        let file = try emptyFolder().appending(path: Listened.fileName), store = ListenedStore()
        var early = Listened(), late = Listened()
        early.add(from: 0, to: 10)
        late.add(from: 0, to: 20)
        try await store.save(late, to: file, turn: 2)
        try await store.save(early, to: file, turn: 1)
        #expect(Listened.read(file) == late)
    }

    @Test func aRecordThatCannotBeWrittenSaysSo() async throws {
        let nowhere = try emptyFolder().appending(path: "gone").appending(path: Listened.fileName)
        await #expect(throws: (any Error).self) { try await ListenedStore().save(Listened(), to: nowhere, turn: 1) }
    }

    /// A log that could not be read was taken for an empty one, and the next save wrote over thirty days of it.
    @Test func aPlayLogThatCannotBeReadIsNotWrittenOver() async throws {
        let folder = try emptyFolder(), id = UUID(), file = folder.appending(path: "PlayLogs/\(id.uuidString).json")
        try await PlayLogStore(folder: folder).save(PlayLog(), for: id)
        let before = try Data(contentsOf: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let store = PlayLogStore(folder: folder)
        _ = await store.logToOpen(for: id)
        var log = PlayLog()
        log.started(at: 5, now: .now, car: false)
        await #expect(throws: SavedFileUnreadable.self) { try await store.save(log, for: id) }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(try Data(contentsOf: file) == before)
        _ = await store.logToOpen(for: id)
        try await store.save(log, for: id)
    }

    @Test func workDoneSideBySideKeepsItsOrder() async {
        let running = Most()
        let out = await inOrder(Array(0..<40), atMost: 8) { n in
            await running.begin()
            try? await Task.sleep(for: .milliseconds(n % 7))
            await running.end()
            return n * 2
        }
        #expect(out == (0..<40).map { $0 * 2 })
        #expect(await running.most <= 8)
        #expect(await inOrder([Int](), atMost: 8) { $0 }.isEmpty)
    }

    private actor Most {
        var now = 0, most = 0
        func begin() { now += 1; most = max(most, now) }
        func end() { now -= 1 }
    }
}
