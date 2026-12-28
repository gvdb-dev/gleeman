import Foundation
import Testing
@testable import GleemanKit

/// The series an MP3 names, as VoxCarrel and others write it.
@Suite struct SeriesInMP3Tests {
    @Test func theSeriesAndItsPartAreRead() async throws {
        let found = try await AVBookReader().read(makeMP3(["TXXX SERIES": "Slough House", "TXXX SERIES-PART": "2.5"], in: emptyFolder()))
        #expect(found.series == "Slough House")
        #expect(found.seriesNumber == 2.5)
    }

    @Test(arguments: [
        (["TXXX SERIES": "Slough House", "TXXX SERIES-PART": "2.5", "MVNM": "Slough House", "MVIN": "2.5", "GRP1": "Slough House #2.5"], "Slough House", 2.5),
        (["TXXX series": " Slough House ", "TXXX Series-Part": "2,5"], "Slough House", 2.5),
        (["MVNM": "Slough Höuse", "MVIN": "3/9"], "Slough Höuse", 3),
        (["GRP1": "Slough House #4"], "Slough House", 4),
        (["TIT1": "Slough House #5"], "Slough House", 5),
        (["TXXX SERIES": "Slough House"], "Slough House", nil),
        (["TIT1": "Crime Thrillers #4", "TXXX SERIES": "Slough House", "TXXX SERIES-PART": "3"], "Slough House", 3),
        (["TIT1": "Thriller", "GRP1": "Slough House #3"], "Slough House", 3),
        (["TIT1": "Slough House #3", "GRP1": "Thriller"], "Slough House", 3),
        (["TXXX SERIES": " ", "TXXX ASIN": "B002RI9176"], nil, nil),
        (["TALB": "Dead Lions"], nil, nil),
    ] as [([String: String], String?, Double?)]) func eachWayOfWritingIt(tags: [String: String], series: String?, number: Double?) async throws {
        let found = try await AVBookReader().read(makeMP3(tags, in: emptyFolder()))
        #expect(found.series == series)
        #expect(found.seriesNumber == number)
    }

    /// A number that cannot be kept in the library's file would stop the book from being added at all.
    @Test(arguments: ["nan", "inf", "1e300"]) func aNumberThatIsNoneIsLeftOut(part: String) async throws {
        let library = try Library(folder: emptyFolder())
        let book = try await Importer(library: library, reader: AVBookReader()).add(makeMP3(["TXXX SERIES": "Slough House", "TXXX SERIES-PART": part], in: emptyFolder()), move: false)
        #expect(book.series == "Slough House")
        #expect(book.seriesNumber == nil)
        #expect(seriesTags(["©grp": "Slough House #\(part)"]).number == nil)
    }

    /// Text as Windows programs write it, in two bytes a letter, and the older kinds.
    @Test func theTextOfAFrame() {
        #expect(AVBookReader.frameText(Data([1, 255, 254, 72, 0, 105, 0, 0, 0])) == "Hi")
        #expect(AVBookReader.frameText(Data([1, 254, 255, 0, 72, 0, 105])) == "Hi")
        #expect(AVBookReader.frameText(Data([2, 0, 72, 0, 105])) == "Hi")
        #expect(AVBookReader.frameText(Data([0, 72, 0xE9])) == "Hé")
        #expect(AVBookReader.frameText(Data([3, 72, 0xC3, 0xA9, 0])) == "Hé")
        for none in [[], [1], [3], [9, 72], [1, 255], [3, 0]] as [[UInt8]] { #expect(AVBookReader.frameText(Data(none)) == nil) }
    }
}
