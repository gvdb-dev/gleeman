import Foundation

/// The work took longer than it was given.
public struct TimedOut: Error, Equatable {
    public init() {}
}

/// Does some work, and gives up on it after a number of seconds, even when the work does not answer being cancelled.
/// Work that is given up on is cancelled and left behind.
public func withTimeLimit<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    let answer = Answer<T>()
    let working = Task {
        do { answer.give(.success(try await work())) } catch { answer.give(.failure(error)) }
    }
    let limit = Task {
        try? await Task.sleep(for: .seconds(seconds))
        guard !Task.isCancelled else { return }
        // The answer first: cancelled work that stops at once would otherwise answer before it, as if it had been called off.
        answer.give(.failure(TimedOut()))
        working.cancel()
    }
    defer { limit.cancel() }
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { answer.wait($0) }
    } onCancel: {
        working.cancel()
        answer.give(.failure(CancellationError()))
    }
}

/// Does some work with a time limit, and once more when the limit ran out the first time. `gaveUp` is told each time it did.
public func twice<T: Sendable>(giveUpAfter seconds: Double, gaveUp: @escaping @Sendable () -> Void = {}, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    do {
        return try await withTimeLimit(seconds, work)
    } catch is TimedOut {
        gaveUp()
        do { return try await withTimeLimit(seconds, work) } catch let late as TimedOut {
            gaveUp()
            throw late
        }
    }
}

/// The first answer given is the one that counts.
private final class Answer<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: CheckedContinuation<T, Error>?
    private var given: Result<T, Error>?
    private var done = false

    func wait(_ continuation: CheckedContinuation<T, Error>) {
        lock.lock()
        if let given, !done {
            done = true
            lock.unlock()
            continuation.resume(with: given)
        } else {
            waiting = continuation
            lock.unlock()
        }
    }

    func give(_ result: Result<T, Error>) {
        lock.lock()
        guard given == nil else { return lock.unlock() }
        given = result
        let continuation = waiting
        waiting = nil
        if continuation != nil { done = true }
        lock.unlock()
        continuation?.resume(with: result)
    }
}

extension Book {
    /// Part of one file, in seconds from the start of that file.
    public struct Stretch: Equatable, Sendable {
        public var file: Int
        public var from: Double
        public var to: Double

        public init(file: Int, from: Double, to: Double) {
            self.file = file
            self.from = from
            self.to = to
        }
    }

    /// A stretch of the book, as the parts of its files that hold it.
    public func stretches(of range: ClosedRange<Double>) -> [Stretch] { Self.stretches(of: range, in: files) }

    /// A stretch of a book made of these files, as the parts of the files that hold it.
    public static func stretches(of range: ClosedRange<Double>, in files: [BookFile]) -> [Stretch] {
        var found: [Stretch] = [], start = 0.0
        for (index, file) in files.enumerated() {
            let from = max(range.lowerBound, start), to = min(range.upperBound, start + file.duration)
            if to > from { found.append(Stretch(file: index, from: from - start, to: to - start)) }
            start += file.duration
        }
        return found
    }
}
