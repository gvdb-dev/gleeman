import Foundation
import Testing
@testable import GleemanKit

/// Packed by VoxCarrel's own code (`BookWords.packed`): two files, the second 60.5 seconds in.
private let fromVoxCarrel = Data(base64Encoded: "ZU7RCoMwDPyVkecirVNxvm0wxr5gDzJG0aiFmop2kyH++1IfBmOhaZLeXa4L1FCUeyn+zl1Ar2s8eihULrdIpYCJ6UpKoRLOXIo45sxYwDVjgGWsKOHWIYGA3TVc8+g8hsZ3W2mctW421IZh0C1OEXfnypHr3xHwjsZYDFYLGHJQQKKYUD9H7Y0jKDIZpav4gvEPeJArb3jxvwUgtYaQOXoYbPC2rtI2PCA9LidYPw==")!

private func packed(_ object: [String: Any]) throws -> Data {
    try (JSONSerialization.data(withJSONObject: object) as NSData).compressed(using: .zlib) as Data
}

private func book(_ durations: [Double]) -> Book {
    Book(
        title: "Walden", author: "Henry David Thoreau", narrator: "",
        files: durations.enumerated().map { BookFile(name: "\($0.offset + 1).mp3", duration: $0.element, fingerprint: "f\($0.offset)") },
        chapters: [Chapter(title: "Walden", start: 0)], hasCover: false)
}

struct MacWordsTests {
    /// A small answer can unpack to more than the phone has.
    @Test func wordsThatUnpackToFarTooMuchAreRefused() throws {
        let small = try (Data(count: 5_000_000) as NSData).compressed(using: .zlib) as Data
        #expect(small.count < 20_000)
        #expect(try MacWords.unpacked(small).count == 5_000_000)
        #expect(throws: (any Error).self) { try MacWords.unpacked(small, largest: 1_000_000) }
    }

    @Test func theMacsPackedWordsAreRead() throws {
        let words = try MacWords.read(fromVoxCarrel)
        // The Mac's words carry their own spaces; Gleeman's do not.
        #expect(words.words.map(\.text) == ["When", "I", "wrote", "the", "following", "pages.", "Economy."])
        #expect(words.words.first?.start == 1.0)
        #expect(abs((words.words.last?.start ?? 0) - 61.0) < 0.001)
        #expect(words.files == [MacWords.File(ino: "41", duration: 60.5), MacWords.File(ino: "42", duration: 90)])
        #expect(words.engine == "apple" && words.locale == "en_GB")
        #expect(words.madeAt == Date(timeIntervalSince1970: 1_800_000_050))
    }

    @Test func aBodyCutShortIsRefused() {
        #expect(throws: (any Error).self) { try MacWords.read(fromVoxCarrel.prefix(40)) }
        #expect(throws: (any Error).self) { try MacWords.read(Data()) }
    }

    @Test func aVersionNotKnownIsRefused() throws {
        let later = try packed(["v": 2, "engine": "apple", "locale": "en_GB", "madeAt": 0, "files": [] as [Any], "t": [] as [Any], "s": [] as [Any], "d": [] as [Any]])
        #expect(throws: (any Error).self) { try MacWords.read(later) }
        let uneven = try packed(["v": 1, "engine": "apple", "locale": "en_GB", "madeAt": 0, "files": [] as [Any], "t": ["a"], "s": [] as [Any], "d": [] as [Any]])
        #expect(throws: (any Error).self) { try MacWords.read(uneven) }
    }

    @Test func aBookFromThisMacFits() throws {
        let words = try MacWords.read(fromVoxCarrel)
        #expect(words.fits(book([150.5]), fromThisMac: true))
    }

    @Test func aTwinWithTheSameFilesFitsAndOneWithOtherFilesDoesNot() throws {
        let words = try MacWords.read(fromVoxCarrel)
        #expect(words.fits(book([60.7, 89.9]), fromThisMac: false))
        #expect(!words.fits(book([61.2, 90]), fromThisMac: false))
        #expect(!words.fits(book([150.5]), fromThisMac: false))
    }

    @Test func wordsFromTheMacMakeAWholeBooksHeardWords() throws {
        let heard = HeardWords(mac: try MacWords.read(fromVoxCarrel), chapters: 3)
        #expect(heard.done == [0, 1, 2])
        #expect(heard.words.count == 7 && !heard.paused)
        #expect(BookText(heard: heard.words).text.hasPrefix("When I wrote the following pages."))
    }

    @Test func wordsThatAreOnlySpaceAreLeftOut() throws {
        let data = try packed(["v": 1, "engine": "apple", "locale": "en_GB", "madeAt": 0, "files": [["ino": "1", "duration": 10]], "t": ["Walden", " ", " Pond."], "s": [0, 50, 100], "d": [40, 10, 40]])
        #expect(try MacWords.read(data).words.map(\.text) == ["Walden", "Pond."])
    }

    @Test func whereTheWordsCameFromIsKept() throws {
        let folder = URL.temporaryDirectory.appending(path: "mac-words-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var heard = HeardWords(mac: try MacWords.read(fromVoxCarrel), chapters: 1)
        heard.from = "Studio Mac"
        let file = folder.appending(path: HeardWords.fileName)
        try heard.write(to: file)
        #expect(HeardWords.read(file)?.from == "Studio Mac")
        #expect(HeardWords().from == nil)
    }
}
