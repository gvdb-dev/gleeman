import Testing
@testable import GleemanKit

/// Which rows and columns of a small copy of a cover hold a picture, as the app measures them.
private func busy(_ range: Range<Int>) -> [Bool] { (0..<64).map(range.contains) }
private let all = busy(0..<64)

@Suite struct CoverTrimTests {
    @Test func barsAtBothSidesAreRemoved() {
        let trim = coverTrim(rows: all, columns: busy(12..<52))
        #expect(trim?.columns == 13...50)
        #expect(trim?.rows == 0...63)
    }

    @Test func barsAboveAndBelowAreRemoved() {
        let trim = coverTrim(rows: busy(10..<54), columns: all)
        #expect(trim?.rows == 11...52)
        #expect(trim?.columns == 0...63)
    }

    @Test func aPlainTopAboveTheTitleIsKept() {
        // A cover whose top is one colour down to its title, with a picture to the bottom edge.
        #expect(coverTrim(rows: busy(8..<64), columns: all) == nil)
    }

    @Test func aPlainCoverWithItsTitleInTheMiddleIsKept() {
        #expect(coverTrim(rows: busy(20..<44), columns: busy(10..<54)) == nil)
    }

    @Test func barsOfVeryDifferentWidthsAreKept() {
        #expect(coverTrim(rows: all, columns: busy(3..<40)) == nil)
    }

    @Test func thinBarsAreNotWorthRemoving() {
        #expect(coverTrim(rows: all, columns: busy(2..<62)) == nil)
    }

    @Test func aCoverIsNeverCutToASliver() {
        #expect(coverTrim(rows: all, columns: busy(26..<38)) == nil)
    }

    @Test func aSingleLineBetweenBarsIsKept() {
        #expect(coverTrim(rows: all, columns: busy(31..<33)) == nil)
    }

    @Test func anEmptyCoverIsKept() {
        #expect(coverTrim(rows: busy(0..<0), columns: busy(0..<0)) == nil)
    }
}
