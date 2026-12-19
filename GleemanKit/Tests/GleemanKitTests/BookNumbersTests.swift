import AVFoundation
import Foundation
import Testing
@testable import GleemanKit

@Suite struct NumbersInFilesTests {
    /// A second of silence as an MP3, with the tags given.
    private func mp3(_ tags: [String: String]) throws -> URL {
        func size(_ count: Int) -> [UInt8] { [UInt8(count >> 24 & 255), UInt8(count >> 16 & 255), UInt8(count >> 8 & 255), UInt8(count & 255)] }
        var frames = Data()
        for (name, value) in tags {
            let body = [0] + Array(name.utf8) + [0] + Array(value.utf8)
            frames += Data("TXXX".utf8) + Data(size(body.count)) + Data([0, 0]) + Data(body)
        }
        let count = frames.count
        var file = Data("ID3".utf8) + Data([3, 0, 0, UInt8(count >> 21 & 127), UInt8(count >> 14 & 127), UInt8(count >> 7 & 127), UInt8(count & 127)]) + frames
        for _ in 0..<40 { file += Data([0xFF, 0xFB, 0x90, 0x00]) + Data(count: 413) }
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mp3")
        try file.write(to: url)
        return url
    }

    /// A moment of silence as an M4B, with the tags VoxCarrel writes.
    private func m4b(_ tags: [String: String]) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).m4a")
        let writer = try AVAssetWriter(outputURL: url, fileType: .m4a), format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1])
        writer.metadata = tags.map { name, value in
            let item = AVMutableMetadataItem()
            item.identifier = AVMetadataIdentifier("itlk/com.apple.iTunes.\(name)")
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            item.value = value as NSString
            return item
        }
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        let frames = 22050
        var block: CMBlockBuffer?, sample: CMSampleBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: frames * 4, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: frames * 4, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: block!, offsetIntoDestination: 0, dataLength: frames * 4)
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: format.formatDescription, sampleCount: frames, presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &sample)
        input.append(sample!)
        input.markAsFinished()
        await writer.finishWriting()
        return url
    }

    @Test func anM4BSaysItsNumbers() async throws {
        let url = try await m4b(["ISBN": "978-0-14-143958-7", "ASIN": "B002RI9176"])
        #expect(try await AVBookReader().read(url).numbers == BookNumbers(isbn: "9780141439587", asin: "B002RI9176"))
    }
    @Test func anMP3SaysItsNumbers() async throws {
        let url = try mp3(["ISBN": "9780141439587", "ASIN": "B002RI9176"])
        #expect(try await AVBookReader().read(url).numbers == BookNumbers(isbn: "9780141439587", asin: "B002RI9176"))
    }
    @Test func anM4BSaysWhatItIsAbout() async throws {
        #expect(await BookAbout.said(byFile: try await m4b(["DESCRIPTION": "An island bookkeeper."])) == "An island bookkeeper.")
    }
    @Test func anMP3SaysWhatItIsAbout() async throws {
        #expect(await BookAbout.said(byFile: try mp3(["Description": "An island bookkeeper."])) == "An island bookkeeper.")
    }
    @Test func aFileWithNoneHasNone() async throws {
        #expect(try await AVBookReader().read(mp3(["MOOD": "calm"])).numbers == nil)
    }
}

@Suite struct NotingNumbersTests {
    @Test func manyAreNotedWithOneSaveAndNothingNewSavesNothing() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), library = try Library(folder: folder)
        let books = (0..<3).map { Book(title: "Book \($0)", author: "", narrator: "", files: [BookFile(name: "a", duration: 1, fingerprint: "\($0)")], chapters: [], hasCover: false) }
        for book in books { try await library.add(book) }
        let numbers = BookNumbers(isbn: "9780141439587", asin: nil)!, all = Dictionary(uniqueKeysWithValues: books.prefix(2).map { ($0.id, numbers) })
        try await library.note(all)
        #expect(await library.books().map(\.numbers) == [numbers, numbers, nil])
        let file = folder.appending(path: "library.json")
        try FileManager.default.removeItem(at: file)
        try await library.note(all)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}

@Suite struct NumbersFromTheMacTests {
    private let list = Data(#"""
    {"results":[{"id":"12","media":{"duration":300,"numTracks":1,"metadata":{"title":"Emma","authorName":"Jane Austen","isbn":"9780141439587","asin":null}}},
                {"id":"13","media":{"duration":300,"numTracks":1,"metadata":{"title":"Walden","authorName":"Henry David Thoreau","isbn":null,"asin":null}}}]}
    """#.utf8)

    @Test func theListsNumbersComeWithTheBook() throws {
        let listed = try Shelf.books(inList: list)
        #expect(listed.map(\.numbers) == [BookNumbers(isbn: "9780141439587", asin: nil), nil])
        #expect(Shelf.book(for: listed[0], connection: UUID(), id: UUID()).numbers?.isbn == "9780141439587")
    }
    @Test func anOlderLibraryStillOpens() throws {
        let book = Book(title: "Emma", author: "Jane Austen", narrator: "", files: [], chapters: [], hasCover: false)
        let data = try JSONEncoder().encode(book)
        #expect(!String(decoding: data, as: UTF8.self).contains("numbers"))
        #expect(try JSONDecoder().decode(Book.self, from: data) == book)
    }
    @Test func filesJoinedKeepTheNumberTheyShareAndPartsHaveNone() {
        func part(_ isbn: String) -> Book {
            var one = Book(title: "Emma", author: "Jane Austen", narrator: "", files: [BookFile(name: "a.mp3", duration: 100, fingerprint: UUID().uuidString)], chapters: [Chapter(title: "Emma", start: 0)], hasCover: false)
            one.numbers = BookNumbers(isbn: isbn, asin: nil)
            return one
        }
        let whole = Joining.join([part("9780141439587"), part("9780141439587")], id: UUID())
        #expect(whole.numbers?.isbn == "9780141439587")
        #expect(Joining.join([part("9780141439587"), part("9780141439549")], id: UUID()).numbers == nil)
        #expect(Joining.split(whole, ids: [UUID(), UUID()]).allSatisfy { $0.numbers == nil })
    }
}
