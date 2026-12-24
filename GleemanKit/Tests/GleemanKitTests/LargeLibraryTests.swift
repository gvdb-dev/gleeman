import Foundation
import Testing
@testable import GleemanKit

/// Work that runs over a whole library, at the size of a large one.
@Suite(.serialized) struct LargeLibraryTests {
    private func book(_ title: String, _ author: String, _ duration: Double) -> Book {
        Book(title: title, author: author, narrator: "", files: [BookFile(name: "a.m4b", duration: duration, fingerprint: UUID().uuidString)], chapters: [], hasCover: false)
    }
    private func listed(_ id: Int, _ title: String, _ author: String, _ duration: Double) -> ShelfBook {
        ShelfBook(id: String(id), title: title, author: author, narrator: "", series: nil, seriesNumber: nil, duration: duration, size: nil)
    }

    @Test func manyBooksAreMatchedAsOneAtATimeIs() async {
        // Titles that repeat, authors either way round, and lengths that nearly fit.
        let there = (0..<120).map { listed($0, "Book \($0 % 40)", $0 % 3 == 0 ? "Austen, Jane" : "Jane Austen", 1000 + Double($0 % 7) * 400) }
        let here = (0..<90).map { book("book \($0 % 45)", "Jane Austen", 1000 + Double($0 % 5) * 400 + 2) }
        var taken: Set<String> = [], one: [UUID: String] = [:]
        for book in here {
            if let twin = Shelf.twin(of: book, in: there.filter { !taken.contains($0.id) }) { one[book.id] = twin.id; taken.insert(twin.id) }
        }
        #expect(!one.isEmpty && one.count < here.count)
        #expect(await Shelf.twins(of: here, in: there) == one)
    }

    @Test func matchingALargeLibraryAgainstALargeServerIsQuick() async {
        let there = (0..<5000).map { listed($0, "A title of some length, number \($0)", "Jane Austen", 30_000) }
        let here = (2500..<7500).map { book("A title of some length, number \($0)", "Austen, Jane", 30_000) }
        let began = ContinuousClock.now
        let found = await Shelf.twins(of: here, in: there)
        let took = ContinuousClock.now - began
        print("TIMED twins \(took)")
        #expect(found.count == 2500)
        #expect(took < .seconds(5))
    }

    @Test func findingOneBookAmongFiveThousandIsQuick() {
        let all = (0..<5000).map { ReadwiseBook(id: $0, title: "A title (Series, Book \($0 % 9)): number \($0)", author: "Jane Austen", shelf: "finished") }
        let began = ContinuousClock.now
        _ = ReadwiseBook.match(title: "Emma", author: "Jane Austen", in: all)
        let took = ContinuousClock.now - began
        print("TIMED match \(took)")
        #expect(took < .seconds(5))
    }
}
