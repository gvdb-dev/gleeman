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

/// What the open book's own making does when the book is opened, or when the phone says whether it can turn speech into words.
public enum OpenBookWords {
    public enum Action: Equatable, Sendable {
        /// Its words were begun: carry on with them.
        case carryOn
        /// A book in progress whose words were never begun: begin with what was heard.
        case begin
        /// It could be begun, but whether the phone can listen is not known yet: begin when it is.
        case waitForTranscriber
        case nothing
    }

    public static func action(hasWords: Bool, played: Bool, finished: Bool, transcriberKnown: Bool, canListen: Bool) -> Action {
        if hasWords { return .carryOn }
        guard played, !finished else { return .nothing }
        if canListen { return .begin }
        return transcriberKnown ? .nothing : .waitForTranscriber
    }
}
