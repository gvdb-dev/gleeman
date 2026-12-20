import Foundation
import Testing
@testable import GleemanKit

struct TimeLimitTests {
    @Test func workThatFinishesInTimeGivesItsAnswer() async throws {
        #expect(try await withTimeLimit(2) { "Walden" } == "Walden")
    }

    @Test func workThatNeverFinishesIsGivenUpOn() async {
        let began = Date.now
        await #expect(throws: TimedOut.self) {
            // It does not answer being cancelled either, as a stalled transcriber does not.
            try await withTimeLimit(0.2) { await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in } }
        }
        // It is given up on at all. With the whole suite running, this waits its turn for half a minute.
        #expect(Date.now.timeIntervalSince(began) < 120)
    }

    @Test func workThatFailsSaysWhy() async {
        await #expect(throws: ZipFailure.self) { try await withTimeLimit(2) { throw ZipFailure("no") } }
    }

    @Test func aBookPlaceRangeIsCutAtTheJoinsBetweenFiles() {
        let book = Book(title: "Walden", author: "", narrator: "", files: [BookFile(name: "one.mp3", duration: 100, fingerprint: "a"), BookFile(name: "two.mp3", duration: 50, fingerprint: "b")], chapters: [Chapter(title: "", start: 0)], hasCover: false)
        #expect(book.stretches(of: 20...60) == [Book.Stretch(file: 0, from: 20, to: 60)])
        #expect(book.stretches(of: 90...120) == [Book.Stretch(file: 0, from: 90, to: 100), Book.Stretch(file: 1, from: 0, to: 20)])
        #expect(book.stretches(of: 140...900) == [Book.Stretch(file: 1, from: 40, to: 50)])
        #expect(book.stretches(of: 200...300).isEmpty)
    }

    @Test func workThatHangsOnceIsTriedAgainAndSaysSo() async throws {
        let tries = Counter(), gaveUp = Counter()
        let answer = try await twice(giveUpAfter: 0.2, gaveUp: { gaveUp.add() }) { () async throws -> Int in
            if tries.add() == 1 { try await Task.sleep(for: .seconds(30)) }
            return 7
        }
        #expect(answer == 7 && tries.count == 2 && gaveUp.count == 1)
    }

    /// Work that stops the moment it is cancelled still ran out of time: it was not called off. Many times, since it can only just
    /// answer first.
    @Test func runningOutOfTimeIsSaidAsSuch() async {
        var wrong = 0
        for _ in 0..<500 {
            do {
                try await withTimeLimit(0.0005) {
                    while !Task.isCancelled {}
                    throw CancellationError()
                }
            } catch is TimedOut {} catch { wrong += 1 }
        }
        #expect(wrong == 0)
    }

    @Test func workThatAnswersInTimeIsDoneOnce() async throws {
        let tries = Counter(), gaveUp = Counter()
        let answer = try await twice(giveUpAfter: 5, gaveUp: { gaveUp.add() }) { () async throws -> Int in tries.add() }
        #expect(answer == 1 && tries.count == 1 && gaveUp.count == 0)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    @discardableResult func add() -> Int { lock.withLock { value += 1; return value } }
}
