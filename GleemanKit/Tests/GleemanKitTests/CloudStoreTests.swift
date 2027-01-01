import CloudKit
import Foundation
import Testing
@testable import GleemanKit

struct CloudStoreTests {
    private func ready() async throws -> (MemoryCloud, MemoryCloudStore) {
        let cloud = MemoryCloud(), store = MemoryCloudStore(cloud)
        _ = try await store.make(nil)
        return (cloud, store)
    }

    @Test func aSaveOverSomethingNewerIsRefused() async throws {
        let (_, store) = try await ready(), mark = cloudMark("One")
        let first = try await store.save([], [CloudSend(mark: mark, tag: nil)])
        var two = mark
        two.note = "Two"
        _ = try await store.save([], [CloudSend(mark: two, tag: first.marks[0].tag)])
        var late = mark
        late.note = "Late"
        let refused = try await store.save([], [CloudSend(mark: late, tag: first.marks[0].tag), CloudSend(mark: cloudMark(), tag: nil)])
        #expect(refused.refused.map(\.mark) == [two] && refused.marks.count == 1, "and the other one went")
        #expect(try await store.save([], [CloudSend(mark: late, tag: refused.refused[0].tag)]).marks.map(\.mark) == [late])
    }

    @Test func onlyWhatIsNewerIsNews() async throws {
        let (_, store) = try await ready(), book = cloudBook()
        _ = try await store.save([book], [CloudSend(mark: cloudMark(), tag: nil)])
        let all = try await store.news(since: nil)
        #expect(all.books == [book] && all.marks.count == 1 && all.zone != nil)
        _ = try await store.save([], [CloudSend(mark: cloudMark("New"), tag: nil)])
        let more = try await store.news(since: all.token)
        #expect(more.books.isEmpty && more.marks.map(\.mark.note) == ["New"])
    }

    @Test func whatWasRemovedStaysRemoved() async throws {
        let (_, store) = try await ready()
        let token = try await store.news(since: nil).token
        try await store.remove()
        await #expect(throws: CloudTrouble.removed) { try await store.news(since: token) }
        await #expect(throws: CloudTrouble.removed) { try await store.save([cloudBook()], []) }
        #expect(try await !store.exists())
        // Made again by another device, it is another one, and an old list of changes is no use.
        _ = try await store.make(nil)
        await #expect(throws: CloudTrouble.oldToken) { try await store.news(since: token) }
    }

    @Test func aLostAnswerHasSavedAllTheSame() async throws {
        let (_, store) = try await ready(), mark = cloudMark()
        await store.set { $0.losesNextAnswer = true }
        await #expect(throws: CloudTrouble.away) { try await store.save([], [CloudSend(mark: mark, tag: nil)]) }
        #expect(try await store.news(since: nil).marks.map(\.mark) == [mark])
    }

    // MARK: Records

    private let zone = CKRecordZone.ID(zoneName: "InStep")

    @Test func aBookGoesIntoARecordAndBack() {
        var book = cloudBook("Emma", prints: ["1", "2"], at: 12.5)
        #expect(CloudKitStore.book(from: CloudKitStore.record(book, in: zone)) == book)
        (book.finished, book.finishedAt, book.removed) = (true, midday, midday.addingTimeInterval(1))
        #expect(CloudKitStore.book(from: CloudKitStore.record(book, in: zone)) == book)
    }

    @Test func aMarkGoesIntoARecordAndBack() throws {
        var mark = cloudMark("A note")
        (mark.text, mark.textFrom, mark.trimmed, mark.binned, mark.emptied) = ("Words", .book, true, midday, midday.addingTimeInterval(5))
        let record = try #require(CloudKitStore.record(mark, tag: nil, in: zone))
        #expect(CloudKitStore.mark(from: record) == mark)
        // And put back from the bin, over the version that said it was in it.
        (mark.binned, mark.emptied) = (nil, nil)
        let again = try #require(CloudKitStore.record(mark, tag: CloudKitStore.tag(record), in: zone))
        #expect(CloudKitStore.mark(from: again) == mark && again.changedKeys().contains("binned"))
        #expect(CloudKitStore.record(mark, tag: Data("nonsense".utf8), in: zone) == nil)
    }

