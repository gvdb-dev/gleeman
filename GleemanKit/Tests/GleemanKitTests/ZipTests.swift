import Foundation
import Testing
@testable import GleemanKit

/// Makes an archive with the Mac's own zip, so the reader is tested against a real one.
func makeZip(_ files: [(name: String, data: Data, stored: Bool)]) throws -> URL {
    let folder = URL.temporaryDirectory.appending(path: "zip-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let archive = folder.appending(path: "made.zip")
    for file in files {
        let url = folder.appending(path: file.name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try file.data.write(to: url)
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = folder
        zip.arguments = ["-q", "-X", file.stored ? "-0" : "-9", "made.zip", file.name]
        try zip.run()
        zip.waitUntilExit()
    }
    return archive
}

struct ZipTests {
    private let long = Data(String(repeating: "I went to the woods because I wished to live deliberately. ", count: 3500).utf8)

    private func archive() throws -> URL {
        try makeZip([("mimetype", Data("application/epub+zip".utf8), true), ("OEBPS/long.txt", long, false), ("OEBPS/text/one.txt", Data("Solitude".utf8), false)])
    }

    @Test func aZipListsItsEntries() throws {
        #expect(try ZipFile(archive()).names == ["mimetype", "OEBPS/long.txt", "OEBPS/text/one.txt"])
    }

    @Test func aStoredEntryReadsBack() throws {
        #expect(try ZipFile(archive()).data("mimetype") == Data("application/epub+zip".utf8))
    }

    @Test func aDeflatedEntryReadsBack() throws {
        #expect(long.count > 200_000)
        #expect(try ZipFile(archive()).data("OEBPS/long.txt") == long)
    }

    @Test func aFileThatIsNotAZipSaysSo() throws {
        let plain = URL.temporaryDirectory.appending(path: "plain-\(UUID().uuidString).txt")
        try Data("Not an archive at all.".utf8).write(to: plain)
        #expect(throws: ZipFailure.self) { try ZipFile(plain) }
    }

    @Test func anEntryThatIsNotThereSaysSo() throws {
        let zip = try ZipFile(archive())
        #expect(throws: ZipFailure.self) { try zip.data("OEBPS/missing.txt") }
    }

    @Test func anEntryThatUnpacksToFarMoreThanABookIsRefused() throws {
        // A few kilobytes that say they are 40 MB: a file made to fill the phone's memory.
        let zip = try makeZip([("bomb.txt", Data(count: 40_000_000), false)])
        #expect(throws: ZipFailure.self) { try ZipFile(zip).data("bomb.txt") }
        let plain = try makeZip([("plain.txt", Data(count: 40_000_000), true)])
        #expect(throws: ZipFailure.self) { try ZipFile(plain).data("plain.txt") }
    }
}
