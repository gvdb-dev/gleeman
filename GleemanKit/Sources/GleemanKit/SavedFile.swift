import Foundation

/// What reading a small saved file found.
public enum Saved<Value> {
    /// No file: start from nothing.
    case missing
    case kept(Value)
    /// The file is there but cannot be read now (the phone not yet unlocked, a disk error). Nothing may be written over it.
    case unreadable
}

extension Saved: Equatable where Value: Equatable {}
extension Saved: Sendable where Value: Sendable {}

/// Reads the small JSON files Gleeman keeps, so that a file that cannot be read is never written over with nothing.
public enum SavedFile {
    /// A file that reads but does not make sense is moved aside, kept beside it as "name.damaged-<time>", and counts as missing.
    public static func read<Value: Decodable>(_ type: Value.Type, from url: URL, decoder: JSONDecoder = JSONDecoder()) -> Saved<Value> {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url) else { return .unreadable }
        if let value = try? decoder.decode(Value.self, from: data) { return .kept(value) }
        let aside = url.deletingLastPathComponent().appending(path: url.lastPathComponent + ".damaged-\(Int(Date.now.timeIntervalSince1970))-\(UUID().uuidString.prefix(8))")
        do { try FileManager.default.moveItem(at: url, to: aside) } catch { return .unreadable }
        return .missing
    }
}

/// Said when a file that could not be read would have been written over.
public struct SavedFileUnreadable: Error, Equatable {
    public let name: String
    public init(_ url: URL) { name = url.lastPathComponent }
}