    @Test func whatTheListenerWroteAndReadsIsEncrypted() throws {
        let mark = try #require(CloudKitStore.record(cloudMark("A note"), tag: nil, in: zone)), book = CloudKitStore.record(cloudBook(prints: ["1"]), in: zone)
        for key in ["text", "note"] { #expect(mark[key] == nil && mark.encryptedValues[key] != nil, "\(key)") }
        for key in ["title", "author", "narrator", "deviceName", "prints"] { #expect(book[key] == nil && book.encryptedValues[key] != nil, "\(key)") }
    }

    /// A note that cannot be read is not a note that was cleared.
    @Test func anEmptyNoteIsNotOneThatCannotBeRead() throws {
        let record = try #require(CloudKitStore.record(cloudMark(""), tag: nil, in: zone))
        #expect((record.encryptedValues["note"] as? String)?.isEmpty == false && CloudKitStore.mark(from: record)?.note == "")
        record.encryptedValues["note"] = nil
        #expect(CloudKitStore.mark(from: record) == nil)
    }

    @Test func aLaterVersionIsKnownByItsNumber() {
        let making = CKRecord(recordType: "Making", recordID: .init(recordName: "zone", zoneID: zone))
        #expect(!CloudKitStore.isNewer(making))
        making["needs"] = cloudVersion
        #expect(!CloudKitStore.isNewer(making))
        making["needs"] = cloudVersion + 1
        #expect(CloudKitStore.isNewer(making))
    }

    @Test func aRecordThatIsNotWholeIsNone() throws {
        for key in ["start", "changed", "home", "homeLength", "textFrom"] {
            let record = try #require(CloudKitStore.record(cloudMark(), tag: nil, in: zone))
            record[key] = nil
            #expect(CloudKitStore.mark(from: record) == nil, "\(key)")
        }
        let odd = try #require(CloudKitStore.record(cloudMark(), tag: nil, in: zone))
        odd["textFrom"] = "from a later version"
        #expect(CloudKitStore.mark(from: odd) == nil)
        #expect(CloudKitStore.mark(from: CKRecord(recordType: "Mark", recordID: .init(recordName: "mark-nonsense", zoneID: zone))) == nil)
    }

    @Test func whatICloudSaysIsUnderstood() {
        func said(_ code: CKError.Code, _ info: [String: Any] = [:]) -> CloudTrouble { CloudKitStore.trouble(CKError(code, userInfo: info)) }
        #expect(said(.quotaExceeded) == .full && said(.notAuthenticated) == .signedOut)
        #expect(said(.networkUnavailable) == .away && said(.networkFailure) == .away && said(.accountTemporarilyUnavailable) == .away)
        #expect(said(.zoneNotFound) == .removed && said(.userDeletedZone) == .removed)
        #expect(said(.zoneNotFound, [CKErrorUserDidResetEncryptedDataKey: NSNumber(value: true)]) == .reset)
        #expect(said(.changeTokenExpired) == .oldToken)
        #expect(said(.requestRateLimited, [CKErrorRetryAfterKey: NSNumber(value: 30)]) == .wait(30))
        #expect(said(.serverRejectedRequest) == .other(CKError.Code.serverRejectedRequest.rawValue))
        let inside: [AnyHashable: Any] = [zone: CKError(.userDeletedZone)]
        #expect(said(.partialFailure, [CKPartialErrorsByItemIDKey: inside]) == .removed)
        #expect(CloudKitStore.trouble(URLError(.notConnectedToInternet)) == .away)
    }

    @Test func aSaveIsCutIntoPiecesICloudTakes() {
        let sizes = Array(repeating: 1_000, count: 700) + [900_000, 900_000, 900_000]
        let pieces = CloudKitStore.pieces(sizes)
        #expect(pieces.flatMap { Array($0) } == Array(sizes.indices))
        #expect(pieces.allSatisfy { $0.count <= 300 && ($0.count == 1 || sizes[$0].reduce(0, +) <= 1_000_000) })
        #expect(CloudKitStore.pieces([]).isEmpty)
    }
}
