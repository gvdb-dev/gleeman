import Compression
import Foundation

/// Why an archive could not be read.
public struct ZipFailure: Error, Equatable, CustomStringConvertible {
    public var description: String

    public init(_ description: String) { self.description = description }
}

/// A zip archive, only read. Enough of the format for an EPUB: entries kept as they are or deflated.
/// Archives over 4 GB and locked entries are refused.
public struct ZipFile: Sendable {
    private struct Entry: Sendable {
        var method: Int
        var packed: Int
        var size: Int
        var header: Int
    }

    private let bytes: Data
    private let entries: [String: Entry]
    /// The entries in the order the archive lists them, folders left out.
    public let names: [String]

    /// Reads the archive's list of entries.
    public init(_ url: URL) throws {
        guard let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) else { throw ZipFailure("The file cannot be opened.") }
        self.bytes = bytes
        // The list is found from the end of the file, behind a comment of at most 65,535 bytes.
        var end = bytes.count - 22
        while end >= 0, end >= bytes.count - 22 - 65535, Self.number(bytes, end, 4) != 0x0605_4B50 { end -= 1 }
        guard end >= 0, Self.number(bytes, end, 4) == 0x0605_4B50 else { throw ZipFailure("This is not a zip file.") }
        let count = Self.number(bytes, end + 10, 2)
        var at = Self.number(bytes, end + 16, 4), names: [String] = [], entries: [String: Entry] = [:]
        guard count != 0xFFFF, at != 0xFFFF_FFFF else { throw ZipFailure("The file is too large to read.") }
        for _ in 0..<count {
            guard at + 46 <= bytes.count, Self.number(bytes, at, 4) == 0x0201_4B50 else { throw ZipFailure("The zip file is damaged.") }
            let name = Self.number(bytes, at + 28, 2), extra = Self.number(bytes, at + 30, 2), comment = Self.number(bytes, at + 32, 2)
            guard at + 46 + name <= bytes.count else { throw ZipFailure("The zip file is damaged.") }
            let text = String(decoding: bytes.subdata(in: at + 46..<at + 46 + name), as: UTF8.self)
            if !text.hasSuffix("/") {
                guard Self.number(bytes, at + 8, 2) & 1 == 0 else { throw ZipFailure("The file is locked.") }
                names.append(text)
                entries[text] = Entry(method: Self.number(bytes, at + 10, 2), packed: Self.number(bytes, at + 20, 4), size: Self.number(bytes, at + 24, 4), header: Self.number(bytes, at + 42, 4))
            }
            at += 46 + name + extra + comment
        }
        self.names = names
        self.entries = entries
    }

    /// The most one entry may unpack to.
    public static let largest = 32_000_000

    /// One entry, unpacked.
    public func data(_ name: String) throws -> Data {
        guard let entry = entries[name] else { throw ZipFailure("\(name) is not in the file.") }
        guard entry.header + 30 <= bytes.count, Self.number(bytes, entry.header, 4) == 0x0403_4B50 else { throw ZipFailure("The zip file is damaged.") }
        let start = entry.header + 30 + Self.number(bytes, entry.header + 26, 2) + Self.number(bytes, entry.header + 28, 2)
        guard start + entry.packed <= bytes.count else { throw ZipFailure("The zip file is damaged.") }
        // What the file says of itself. No page of a book is this large; a file made to fill the memory is.
        guard entry.size <= Self.largest, entry.packed <= Self.largest else { throw ZipFailure("\(name) is too large to be part of a book.") }
        let packed = bytes.subdata(in: start..<start + entry.packed)
        switch entry.method {
        case 0: return packed
        case 8:
            guard entry.size > 0 else { return Data() }
            var out = Data(count: entry.size)
            let written = out.withUnsafeMutableBytes { target in
                packed.withUnsafeBytes { source in
                    compression_decode_buffer(target.bindMemory(to: UInt8.self).baseAddress!, entry.size, source.bindMemory(to: UInt8.self).baseAddress!, packed.count, nil, COMPRESSION_ZLIB)
                }
            }
            guard written == entry.size else { throw ZipFailure("\(name) cannot be unpacked.") }
            return out
        default: throw ZipFailure("\(name) is packed in a way Gleeman cannot read.")
        }
    }

    /// A little-endian number of `length` bytes.
    private static func number(_ bytes: Data, _ at: Int, _ length: Int) -> Int {
        guard at >= 0, at + length <= bytes.count else { return -1 }
        return (0..<length).reduce(0) { $0 | Int(bytes[bytes.startIndex + at + $1]) << (8 * $1) }
    }
}
