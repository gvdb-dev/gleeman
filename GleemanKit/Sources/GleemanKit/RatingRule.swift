import Foundation

/// Whether someone has had enough use of Gleeman to be asked for a rating. Whether now is a good moment is the app's to say.
public enum RatingRule {
    static let marksNeeded = 3
    static let daysNeeded = 3
    static let apart: TimeInterval = 60 * 86_400

    /// - Parameters:
    ///   - heardOut: a book of one's own has played to its end since the last time of asking.
    ///   - since: when this phone first ran a version that asks.
    public static func mayAsk(marks: [Mark], days: [String: TimeDay], books: [Book], heardOut: Bool, since: Date,
                              lastAsked: Date?, lastVersion: String?, version: String, now: Date) -> Bool {
        guard now.timeIntervalSince(since) >= 86_400, version != lastVersion else { return false }
        if let lastAsked, now.timeIntervalSince(lastAsked) < apart { return false }
        if heardOut { return true }
        let sample = Set(books.filter { $0.sample == true }.map(\.id))
        guard marks.count(where: { $0.binned == nil && !sample.contains($0.book) }) >= marksNeeded else { return false }
        // A minute of one's own books makes a day of listening.
        return days.values.count { day in day.books.filter { !sample.contains($0.key) }.values.reduce(0, +) >= 60 } >= daysNeeded
    }
}
