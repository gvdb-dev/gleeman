import Foundation
import Testing
@testable import GleemanKit

private func book(_ title: String, _ series: String? = nil, _ number: Double? = nil, finished: Bool = false, played: Date? = nil) -> Book {
    Book(title: title, author: "A", narrator: "", series: series, seriesNumber: number, files: [], chapters: [Chapter(title: title, start: 0)],
         hasCover: false, lastPlayed: played, finished: finished)
}

@Suite struct SeriesTagTests {
    @Test func readsTheSeriesTagAndItsPart() {
        let found = seriesTags(["SERIES": "Barsetshire", "SERIES-PART": "6"])
        #expect(found.name == "Barsetshire")
        #expect(found.number == 6)
    }

    @Test func fallsBackToTheMovementTags() {
        let found = seriesTags(["©mvn": "Sherlock Holmes", "©mvi": "8"])
        #expect(found.name == "Sherlock Holmes")
        #expect(found.number == 8)
    }

    @Test func fallsBackToTheGroupingWithAHashNumber() {
        let found = seriesTags(["©grp": "Sherlock Holmes #2.5"])
        #expect(found.name == "Sherlock Holmes")
        #expect(found.number == 2.5)
    }

    @Test func aGroupingWithoutANumberIsNotASeries() {
        #expect(seriesTags(["©grp": "Thrillers"]).name == nil)
    }

    @Test func blankTagsAreNothing() {
        let found = seriesTags(["SERIES": "  ", "SERIES-PART": "x"])
        #expect(found.name == nil)
        #expect(found.number == nil)
    }
}

@Suite struct TagNameTests {
    @Test func tagNamesAreShortened() {
        #expect(AVBookReader.shortName("itlk/com.apple.iTunes.SERIES-PART") == "SERIES-PART")
        #expect(AVBookReader.shortName("itsk/%A9mvn") == "©mvn")
        #expect(AVBookReader.shortName("itsk/grup") == "©grp")
        #expect(AVBookReader.shortName("id3/TIT1") == "©grp")
        #expect(AVBookReader.shortName(nil) == nil)
    }
}

@Suite struct ShelfTests {
    @Test func twoBooksOfASeriesBecomeOneStackInOrder() {
        let items = shelf([book("Five", "Holmes", 5), book("Lone"), book("One", "Holmes", 1)])
        #expect(items.count == 2)
        guard case .series(let series) = items[0] else { Issue.record("not a stack"); return }
        #expect(series.name == "Holmes")
        #expect(series.books.map(\.title) == ["One", "Five"])
        guard case .book(let lone) = items[1] else { Issue.record("not a book"); return }
        #expect(lone.title == "Lone")
    }

    @Test func oneBookOfASeriesStaysABook() {
        let items = shelf([book("Six", "Barsetshire", 6)])
        guard case .book = items[0] else { Issue.record("a stack of one"); return }
    }

    @Test func seriesNamesMatchWhateverTheirCaseOrSpacing() {
        #expect(shelf([book("A", "Sherlock Holmes ", 1), book("B", "sherlock holmes", 2)]).count == 1)
    }

    @Test func booksWithoutANumberComeLastByTitle() {
        let items = shelf([book("Zed", "S"), book("Two", "S", 2), book("Alpha", "S")])
        guard case .series(let series) = items[0] else { Issue.record("not a stack"); return }
        #expect(series.books.map(\.title) == ["Two", "Alpha", "Zed"])
    }

    @Test func onTopIsTheBookLastPlayedAndNotFinished() {
        let series = Series(name: "S", books: [book("One", "S", 1, finished: true, played: .now), book("Two", "S", 2, played: .now.addingTimeInterval(-60)), book("Three", "S", 3)])
        #expect(series.top.title == "Two")
    }

    @Test func onTopIsTheFirstNotFinishedWhenNoneIsPlayed() {
        let series = Series(name: "S", books: [book("One", "S", 1, finished: true), book("Two", "S", 2), book("Three", "S", 3)])
        #expect(series.top.title == "Two")
    }

    @Test func onTopIsTheFirstWhenAllAreFinished() {
        let series = Series(name: "S", books: [book("One", "S", 1, finished: true), book("Two", "S", 2, finished: true)])
        #expect(series.top.title == "One")
    }

    @Test func missingNumbersBetweenTwoBooksAreListed() {
        let series = Series(name: "S", books: [book("Two", "S", 2), book("Five", "S", 5), book("Six", "S", 6)])
        #expect(series.missing(after: series.books[0]) == [3, 4])
        #expect(series.missing(after: series.books[1]) == [])
        #expect(series.missing(after: series.books[2]) == [])
    }

    @Test func aLongGapIsStillListedInFull() {
        let series = Series(name: "S", books: [book("Eight", "S", 8), book("TwentyFive", "S", 25)])
        #expect(series.missing(after: series.books[0]).count == 16)
    }

    @Test func gapWordsNameOneTwoOrARange() {
        #expect(gapWords([3]) == "Book 3 is not on this iPhone")
        #expect(gapWords([3, 4]) == "Books 3 and 4 are not on this iPhone")
        #expect(gapWords([9, 10, 11, 12]) == "Books 9 to 12 are not on this iPhone")
        #expect(gapWords([]) == nil)
    }

    @Test func theNextBookIsTheOneAfterItInTheSeries() {
        let all = [book("Five", "S", 5), book("Two", "S", 2), book("Other")]
        #expect(next(after: all[1], in: all)?.title == "Five")
        #expect(next(after: all[0], in: all) == nil)
        #expect(next(after: all[2], in: all) == nil)
    }

    @Test func theNextBookSkipsFinishedOnes() {
        let all = [book("One", "S", 1), book("Two", "S", 2, finished: true), book("Three", "S", 3)]
        #expect(next(after: all[0], in: all)?.title == "Three")
    }

    @Test func aBookNumberReadsWithoutAPointUnlessItHasOne() {
        #expect(numberWords(8) == "8")
        #expect(numberWords(2.5) == "2.5")
    }
}
