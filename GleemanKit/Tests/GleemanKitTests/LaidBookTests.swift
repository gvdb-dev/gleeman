import AVFoundation
import Foundation
import Testing
@testable import GleemanKit

struct LaidBookTests {
    /// Three files of two seconds. Those in `damaged` are there, and hold no sound.
    private func book(damaged: Set<Int>) throws -> (book: Book, folder: URL) {
        let folder = try emptyFolder(), names = ["1.m4a", "2.m4a", "3.m4a"]
        for (index, name) in names.enumerated() {
            if damaged.contains(index) { try Data("no sound".utf8).write(to: folder.appending(path: name)) } else { _ = try makeTone(seconds: 2, in: folder, name: name) }
        }
        return (Book(title: "T", author: "", narrator: "", files: names.map { BookFile(name: $0, duration: 2, fingerprint: $0) }, chapters: [Chapter(title: "T", start: 0)], hasCover: false), folder)
    }
    private func near(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 0.05 } ?? false }

    @Test func aWholeBookIsLaidAsItIs() async throws {
        let (book, folder) = try book(damaged: []), laid = try #require(await LaidBook.lay(book, in: folder, without: nil))
        #expect(laid.map == nil && laid.unread.isEmpty && near(laid.seconds, 6))
    }

    /// What comes after a part that cannot be read keeps its time in the book.
    @Test(arguments: [false, true]) func aPartThatCannotBeReadMovesNoOther(cutting: Bool) async throws {
        let (book, folder) = try book(damaged: [1]), cuts = cutting ? PauseCuts(files: book.files, cuts: [4.5...5]) : nil
        let laid = try #require(await LaidBook.lay(book, in: folder, without: cuts)), map = try #require(laid.map)
        #expect(laid.unread == [1])
        #expect(near(map.book(1), 1) && near(map.book(2.3), 4.3), "the third part begins at four seconds, as it always did")
        #expect(near(map.played(4.3), 2.3))
        #expect(near(map.played(3), 2), "a place in the part that is left out goes on after it")
        #expect(near(laid.whole.duration.seconds, cutting ? 3.5 : 4))
    }

    /// Only a pause that was shortened counts as heard on the way past it.
    @Test func aPartThatCannotBeReadIsNotHeard() async throws {
        let (book, folder) = try book(damaged: [1]), cuts = PauseCuts(files: book.files, cuts: [1...1.5, 4.5...5])
        let map = try #require(await LaidBook.lay(book, in: folder, without: cuts)?.map)
        #expect(near(map.shortened(from: 0.8, to: 1.7), 0.5))
        #expect(near(map.shortened(from: 1.9, to: 4.2), 0), "two seconds that were never played")
        #expect(near(map.shortened(from: 0.5, to: 5.5), 1))
        #expect(map.shortened(from: 3, to: 1) == 0)
        var heard: [ClosedRange<Double>] = [0...1.9]
        hear(24, in: &heard, leftOut: 0)
        #expect(heard.count == 2)
    }

    @Test func aBookThatBeginsWithOneStartsWhereItCanBeHeard() async throws {
        let (book, folder) = try book(damaged: [0]), map = try #require(await LaidBook.lay(book, in: folder, without: nil)?.map)
        #expect(near(map.book(0), 2) && near(map.played(0), 0) && near(map.played(5), 3))
    }

    @Test func aBookOfWhichNothingCanBeReadIsNotLaid() async throws {
        let (book, folder) = try book(damaged: [0, 1, 2])
        #expect(await LaidBook.lay(book, in: folder, without: nil) == nil)
    }
}
