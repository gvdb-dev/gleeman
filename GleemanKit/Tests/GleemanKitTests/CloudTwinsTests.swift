import Foundation
import Testing
@testable import GleemanKit

struct CloudTwinsTests {
    private func find(_ mine: [CloudBook], _ theirs: [CloudBook]) async -> CloudTwins { await CloudTwins.find(mine, among: theirs, device: "me") }
    private func mine(_ title: String = "Emma", by author: String = "Jane Austen", length: Double = 36_000, prints: [String] = []) -> CloudBook { cloudBook(title, by: author, length: length, prints: prints, device: "me") }

    @Test func theSameFilesAreOneBookWhateverTheyAreCalled() async {
        let here = mine("Emma", prints: ["1", "2"]), there = cloudBook("Something else", by: "", length: 35_000, prints: ["1", "2"])
        let twins = await find([here], [there])
        #expect(twins.found[here.book!]?.map(\.records) == [[there.id]] && twins.homes[there.id] == here.book)
        #expect(await find([mine("A", prints: ["1", "2"])], [cloudBook("B", prints: ["2", "1"])]).found.isEmpty)
    }

    @Test func halfAPercentIsEnoughForAPlaceAndNotForAMark() async {
        let here = mine(), near = cloudBook(length: 36_000 * 1.004)
        let twins = await find([here], [near])
        #expect(twins.found[here.book!] != nil && twins.homes[near.id] == nil)
    }

    @Test(arguments: [(3.0, true), (3.1, false)]) func marksNeedTheLengthToThreeSeconds(off: Double, takes: Bool) async {
        let here = mine(), there = cloudBook(length: 36_000 + off)
        #expect((await find([here], [there]).homes[there.id] != nil) == takes)
    }

    @Test func aSubtitleOrAnAuthorCanBeMissing() async {
        let here = mine("Emma: A Novel"), there = cloudBook("Emma", by: "", length: 36_009)
        #expect(await find([here], [there]).found.count == 1)
        #expect(await find([here], [cloudBook("Emma", by: "", length: 36_011)]).found.isEmpty)
        #expect(await find([mine("Emma: One")], [cloudBook("Emma: Two", length: 36_001)]).found.isEmpty)
    }

    @Test func twoThatFitAreNeitherAndAreNamed() async {
        let twins = await find([mine(), mine()], [cloudBook()])
        #expect(twins.found.isEmpty && twins.doubtful == ["Emma"])
        let other = await find([mine()], [cloudBook(), cloudBook()])
        #expect(other.found.isEmpty && other.doubtful == ["Emma"] && other.homes.filter { !$0.key.hasPrefix("book-me-") }.isEmpty)
    }

    @Test func oneThatWasRemovedThereIsNoSecondOne() async {
        let here = mine(), old = cloudBook(removed: midday), new = cloudBook()
        let twins = await find([here], [old, new])
        #expect(twins.found[here.book!]?.map(\.records) == [[new.id]] && twins.doubtful.isEmpty)
        #expect(twins.homes[old.id] == here.book, "but marks made with it are still this book's")
    }

    @Test func theSameFilesTwiceOnOneDeviceAreOneBook() async {
        let here = mine(prints: ["1"]), one = cloudBook(prints: ["1"]), two = cloudBook(prints: ["1"])
        let twins = await find([here], [one, two])
        #expect(twins.found[here.book!]?.map { Set($0.records) } == [[one.id, two.id]] && twins.homes[one.id] == here.book && twins.homes[two.id] == here.book && twins.doubtful.isEmpty)
    }

    @Test func aDeviceThatWasSetUpAgainIsAnotherDevice() async {
        let here = mine(), twins = await find([here], [cloudBook(device: "old"), cloudBook(device: "new")])
        #expect(twins.found[here.book!]?.count == 2 && twins.doubtful.isEmpty)
    }

    @Test func myOwnBooksAreNoTwinsButTheirMarksAreMine() async {
        let here = mine(), before = mine()
        let twins = await find([here], [here, before])
        #expect(twins.found.isEmpty && twins.homes[here.id] == here.book)
        #expect(twins.homes[before.id] == here.book, "a book added again here is the one it was")
    }

    @Test func partOneIsNotPartTwo() async {
        #expect(await find([mine("Emma (1 of 5)")], [cloudBook("Emma (2 of 5)")]).found.isEmpty)
        #expect(await find([mine("Emma (1 of 5)")], [cloudBook("Emma (1 of 5)")]).found.count == 1)
    }

    @Test func aBookOfNoKnownLengthIsMatchedByItsFilesOnly() async {
        #expect(await find([mine(length: 0)], [cloudBook(length: 0)]).found.isEmpty)
    }

    @Test func aLargeLibraryIsQuick() async {
        let mine = (0..<5_000).map { self.mine("Book number \($0)", by: "Writer \($0 % 400)", length: 30_000 + Double($0)) }
        let theirs = (0..<5_000).map { cloudBook("Book number \($0)", by: "Writer \($0 % 400)", length: 30_000 + Double($0)) }
        let clock = ContinuousClock.now, twins = await find(mine, theirs)
        #expect(twins.found.count == 5_000 && twins.homes.count == 10_000)
        #expect(ContinuousClock.now - clock < .seconds(20), "a quarter of a second for each thousand, many times over")
    }
}
