import Foundation

/// Which books get their words made while the phone charges, and in what order.
public enum ChargerQueue {
    /// Books in progress, most recently played first: played, not finished, and with audio.
    public static func books(_ books: [Book]) -> [UUID] {
        books.filter { $0.lastPlayed != nil && !$0.finished && !$0.files.isEmpty }
            .sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
            .map(\.id)
    }
}

/// What the phone says about its power. `unknown` is the state before it has said.
public enum ChargerPower: Sendable { case unknown, unplugged, charging, full }

/// When the charger may make words, and when it must stop.
public enum ChargerGate {
    /// Why making should end now, or nil to carry on. Unknown power is not unplugged: it is only not known yet.
    /// The charger takes the open book too while it is not playing, so only playing, or a book opened after the run began, ends it.
    public static func stopReason(power: ChargerPower, playing: Bool, openedSince: Bool) -> String? {
        if power == .unplugged { return "power removed" }
        if playing { return "book playing" }
        if openedSince { return "book opened" }
        return nil
    }

    /// Whether a run may begin: on a charger that is known to be one, with nothing playing.
    public static func mayStart(power: ChargerPower, playing: Bool) -> Bool {
        (power == .charging || power == .full) && stopReason(power: power, playing: playing, openedSince: false) == nil
    }
}
