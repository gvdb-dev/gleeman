import Foundation

/// When the comeback card was last put away for each book: by play, by its close button, or by Previously played to the end.
/// A card put away after the pause that started a break stays away for the rest of that break.
public struct CardDismissals: Codable, Equatable, Sendable {
    public private(set) var at: [UUID: Date]

    public init(at: [UUID: Date] = [:]) {
        self.at = at
    }

    public mutating func dismiss(_ book: UUID, now: Date) {
        at[book] = now
    }

    /// True when the card for this break, the one that started with the pause at `pausedAt`, has been put away: at that
    /// pause or after it. A dismissal recorded at the pause itself covers that break and no later one.
    public func dismissed(_ book: UUID, pausedAt: Date) -> Bool {
        at[book].map { $0 >= pausedAt } ?? false
    }

    /// Books that are gone are let go of, so the record stays small.
    public mutating func keep(only books: Set<UUID>) {
        at = at.filter { books.contains($0.key) }
    }
}

/// "3 days away", for someone away a day or more. Nil under a day, and when how long is not known.
public func awayWords(_ away: Double?) -> String? {
    guard let away else { return nil }
    let days = Int(away / 86_400)
    guard days >= 1 else { return nil }
    return days == 1 ? "1 day away" : "\(days) days away"
}

/// How long since the pause that began a break: 0 while playing, nil when that pause is not known. A book whose place was
/// never saved with a time has the distant past for its pause, which is not a break of 739,000 days.
public func comebackAway(pausedAt: Date, now: Date, playing: Bool) -> Double? {
    if playing { return 0 }
    guard pausedAt > Date(timeIntervalSinceReferenceDate: 0) else { return nil }
    return max(0, now.timeIntervalSince(pausedAt))
}

/// A line cut from the front, so its end shows: the whole line when it fits, or "…" and as many of its last words as fit.
public func cutFromFront(_ line: String, fits: (String) -> Bool) -> String {
    if fits(line) { return line }
    let words = line.split(separator: " ")
    var low = 1, high = words.count - 1, best = words.last.map { "\u{2026}" + $0 } ?? line
    // The fewer words, the better it fits: find the most that still do.
    while low <= high {
        let mid = (low + high) / 2
        let tried = "\u{2026}" + words.suffix(mid).joined(separator: " ")
        if fits(tried) { best = tried; low = mid + 1 } else { high = mid - 1 }
    }
    return best
}
