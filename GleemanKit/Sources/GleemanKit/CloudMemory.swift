import Foundation

/// What the listener wants kept in step.
public struct CloudChoice: Codable, Equatable, Sendable {
    public var places: Bool, marks: Bool
    public init(places: Bool = true, marks: Bool = true) { (self.places, self.marks) = (places, marks) }
}

/// What a device remembers of iCloud. The list of changes it has read up to and what those brought are always written together.
struct CloudMemory: Codable, Equatable, Sendable {
    struct Known: Codable, Equatable, Sendable {
        /// How the mark last was in both places.
        var base: CloudBase?
        var tag: Data?
        /// What was sent since without hearing back. Any of them can have arrived.
        var tried: [CloudBase] = []
        /// The state iCloud would not take. Not sent again until it changes.
        var never: String?
        var book: UUID?
    }
    var account: String?
    /// Which making of the place in iCloud this device knows.
    var zone: String?
    var token: Data?
    var books: [String: CloudBook] = [:]
    var marks: [UUID: Known] = [:]
    /// Marks that were read and are not in a book here yet.
    var pending: [UUID: CloudHeld] = [:]
    var offers = CloudOffers()
    /// When each book's marks were last written, for those where all of it was dealt with.
    var stamps: [UUID: Date] = [:]
    /// Marks of a book the listener had forgotten, and when.
    var forgotten: [UUID: Date] = [:]
}

/// The files. That it was on is kept apart, so a lost memory is never taken for a first time.
struct CloudFiles {
    enum Why: String, Codable, Sendable { case removed, otherAccount, damaged }
    struct On: Codable, Equatable, Sendable {
        var active = false, choice = CloudChoice(), why: Why?
        /// When everything was last in step, and when iCloud was last read.
        var last: Date?, read: Date?
    }
    enum Read<Value> { case kept(Value), missing, damaged, unreadable }

    let folder: URL
    private var on: URL { folder.appending(path: "in-step-cloud.on") }
    private var memory: URL { folder.appending(path: "in-step-cloud.json") }
    private var last: URL { folder.appending(path: "in-step-cloud.last.json") }

    func readOn() -> Read<On> { read(on) }
    func write(_ value: On) { try? JSONEncoder().encode(value).write(to: on, options: .atomic) }

    func readMemory() -> Read<CloudMemory> {
        let first: Read<CloudMemory> = read(memory)
        switch first {
        case .kept, .unreadable: return first
        case .missing, .damaged:
            let second: Read<CloudMemory> = read(last)
            if case .missing = second { return first }
            return second
        }
    }

    /// Twice, one after the other, so there is always a whole one.
    @discardableResult func write(_ value: CloudMemory) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        do {
            try data.write(to: memory, options: .atomic)
            try data.write(to: last, options: .atomic)
            return true
        } catch { return false }
    }

    private func read<Value: Decodable>(_ url: URL) -> Read<Value> {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        switch SavedFile.read(Value.self, from: url) {
        case .kept(let value): return .kept(value)
        // It was there and is moved aside now.
        case .missing: return .damaged
        case .unreadable: return .unreadable
        }
    }
}

public enum CloudDevice {
    /// This installation's own name in iCloud, made once. Nil when it cannot be kept: with a new one each time every start would be another device.
    /// The app keeps it in the keychain for this device only, so a phone restored from a backup gets its own.
    public static func id(read: () -> String?, write: (String) -> Bool) -> String? {
        if let kept = read(), !kept.isEmpty { return kept }
        let new = UUID().uuidString
        return write(new) ? new : nil
    }
}
