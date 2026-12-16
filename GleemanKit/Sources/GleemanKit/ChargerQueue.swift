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
