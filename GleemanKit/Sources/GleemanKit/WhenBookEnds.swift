import Foundation

/// What happens when a book has played to its end: the listener's choice in Settings.
public enum WhenBookEnds: String, CaseIterable, Sendable {
    case stop, series, everything

    /// Stop, until the listener chooses.
    public init(saved: String?) { self = saved.flatMap(WhenBookEnds.init) ?? .stop }

    public var name: String {
        switch self {
        case .stop: "Stop"
        case .series: "Play the rest of the series"
        case .everything: "Play everything"
        }
    }

    /// As short as the row in Settings needs it.
    public var short: String {
        switch self {
        case .stop: "Stop"
        case .series: "Play series"
        case .everything: "Play everything"
        }
    }
}

/// The book to play when `book` ends. With everything, a series goes in order, then the next series by name, then the books on
/// their own by title, and round to those before. Finished books, the sample, and those in `leaving` (which cannot be played) are passed over.
public func nextToPlay(after book: Book, in books: [Book], _ choice: WhenBookEnds, leaving: Set<UUID>) -> Book? {
    let may = books.filter { $0.id == book.id || !leaving.contains($0.id) }
    switch choice {
    case .stop: return nil
    case .series: return next(after: book, in: may)
    case .everything:
        let groups = allSeries(books), inSeries = Set(groups.keys)
        let series = groups.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }.flatMap(\.value)
        let alone = books.filter { !inSeries.contains(seriesKey($0.series ?? "")) }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let all = series + alone
        guard let at = all.firstIndex(where: { $0.id == book.id }) else { return nil }
        return (all[(at + 1)...] + all[..<at]).first { !$0.finished && $0.sample != true && !leaving.contains($0.id) }
    }
}

/// The few seconds between one book and the next, and what a press does in them.
public struct CountToNext: Equatable, Sendable {
    /// `opening`: the count is over, and the next book is on its way. It may have to be copied to this phone first.
    public enum Phase: Sendable { case idle, counting, opening, stayed }
    /// Play, or the one button that is both play and pause.
    public enum Press: Sendable { case play, toggle }
    /// `wait`: it is on its way already, so there is nothing more to do. `pass`: the press is not for the next book.
    public enum Answer: Sendable { case start, stay, wait, pass }

    public private(set) var phase = Phase.idle
    public init() {}

    public mutating func begin() { phase = .counting }
    public mutating func forget() { phase = .idle }

    /// The next book is only offered: it could not be opened, or may not be fetched just now.
    public mutating func offer() { phase = .stayed }

    /// Stops the count, or the opening after it, and says whether there was one. The next book is still offered.
    public mutating func stay() -> Bool {
        guard phase == .counting || phase == .opening else { return false }
        phase = .stayed
        return true
    }

    /// The count is over: true if the next book is to start.
    public mutating func ranOut() -> Bool {
        guard phase == .counting else { return false }
        phase = .opening
        return true
    }

    /// While counting, Play starts the next book at once and the one button stops it. After staying, either goes on.
    public mutating func pressed(_ press: Press) -> Answer {
        switch (phase, press) {
        case (.idle, _): return .pass
        case (.counting, .toggle), (.opening, .toggle): phase = .stayed; return .stay
        case (.opening, .play): return .wait
        case (.counting, .play), (.stayed, _): phase = .opening; return .start
        }
    }
}
