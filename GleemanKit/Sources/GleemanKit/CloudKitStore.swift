import CloudKit
import Foundation

/// The listener's own private iCloud. What they read and write is in encrypted fields.
public actor CloudKitStore: CloudStore {
    private let box: CKContainer
    private let zone: CKRecordZone.ID
    private static let making = "zone"

    /// The app needs the entitlement for this container, or CloudKit ends it.
    /// Another zone is only for trying it out beside the real one.
    public init(container: String, zone: String = "InStep") { (box, self.zone) = (CKContainer(identifier: container), CKRecordZone.ID(zoneName: zone)) }

    private func asking<Value>(_ work: () async throws -> Value) async throws(CloudTrouble) -> Value {
        do { return try await work() } catch { throw Self.trouble(error) }
    }

    public func account() async throws(CloudTrouble) -> String {
        let status: CKAccountStatus = try await asking { try await box.accountStatus() }
        switch status {
        case .available: break
        case .noAccount, .restricted: throw .signedOut
        default: throw .away
        }
        return try await asking { try await box.userRecordID().recordName }
    }

    public func exists() async throws(CloudTrouble) -> Bool {
        do {
            _ = try await box.privateCloudDatabase.recordZone(for: zone)
            return true
        } catch {
            let trouble = Self.trouble(error)
            if trouble == .removed { return false }
            throw trouble
        }
    }

    public func make(_ again: String?) async throws(CloudTrouble) -> String {
        let data = box.privateCloudDatabase, name = again ?? UUID().uuidString, id = CKRecord.ID(recordName: Self.making, zoneID: zone)
        _ = try await asking { try await data.save(CKRecordZone(zoneID: zone)) }
        let record = CKRecord(recordType: "Making", recordID: id)
        record["name"] = name
        record["needs"] = cloudVersion
        do {
            _ = try await data.save(record)
            return name
        } catch let error as CKError where error.code == .serverRecordChanged {
            // Another device made it first.
            if let there = error.serverRecord, Self.isNewer(there) { throw .newer }
            guard let there = error.serverRecord?["name"] as? String else { throw .other(error.code.rawValue) }
            return there
        } catch { throw Self.trouble(error) }
    }

    public func news(since: Data?) async throws(CloudTrouble) -> CloudNews {
        var token = since.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0) }
        var out = CloudNews(token: Data())
        while true {
            let page = try await asking { try await box.privateCloudDatabase.recordZoneChanges(inZoneWith: zone, since: token) }
            for (id, result) in page.modificationResultsByID {
                let record: CKRecord
                do { record = try result.get().record } catch {
                    // With no network the whole is asked for again later. One that is wrong by itself holds up no other.
                    if case .other = Self.trouble(error) { out.passed += 1; continue }
                    throw Self.trouble(error)
                }
                if id.recordName == Self.making {
                    // The list of changes is not moved on, so it is said again with every round until the app is brought up to date.
                    if Self.isNewer(record) { throw .newer }
                    out.zone = record["name"] as? String
                }
                else if let book = Self.book(from: record) { out.books.append(book) }
                else if let mark = Self.mark(from: record), let tag = Self.tag(record) { out.marks.append(CloudHeld(mark: mark, tag: tag)) }
                else { out.passed += 1 }
            }
            token = page.changeToken
            guard page.moreComing else { break }
        }
        guard let token, let kept = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true) else { throw .other(-1) }
        out.token = kept
        return out
    }

    public func save(_ books: [CloudBook], _ marks: [CloudSend]) async throws(CloudTrouble) -> CloudSaved {
        var out = CloudSaved()
        // Only this device writes its own books, so there is nobody to be asked first.
        for piece in Self.pieces(books.map(Self.size)) {
            try await send(books[piece].map { Self.record($0, in: zone) }, .allKeys, &out)
            if out.full { return out }
        }
        var records: [(record: CKRecord, size: Int)] = []
        for one in marks {
            // With a version that cannot be read it is sent as new, and then refused with the one that is there.
            guard let record = Self.record(one.mark, tag: one.tag, in: zone) ?? Self.record(one.mark, tag: nil, in: zone) else { continue }
            records.append((record, Self.size(one.mark)))
        }
        for piece in Self.pieces(records.map(\.size)) {
            try await send(records[piece].map(\.record), .ifServerRecordUnchanged, &out)
            if out.full { return out }
        }
        return out
    }

    static func isNewer(_ record: CKRecord) -> Bool { (record["needs"] as? Int ?? 1) > cloudVersion }

    private func send(_ records: [CKRecord], _ policy: CKModifyRecordsOperation.RecordSavePolicy, _ out: inout CloudSaved) async throws(CloudTrouble) {
        let results: [CKRecord.ID: Result<CKRecord, any Error>]
        do {
            results = try await box.privateCloudDatabase.modifyRecords(saving: records, deleting: [], savePolicy: policy, atomically: false).saveResults
        } catch let error as CKError where error.code == .limitExceeded || error.code == .invalidArguments {
            guard records.count > 1 else { out.never.formUnion(records.map(\.recordID.recordName)); return }
            let half = records.count / 2
            try await send(Array(records[..<half]), policy, &out)
            return try await send(Array(records[half...]), policy, &out)
        } catch { throw Self.trouble(error) }

        var late: CloudTrouble?
        for (id, result) in results {
            let name = id.recordName
            switch result {
            case .success(let record):
                if name.hasPrefix("book-") { out.books.insert(name) }
                else if let mark = Self.mark(from: record), let tag = Self.tag(record) { out.marks.append(CloudHeld(mark: mark, tag: tag)) }
            case .failure(let error as CKError) where error.code == .serverRecordChanged:
                // One that is there and cannot be read is never written over.
                if let there = error.serverRecord, let mark = Self.mark(from: there), let tag = Self.tag(there) { out.refused.append(CloudHeld(mark: mark, tag: tag)) }
                else { out.never.insert(name) }
            case .failure(let error as CKError) where error.code == .unknownItem:
                if let id = UUID(uuidString: String(name.dropFirst(5))) { out.gone.insert(id) }
            case .failure(let error as CKError) where [.limitExceeded, .invalidArguments, .serverRejectedRequest].contains(error.code):
                out.never.insert(name)
            case .failure(let error):
                let trouble = Self.trouble(error)
                if trouble == .full { out.full = true } else { late = trouble }
                if case .wait(let seconds) = trouble { out.wait = max(out.wait ?? 0, seconds) }
            }
        }
        // Those that did go are counted first. The rest are sent another time, unless the place itself is gone.
        if let late, late == .removed || late == .reset || late == .signedOut || (out.marks.isEmpty && out.books.isEmpty && out.refused.isEmpty) { throw late }
    }

    public func remove() async throws(CloudTrouble) {
        do { _ = try await box.privateCloudDatabase.deleteRecordZone(withID: zone) } catch {
            let trouble = Self.trouble(error)
            if trouble != .removed && trouble != .reset { throw trouble }
        }
    }

    // MARK: Records

    /// No date, said as one that cannot be: a field that is left out would keep what it was.
    private static let none = Date(timeIntervalSince1970: 0)
    private static func date(_ record: CKRecord, _ key: String) -> Date? { (record[key] as? Date).flatMap { $0 == none ? nil : $0 } }

    /// Never empty, so an encrypted field that comes back as nothing is one that cannot be read, not a note the listener cleared.
    private static func hidden(_ text: String) -> String { "=" + text }
    private static func shown(_ value: (any __CKRecordObjCValue)?) -> String? { (value as? String).flatMap { $0.hasPrefix("=") ? String($0.dropFirst()) : nil } }

    static func record(_ book: CloudBook, in zone: CKRecordZone.ID) -> CKRecord {
        let record = CKRecord(recordType: "Book", recordID: .init(recordName: book.id, zoneID: zone)), hidden = record.encryptedValues
        hidden["title"] = Self.hidden(book.title)
        hidden["author"] = Self.hidden(book.author)
        hidden["narrator"] = Self.hidden(book.narrator)
        hidden["deviceName"] = Self.hidden(book.deviceName)
        hidden["prints"] = Self.hidden(book.prints.joined(separator: "\n"))
        record["duration"] = book.duration
        record["seconds"] = book.seconds
        record["saved"] = book.saved
        record["finished"] = book.finished ? 1 : 0
        record["finishedAt"] = book.finishedAt ?? none
        record["removed"] = book.removed ?? none
        record["app"] = book.app
        return record
    }

    static func book(from record: CKRecord) -> CloudBook? {
        let hidden = record.encryptedValues
        guard record.recordType == "Book", let title = shown(hidden["title"]), let author = shown(hidden["author"]), let narrator = shown(hidden["narrator"]),
              let deviceName = shown(hidden["deviceName"]), let prints = shown(hidden["prints"]), let duration = record["duration"] as? Double,
              let seconds = record["seconds"] as? Double, let saved = record["saved"] as? Date, let finished = record["finished"] as? Int, let app = record["app"] as? String else { return nil }
        return CloudBook(id: record.recordID.recordName, title: title, author: author, narrator: narrator, duration: duration, prints: prints.split(separator: "\n").map(String.init),
                         seconds: seconds, saved: saved, finished: finished != 0, finishedAt: date(record, "finishedAt"), removed: date(record, "removed"), app: app, deviceName: deviceName)
    }

    /// Nil when the version given is not one.
    static func record(_ mark: CloudMark, tag: Data?, in zone: CKRecordZone.ID) -> CKRecord? {
        let record: CKRecord
        if let tag {
            guard let coder = try? NSKeyedUnarchiver(forReadingFrom: tag) else { return nil }
            coder.requiresSecureCoding = true
            guard let there = CKRecord(coder: coder), there.recordID.recordName == mark.record else { return nil }
            record = there
        } else { record = CKRecord(recordType: "Mark", recordID: .init(recordName: mark.record, zoneID: zone)) }
        record.encryptedValues["text"] = hidden(mark.text)
        record.encryptedValues["note"] = hidden(mark.note)
        record["home"] = mark.home
        record["homeLength"] = mark.homeLength
        record["start"] = mark.start
        record["end"] = mark.end
        record["pressed"] = mark.pressed
        record["trimmed"] = mark.trimmed ? 1 : 0
        record["textFrom"] = mark.textFrom.rawValue
        record["made"] = mark.made
        record["changed"] = mark.changed
        record["reviewed"] = mark.reviewed ? 1 : 0
        record["binned"] = mark.binned ?? none
        record["emptied"] = mark.emptied ?? none
        return record
    }

    static func mark(from record: CKRecord) -> CloudMark? {
        guard record.recordType == "Mark", record.recordID.recordName.hasPrefix("mark-"), let id = UUID(uuidString: String(record.recordID.recordName.dropFirst(5))),
              let text = shown(record.encryptedValues["text"]), let note = shown(record.encryptedValues["note"]),
              let home = record["home"] as? String, let homeLength = record["homeLength"] as? Double, let start = record["start"] as? Double, let end = record["end"] as? Double,
              let pressed = record["pressed"] as? Double, let trimmed = record["trimmed"] as? Int, let textFrom = (record["textFrom"] as? String).flatMap(TextSource.init),
              let made = record["made"] as? Date, let changed = record["changed"] as? Date, let reviewed = record["reviewed"] as? Int else { return nil }
        return CloudMark(id: id, home: home, homeLength: homeLength, start: start, end: end, pressed: pressed, trimmed: trimmed != 0, text: text, textFrom: textFrom, note: note,
                         made: made, changed: changed, reviewed: reviewed != 0, binned: date(record, "binned"), emptied: date(record, "emptied"))
    }

    /// The version of a record, without what is in it.
    static func tag(_ record: CKRecord) -> Data? {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    // MARK: What iCloud takes and says

    static func size(_ book: CloudBook) -> Int { 1_000 + [book.title, book.author, book.narrator, book.deviceName].reduce(0) { $0 + $1.utf8.count } + book.prints.reduce(0) { $0 + $1.utf8.count + 1 } }
    static func size(_ mark: CloudMark) -> Int { 1_000 + mark.text.utf8.count + mark.note.utf8.count }

    /// iCloud takes no more than 400 records or two megabytes in one go.
    static func pieces(_ sizes: [Int]) -> [Range<Int>] {
        var out: [Range<Int>] = [], from = 0, sum = 0
        for (index, size) in sizes.enumerated() {
            if index > from, index - from == 300 || sum + size > 1_000_000 {
                out.append(from..<index)
                (from, sum) = (index, 0)
            }
            sum += size
        }
        return from < sizes.count ? out + [from..<sizes.count] : out
    }

    static func trouble(_ error: any Error) -> CloudTrouble {
        guard let error = error as? CKError else { return error is URLError || error is CancellationError ? .away : .other((error as NSError).code) }
        switch error.code {
        case .quotaExceeded: return .full
        case .notAuthenticated, .managedAccountRestricted: return .signedOut
        case .networkUnavailable, .networkFailure, .accountTemporarilyUnavailable, .operationCancelled: return .away
        case .zoneNotFound, .userDeletedZone:
            return (error.userInfo[CKErrorUserDidResetEncryptedDataKey] as? NSNumber)?.boolValue == true ? .reset : .removed
        case .changeTokenExpired: return .oldToken
        case .requestRateLimited, .serviceUnavailable, .zoneBusy: return .wait(min(max(error.retryAfterSeconds ?? 30, 5), 3_600))
        case .partialFailure:
            let inside = (error.partialErrorsByItemID ?? [:]).values.map(trouble)
            return inside.first { $0 == .reset } ?? inside.first { $0 == .removed } ?? inside.first ?? .other(error.code.rawValue)
        default: return .other(error.code.rawValue)
        }
    }
}
