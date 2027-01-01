import Foundation
import Synchronization

/// One making of a book's story: half a minute and more of work on a long book, much of it the same names compared over and over.
/// While it runs, what was compared is remembered, and behind a locked screen it rests longer than it works: iOS ends an app that
/// works more than 80% of a minute there, and the sound and the words are made at the same time.
/// What `run` is given is done on a thread of its own, so a rest holds nothing else up.
public final class StoryWork: Sendable {
    @TaskLocal static var current: StoryWork?

    /// How long it works between rests, in seconds of work, and how much of the time it may work.
    static let stretch = 0.5, share = 0.4
    /// More than any book's names need. Past it, what was remembered is let go.
    private static let most = 200_000

    private struct Two: Hashable { var a: String, b: String }
    private struct Memory {
        var same: [Two: Bool] = [:], ends: [String: String] = [:], skeletons: [String: String] = [:]
        var since: Double?
        var rested = 0.0
    }

    private let memory = Mutex(Memory())
    private let mayRest: @Sendable () -> Bool, worked: @Sendable () -> Double, sleep: @Sendable (Double) -> Void

    /// `mayRest` is false while the app is in front, where the listener may be waiting. `worked` is the work done so far, in seconds.
    init(mayRest: @escaping @Sendable () -> Bool, worked: @escaping @Sendable () -> Double = StoryWork.threadTime,
         sleep: @escaping @Sendable (Double) -> Void = { Thread.sleep(forTimeInterval: $0) }) {
        self.mayRest = mayRest
        self.worked = worked
        self.sleep = sleep
    }

    /// Does this with rests, and says how many seconds it worked and rested.
    public static func run<Made: Sendable>(mayRest: @escaping @Sendable () -> Bool, _ make: @escaping @Sendable () -> Made) async -> (made: Made, worked: Double, rested: Double) {
        await withCheckedContinuation { done in
            DispatchQueue(label: "story").async {
                let work = StoryWork(mayRest: mayRest), began = threadTime()
                let made = $current.withValue(work) { make() }
                done.resume(returning: (made, threadTime() - began, work.rested))
            }
        }
    }

    /// The seconds this thread has worked, rests and waits left out.
    static func threadTime() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }

    /// How long it has rested, in seconds.
    var rested: Double { memory.withLock { $0.rested } }

    /// Called often, wherever the work is: rests when it has worked long enough.
    func breathe() {
        let now = worked(), may = mayRest()
        let rest = memory.withLock { m -> Double? in
            guard may, let since = m.since else { m.since = now; return nil }
            guard now - since >= Self.stretch else { return nil }
            m.since = nil
            let rest = (now - since) * (1 - Self.share) / Self.share
            m.rested += rest
            return rest
        }
        if let rest { sleep(rest) }
    }

    func same(_ a: String, _ b: String, _ find: () -> Bool) -> Bool {
        let key = Two(a: a, b: b)
        if let known = memory.withLock({ $0.same[key] }) { return known }
        breathe()
        let found = find()
        memory.withLock { if $0.same.count >= Self.most { $0.same = [:] }; $0.same[key] = found }
        return found
    }

    func end(_ n: String, _ find: () -> String) -> String { kept(\.ends, n, find) }
    func skeleton(_ n: String, _ find: () -> String) -> String { kept(\.skeletons, n, find) }

    private func kept(_ which: WritableKeyPath<Memory, [String: String]>, _ n: String, _ find: () -> String) -> String {
        if let known = memory.withLock({ $0[keyPath: which][n] }) { return known }
        let found = find()
        memory.withLock { if $0[keyPath: which].count >= Self.most { $0[keyPath: which] = [:] }; $0[keyPath: which][n] = found }
        return found
    }
}
