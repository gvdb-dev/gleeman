import Foundation

/// Says when something done over and over is due again, by the clock and not by what is played.
public struct Spaced: Sendable {
    private let every: Duration
    private var last: ContinuousClock.Instant?

    public init(every: Duration) { self.every = every }

    public mutating func isDue(at now: ContinuousClock.Instant) -> Bool {
        if let last, now - last < every { return false }
        last = now
        return true
    }
}

/// Does the same work for each item, a few at a time, and gives the results in the items' own order.
public func inOrder<Item: Sendable, Result: Sendable>(_ items: [Item], atMost: Int, _ work: @escaping @Sendable (Item) async -> Result) async -> [Result] {
    await withTaskGroup(of: (Int, Result).self) { group in
        var results = [Result?](repeating: nil, count: items.count), next = 0
        func begin() {
            guard next < items.count else { return }
            let index = next
            next += 1
            group.addTask { (index, await work(items[index])) }
        }
        for _ in 0..<max(1, atMost) { begin() }
        while let (index, result) = await group.next() {
            results[index] = result
            begin()
        }
        return results.compactMap { $0 }
    }
}
