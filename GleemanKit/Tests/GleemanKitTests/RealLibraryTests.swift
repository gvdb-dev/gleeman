import Foundation
import Testing
@testable import GleemanKit

/// The reader held against the bytes of real files, read here without the system or the reader. The folder is only read.
/// GLEEMAN_LIBRARY=~/VoxCarrelLibrary swift test --filter RealLibraryTests
@Suite(.enabled(if: ProcessInfo.processInfo.environment["GLEEMAN_LIBRARY"] != nil)) struct RealLibraryTests {
    private struct Box { var kind: String, body: Range<Int> }

    private static func number(_ data: Data, _ at: Int, _ count: Int) -> Int { (0..<count).reduce(0) { $0 << 8 | Int(data[data.startIndex + at + $1]) } }

    private static func boxes(_ data: Data, _ range: Range<Int>) -> [Box] {
        var at = range.lowerBound, all: [Box] = []
        while at + 8 <= range.upperBound {
            var size = number(data, at, 4), head = 8
            if size == 1, at + 16 <= range.upperBound { (size, head) = (number(data, at + 8, 8), 16) } else if size == 0 { size = range.upperBound - at }
            guard size >= head, at + size <= range.upperBound else { break }
            all.append(Box(kind: String(decoding: (at + 4..<at + 8).map { data[data.startIndex + $0] }, as: UTF8.self), body: at + head..<at + size))
            at += size
        }
        return all
    }

    /// The chapters by the file's own index: the track the sound points to, else only how many Nero's list has. An MP3's by its frames, also only how many.
    private static func chapters(_ url: URL) throws -> (count: Int, all: [RawChapter]) {
        let file = try FileHandle(forReadingFrom: url), end = Int(try file.seekToEnd())
        defer { try? file.close() }
        func bytes(_ at: Int, _ count: Int) throws -> Data { try file.seek(toOffset: UInt64(at)); return try file.read(upToCount: count) ?? Data() }
        if url.pathExtension.lowercased() == "mp3" {
            let head = try bytes(0, 10)
            guard head.starts(with: Data("ID3".utf8)) else { return (0, []) }
            let tag = try bytes(10, (6..<10).reduce(0) { $0 << 7 | Int(head[$1]) }), mark = Data("CHAP".utf8)
            var count = 0, from = tag.startIndex
            while let found = tag.range(of: mark, in: from..<tag.endIndex) { (count, from) = (count + 1, found.upperBound) }
            return (count, [])
        }
        var at = 0, moov = Data()
        while at + 16 <= end, moov.isEmpty {
            let head = try bytes(at, 16)
            var size = number(head, 0, 4), skip = 8
            if size == 1 { (size, skip) = (number(head, 8, 8), 16) } else if size == 0 { size = end - at }
            guard size >= 8 else { return (0, []) }
            if head[4..<8] == Data("moov".utf8) { moov = try bytes(at + skip, size - skip) }
            at += size
        }
        func inside(_ range: Range<Int>, _ path: String...) -> Range<Int>? {
            path.reduce(range) { range, kind in range.flatMap { boxes(moov, $0).first { $0.kind == kind }?.body } }
        }
        let tracks = boxes(moov, 0..<moov.count).filter { $0.kind == "trak" }.map(\.body)
        for track in tracks {
            guard let points = inside(track, "tref", "chap") else { continue }
            let wanted = stride(from: points.lowerBound, to: points.upperBound - 3, by: 4).map { number(moov, $0, 4) }
            for other in tracks {
                guard let about = inside(other, "tkhd"), let kind = inside(other, "mdia", "hdlr"), let table = inside(other, "mdia", "minf", "stbl"), let clock = inside(other, "mdia", "mdhd"),
                      let sizes = inside(table, "stsz"), let times = inside(table, "stts"), let runs = inside(table, "stsc"), let places = inside(table, "stco") ?? inside(table, "co64") else { continue }
                let id = number(moov, about.lowerBound + (moov[moov.startIndex + about.lowerBound] == 1 ? 20 : 12), 4)
                let handler = String(decoding: moov[moov.startIndex + kind.lowerBound + 8..<moov.startIndex + kind.lowerBound + 12], as: UTF8.self)
                if wanted.contains(id), ["text", "sbtl"].contains(handler) {
                    let count = number(moov, sizes.lowerBound + 8, 4), same = number(moov, sizes.lowerBound + 4, 4), wide = inside(table, "stco") == nil ? 8 : 4
                    let scale = Double(number(moov, clock.lowerBound + (moov[moov.startIndex + clock.lowerBound] == 1 ? 20 : 12), 4))
                    var starts: [Int] = [], now = 0
                    for run in 0..<number(moov, times.lowerBound + 4, 4) {
                        for _ in 0..<number(moov, times.lowerBound + 8 + run * 8, 4) { starts.append(now); now += number(moov, times.lowerBound + 12 + run * 8, 4) }
                    }
                    var found: [RawChapter] = [], run = 0
                    let runCount = number(moov, runs.lowerBound + 4, 4)
                    for piece in 0..<number(moov, places.lowerBound + 4, 4) {
                        while run + 1 < runCount, number(moov, runs.lowerBound + 8 + (run + 1) * 12, 4) <= piece + 1 { run += 1 }
                        var at = number(moov, places.lowerBound + 8 + piece * wide, wide)
                        for _ in 0..<number(moov, runs.lowerBound + 12 + run * 12, 4) where found.count < count {
                            let size = same > 0 ? same : number(moov, sizes.lowerBound + 12 + found.count * 4, 4), sample = try bytes(at, size), letters = sample.dropFirst(2).prefix(number(sample, 0, 2))
                            let title = letters.starts(with: [0xFE, 0xFF]) || letters.starts(with: [0xFF, 0xFE]) ? String(data: letters, encoding: .utf16) : String(data: letters, encoding: .utf8)
                            found.append(RawChapter(title: title, start: Double(starts[found.count]) / scale))
                            at += size
                        }
                    }
                    return (count, found)
                }
            }
        }
        return (inside(0..<moov.count, "udta", "chpl").map { Int(moov[moov.startIndex + $0.lowerBound + 8]) } ?? 0, [])
    }

    @Test func everyFileHasTheChaptersItSays() async throws {
        let root = URL(filePath: ProcessInfo.processInfo.environment["GLEEMAN_LIBRARY"] ?? "/")
        let files = try FileManager.default.subpathsOfDirectory(atPath: root.path).filter(FileChapters.canHave).sorted().map { root.appending(path: $0) }
        try #require(!files.isEmpty)
        var one = 0, all = 0, short = 0, held = 0, clock = Duration.zero
        for url in files {
            let (theirs, listed) = try Self.chapters(url)
            let found = try await AVBookReader().read(url)
            let only = ContinuousClock.now
            let again = try await AVBookReader().chapters(of: url)
            clock += ContinuousClock.now - only
            #expect(again == found.chapters)
            #expect(found.chapters.map(\.start) == found.chapters.map(\.start).sorted())
            let ours = tidy(found.chapters, duration: found.duration, bookTitle: "").count
            // The system leaves out a last chapter with no length.
            if ours != theirs, max(1, theirs) != ours { short += 1; print("REAL \(url.lastPathComponent): \(ours), the file says \(theirs)") }
            #expect(abs(ours - max(1, theirs)) <= 1, "\(url.lastPathComponent)")
            for (our, their) in zip(found.chapters, listed) {
                held += 1
                #expect((our.title ?? "") == (their.title ?? "") && abs(our.start - their.start) < 0.05, "\(url.lastPathComponent): \(our), the file says \(their)")
            }
            if ours < 2 { one += 1 }
            all += ours
        }
        print("REAL \(files.count) files, \(all) chapters, \(held) with title and start held against the file, \(one) with one chapter, \(short) differ by one; chapters alone took \(clock)")
    }
}
