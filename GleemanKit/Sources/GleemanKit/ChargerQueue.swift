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
    /// The open book's own making comes first, so it ends the charger's.
    public static func stopReason(power: ChargerPower, playing: Bool, openBookMaking: Bool) -> String? {
        if power == .unplugged { return "power removed" }
        if playing || openBookMaking { return "book opened" }
        return nil
    }

    /// Whether a run may begin: on a charger that is known to be one, with nothing playing and no open book being made.
    public static func mayStart(power: ChargerPower, playing: Bool, openBookMaking: Bool) -> Bool {
        (power == .charging || power == .full) && stopReason(power: power, playing: playing, openBookMaking: openBookMaking) == nil
    }
}
