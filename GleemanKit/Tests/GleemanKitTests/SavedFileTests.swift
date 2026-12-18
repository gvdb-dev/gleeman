import Foundation
import Testing
@testable import GleemanKit

/// A file that cannot be read is never written over with nothing.
struct SavedFileTests {
    private func locked(_ url: URL) throws { try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path) }
    private func unlocked(_ url: URL) throws { try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
    private func damaged(in folder: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains(".damaged-") } }

    @Test func aMissingFileIsMissing() throws {
        let url = try emptyFolder().appending(path: "x.json")
        #expect(SavedFile.read([String: Int].self, from: url) == .missing)
    }

    @Test func aGoodFileIsKept() throws {
        let url = try emptyFolder().appending(path: "x.json")
        try JSONEncoder().encode(["a": 1]).write(to: url)
        #expect(SavedFile.read([String: Int].self, from: url) == .kept(["a": 1]))
    }

    @Test func aFileThatDoesNotDecodeIsMovedAsideAndCountsAsMissing() throws {
        let folder = try emptyFolder(), url = folder.appending(path: "x.json")
        try Data("{\"a\": 1".utf8).write(to: url)
        #expect(SavedFile.read([String: Int].self, from: url) == .missing)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(try damaged(in: folder).count == 1)
    }

    @Test func aFileThatCannotBeReadIsUnreadableAndLeftAlone() throws {
        let url = try emptyFolder().appending(path: "x.json")
        try JSONEncoder().encode(["a": 1]).write(to: url)
        try locked(url)
        defer { try? unlocked(url) }
        #expect(SavedFile.read([String: Int].self, from: url) == .unreadable)
        try unlocked(url)
        #expect(SavedFile.read([String: Int].self, from: url) == .kept(["a": 1]))
    }

    @Test func aPlaceThatCannotBeReadIsNotSavedOver() async throws {
        let folder = try emptyFolder(), store = PlaceStore(folder: folder), book = UUID()
        try await store.save(Place(seconds: 36_000), for: book)
        let url = folder.appending(path: "Places/\(book.uuidString).json")
        try locked(url)
        defer { try? unlocked(url) }
        _ = await store.placeToOpen(for: book)
        await #expect(throws: (any Error).self) { try await store.save(Place(seconds: 5), for: book) }
        try unlocked(url)
        #expect(await store.place(for: book).seconds == 36_000)
    }

    @Test func aDamagedPlaceIsKeptAsideAndTheBookCanBeSavedAgain() async throws {
        let folder = try emptyFolder(), store = PlaceStore(folder: folder), book = UUID()
        let url = folder.appending(path: "Places/\(book.uuidString).json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{\"seconds\": 36000, \"hea".utf8).write(to: url)
        #expect(await store.place(for: book).seconds == 0)
        #expect(try damaged(in: url.deletingLastPathComponent()).count == 1)
        try await store.save(Place(seconds: 7), for: book)
        #expect(await store.place(for: book).seconds == 7)
    }

    @Test func aListeningLogThatCannotBeReadIsNotSavedOver() async throws {
        let folder = try emptyFolder(), book = UUID()
        try await TimeLog(folder: folder).add(seconds: 3600, book: book, endingAt: Date(timeIntervalSince1970: 1_780_000_000))
        let url = folder.appending(path: "Listening.json"), before = try Data(contentsOf: url)
        try locked(url)
        defer { try? unlocked(url) }
        let log = TimeLog(folder: folder)
        await #expect(throws: (any Error).self) { try await log.add(seconds: 60, book: book, endingAt: Date(timeIntervalSince1970: 1_800_000_000)) }
        try unlocked(url)
        #expect(try Data(contentsOf: url) == before)
        // Once it can be read, the minute is added to the history, not instead of it.
        try await log.add(seconds: 60, book: book, endingAt: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(await log.days().count == 2)
    }

    @Test func waitingPlacesThatCannotBeReadAreNotSavedOver() async throws {
        let folder = try emptyFolder(), book = UUID()
        try await WaitingStore(folder: folder).wait(WaitingPlace(book: book, seconds: 100, finished: false, at: Date(timeIntervalSince1970: 1_780_000_000)))
        let url = folder.appending(path: "waiting.json"), before = try Data(contentsOf: url)
        try locked(url)
        defer { try? unlocked(url) }
        let store = WaitingStore(folder: folder)
        await #expect(throws: (any Error).self) { try await store.wait(WaitingPlace(book: UUID(), seconds: 5, finished: false, at: .now)) }
        try unlocked(url)
        #expect(try Data(contentsOf: url) == before)
    }

    @Test func aPlaceReadLaterStillIsNotSavedOverUntilTheBookIsOpenedAgain() async throws {
        let folder = try emptyFolder(), store = PlaceStore(folder: folder), book = UUID()
        try await store.save(Place(seconds: 36_000), for: book)
        let url = folder.appending(path: "Places/\(book.uuidString).json")
        try locked(url)
        _ = await store.placeToOpen(for: book)
        try unlocked(url)
        // The library reads it fine now, but the player opened at the start: its place must not go over the real one.
        #expect(await store.place(for: book).seconds == 36_000)
        await #expect(throws: (any Error).self) { try await store.save(Place(seconds: 5), for: book) }
        // Opened again, with the place read, it saves as before.
        #expect(await store.placeToOpen(for: book).seconds == 36_000)
        try await store.save(Place(seconds: 36_010), for: book)
        #expect(await store.place(for: book).seconds == 36_010)
    }

    @Test func twoDamagedFilesInTheSameSecondAreBothMovedAside() throws {
        let folder = try emptyFolder(), url = folder.appending(path: "x.json")
        for _ in 0..<2 {
            try Data("{".utf8).write(to: url)
            #expect(SavedFile.read([String: Int].self, from: url) == .missing)
        }
        #expect(try damaged(in: folder).count == 2)
    }

    @Test func waitingPlacesAreSavedOnceTheFileCanBeReadAgain() async throws {
        let folder = try emptyFolder(), book = UUID(), other = UUID()
        try await WaitingStore(folder: folder).wait(WaitingPlace(book: book, seconds: 100, finished: false, at: Date(timeIntervalSince1970: 1_780_000_000)))
        let url = folder.appending(path: "waiting.json")
        try locked(url)
        let store = WaitingStore(folder: folder)
        try unlocked(url)
        try await store.wait(WaitingPlace(book: other, seconds: 5, finished: false, at: .now))
        #expect(Set(await store.places().map(\.book)) == [book, other])
    }
}
