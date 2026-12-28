import Foundation

/// Headphones that another device took while the book was paused, and that a press of Play brings back.
///
/// iOS stops a paused app, and tells it "headphones gone" only once it wakes: just after the Play that woke it.
/// The book still goes quiet then, so that nothing is heard aloud, and goes on when the headphones are back a moment later.
public struct HeadphonesBack: Sendable {
    public enum Answer: Sendable { case pause, playOn }

    private var press: Date?
    private var left: Date?
    /// News this soon after a press is of something from before it.
    static let justAfter = 3.0
    /// How long the headphones are waited for.
    static let wait = 6.0
    /// An interruption this soon after the news belongs to it.
    static let together = 2.0

    public init() {}

    public mutating func pressed(now: Date) {
        press = now
        left = nil
    }

    /// `private`: what is heard now goes to headphones, not aloud.
    public mutating func gone(now: Date, private heardAlone: Bool) -> Answer {
        let news = press.map { (0..<Self.justAfter).contains(now.timeIntervalSince($0)) } ?? false
        press = nil
        left = nil
        guard news else { return .pause }
        // They are back already: there is nothing to be quiet for.
        if heardAlone { return .playOn }
        left = now
        return .pause
    }

    /// Whether the book is to go on. Asked once.
    public mutating func routeChanged(now: Date, private heardAlone: Bool) -> Bool {
        guard let left else { return false }
        guard (0..<Self.wait).contains(now.timeIntervalSince(left)) else {
            self.left = nil
            return false
        }
        guard heardAlone else { return false }
        self.left = nil
        return true
    }

    /// A call, or another app's sound. One comes with the news too, and does not end the wait.
    public mutating func interrupted(now: Date) {
        if let left, now.timeIntervalSince(left) >= Self.together { self.left = nil }
    }

    /// The listener paused it, or it was let go of.
    public mutating func paused() {
        press = nil
        left = nil
    }
}
