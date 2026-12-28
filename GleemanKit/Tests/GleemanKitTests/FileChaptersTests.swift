import Foundation
import Testing
@testable import GleemanKit

/// The chapters of a file, whatever language they say they are in.
@Suite struct FileChaptersTests {
    private let names = ["Opening", "One", "Two", "Three"]
    private let folder: URL

    init() throws { folder = try emptyFolder() }

    @Test(arguments: ["eng", "und", "mis", "nld"]) func inAnyLanguage(language: String) async throws {
        let found = try await AVBookReader().read(makeChaptered(names, language: language, in: folder))
        #expect(found.chapters.map(\.title) == names)
        #expect(found.chapters.map(\.start) == [0, 2, 4, 6])
    }

    /// The system reads no chapters in an MP3.
    @Test(arguments: [(3, 0), (3, 1), (4, 1), (4, 3)] as [(UInt8, UInt8)]) func inAnMP3(version: UInt8, encoding: UInt8) async throws {
        let names = ["Opening", "Café", "Two", "Three"]
        let found = try await AVBookReader().read(makeChapteredMP3(names, version: version, encoding: encoding, cover: 300_000, in: folder))
        #expect(found.title == "Emma")
        #expect(found.chapters.map(\.title) == names)
        #expect(found.chapters.map(\.start) == [0, 2, 4, 6])
    }

    /// ffmpeg writes the sizes of these as an older kind of tag has them, which shows from 128 bytes on.
    @Test func asFFmpegWritesThem() async throws {
        let names = (1...30).map { "Chapter \($0)" + ($0 == 7 ? String(repeating: ", in which more happens", count: 9) : "") }
        let found = try await AVBookReader().read(makeChapteredMP3(names, every: 250, likeFFmpeg: true, in: folder))
        #expect(found.chapters.map(\.title) == names)
    }

    @Test func aBrokenTagKeepsWhatItHad() async throws {
        #expect(try await AVBookReader().read(makeChapteredMP3(names, broken: true, in: folder)).chapters.map(\.title) == names)
    }

    /// Whatever is cut short or changed in a tag, nothing goes wrong.
    @Test func aDamagedTagIsNoTrouble() throws {
        for version in [3, 4] as [UInt8] {
            let whole = try Data(contentsOf: makeChapteredMP3(names, version: version, encoding: 1, in: folder)).prefix(900)
            let url = folder.appending(path: "damaged.mp3")
            for at in 0..<whole.count {
                try whole.prefix(at).write(to: url)
                _ = try ID3Chapters.read(url)
                for byte in [0, 127, 255] as [UInt8] {
                    var changed = Data(whole)
                    changed[at] = byte
                    try changed.write(to: url)
                    _ = try ID3Chapters.read(url)
                }
            }
        }
    }

    @Test func aFileWithNoneHasNone() async throws {
        #expect(try await AVBookReader().read(makeTone(seconds: 1, in: folder)).chapters.isEmpty)
        #expect(try await AVBookReader().read(makeMP3(["TALB": "Emma"], in: folder)).chapters.isEmpty)
        await #expect(throws: (any Error).self) { try await AVBookReader().chapters(of: folder.appending(path: "none.mp3")) }
        await #expect(throws: (any Error).self) { try await AVBookReader().chapters(of: folder.appending(path: "none.m4b")) }
    }

    /// Parts of one book, each with chapters of its own, are one book with all of them.
    @Test func partsStayTogether() async throws {
        var urls: [URL] = []
        for part in 1...2 { urls.append(try await makeChaptered(["\(part)a", "\(part)b"], language: "und", in: folder, name: "Disc \(part).m4b")) }
        #expect(Parts.groups(urls.map { Part(name: $0.lastPathComponent) }).count == 1)
        let book = try await Importer(library: Library(folder: emptyFolder()), reader: AVBookReader(precise: true)).add(together: urls, move: false)
        #expect(book.files.count == 2)
        #expect(book.chapters.map(\.title) == ["1a", "1b", "2a", "2b"])
    }
}
