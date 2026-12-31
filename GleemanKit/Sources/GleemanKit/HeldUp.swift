import Foundation

/// How long a thread took to answer, and what it did meanwhile. For the detailed log: a late answer alone does not say
/// whether the app was too busy, waited for the iPhone, or was put to sleep by it.
public struct HeldUp: Sendable, Equatable {
    public let seconds: Double
    /// How long the thread itself was at work in that time.
    public let worked: Double
    /// How much of that time the rest of the app was running.
    public let awake: Double

    public init(seconds: Double, worked: Double, awake: Double) { (self.seconds, self.worked, self.awake) = (seconds, worked, awake) }

    public var kind: String { worked >= seconds / 2 ? "busy" : awake >= seconds / 2 ? "waiting" : "asleep" }

    /// What the thread says when it comes to answer: how long it has been at work since it began, and when that was.
    /// The time is taken there, so a wait for a thread to carry the answer back is not counted.
    public struct Answer: Sendable {
        public let worked: Double, at: ContinuousClock.Instant
        public static func now() -> Answer { Answer(worked: Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9, at: .now) }
    }

    /// `answer` is `Answer.now()`, called on the thread. `since` is what it said the last time.
    public static func ask(since: Answer, _ answer: @Sendable () async -> Answer) async -> (held: HeldUp, answer: Answer) {
        let running = Running(), asked = ContinuousClock.now
        running.start()
        let now = await answer()
        let seconds = max(0, (now.at - asked) / .seconds(1))
        return (HeldUp(seconds: seconds, worked: min(seconds, max(0, now.worked - since.worked)), awake: min(seconds, running.stop())), now)
    }
}

/// Counts the time the app is let run, on a queue of its own.
private final class Running: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "held up", qos: .userInitiated)
    private let timer = DispatchSource.makeTimerSource(queue: queue)
    /// Used on the queue only.
    private var awake = 0.0, last = ContinuousClock.now

    func start() {
        // A longer gap than this between two looks is time in which nothing ran.
        timer.setEventHandler { [self] in count() }
        timer.schedule(deadline: .now() + 0.05, repeating: 0.05)
        timer.activate()
    }

    private func count() {
        let now = ContinuousClock.now
        awake += min(0.15, (now - last) / .seconds(1))
        last = now
    }

    func stop() -> Double {
        timer.cancel()
        return Self.queue.sync { count(); return awake }
    }
}
