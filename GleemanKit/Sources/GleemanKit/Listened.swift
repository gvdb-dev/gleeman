import Foundation

/// The stretches of a book that were actually listened to, kept in the book's folder and never pruned.
/// A jump or a skip leaves what it passed over out, so this is what makes "never past what was heard" possible.
public struct Listened: Codable, Equatable, Sendable {
    public static let fileName = "listened.json"
    /// Merged and sorted, in book seconds.
    public private(set) var stretches: [ClosedRange<Double>]
    /// True once what came before the first opening has been counted.
    private var opened: Bool

    public init() {
        stretches = []
        opened = false
    }

    /// Adds a stretch that was played from `from` to `to`. It joins any it touches.
    public mutating func add(from: Double, to: Double) {
        guard from.isFinite, to.isFinite, to > from else { return }
        var merged = from...to
        var kept: [ClosedRange<Double>] = []
        for stretch in stretches {
            if stretch.upperBound < merged.lowerBound || stretch.lowerBound > merged.upperBound {
                kept.append(stretch)
            } else {
                merged = min(stretch.lowerBound, merged.lowerBound)...max(stretch.upperBound, merged.upperBound)
            }
        }
        kept.append(merged)
        stretches = kept.sorted { $0.lowerBound < $1.lowerBound }
    }

    public func contains(_ t: Double) -> Bool { stretches.contains { $0.contains(t) } }

    /// What was listened to up to `place`: stretches cut at the place, and any that start after it left out.
    public func upTo(_ place: Double) -> [ClosedRange<Double>] {
        stretches.compactMap { stretch in
            stretch.lowerBound <= place ? stretch.lowerBound...min(stretch.upperBound, place) : nil
        }
    }

    /// The furthest on in the book that is known: what was heard, or the place when that is further.
    /// A look ahead shorter than a minute is not counted, nor is going back less than one.
    public func furthest(_ place: Double) -> Double {
        let end = stretches.last { $0.upperBound - $0.lowerBound >= MapDoor.skip }?.upperBound ?? place
        return end - place > MapDoor.skip ? end : place
    }

    /// Counts everything before `place` as listened, the first time a book is opened with no record. Later calls do nothing.
    public mutating func firstOpen(at place: Double) {
        guard !opened else { return }
        opened = true
        add(from: 0, to: place)
    }

    /// What was heard of books made into one: each with where it starts in the whole.
    public static func joined(_ parts: [(listened: Listened, offset: Double)]) -> Listened {
        var out = Listened()
        out.opened = true
        for part in parts { for s in part.listened.stretches { out.add(from: s.lowerBound + part.offset, to: s.upperBound + part.offset) } }
        return out
    }

    /// What was heard of one part of a book taken apart, from the part's own start.
    public func part(_ range: Range<Double>) -> Listened {
        var out = Listened()
        out.opened = true
        for s in stretches { out.add(from: max(s.lowerBound, range.lowerBound) - range.lowerBound, to: min(s.upperBound, range.upperBound) - range.lowerBound) }
        return out
    }

    public static func read(_ url: URL) -> Listened? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Listened.self, from: data)
    }

    public func write(to url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

/// Writes what was listened to, away from the screen's own work.
public actor ListenedStore {
    private var last: [URL: Int] = [:]

    public init() {}

    /// `turn` counts up with each save asked for: one that comes late never stands over a newer one.
    public func save(_ listened: Listened, to url: URL, turn: Int) throws {
        guard turn >= last[url] ?? turn else { return }
        last[url] = turn
        try listened.write(to: url)
    }
}

/// Follows one run of playing and says which spans were really played.
/// A time that is not one step on from the last is a jump, or a stale time from before one: it restarts the run and adds nothing.
public struct ListeningStretch: Equatable, Sendable {
    /// The most book seconds one tick may move, per second of playing speed.
    public static let stepPerSpeed = 1.5

    /// Where the run began or was last counted to; nil when no run is going.
    public private(set) var last: Double?

    public init() {}

    /// A run begins at `place`.
    public mutating func begin(at place: Double) { last = place }

    /// The player reached `time`. Returns the span just played, or nil when there is none to add.
    /// `leftOut` is how much of it was a pause that was shortened, which is no jump.
    public mutating func reached(_ time: Double, speed: Double, leftOut: Double = 0) -> ClosedRange<Double>? {
        guard let from = last else { return nil }
        last = time
        guard time.isFinite, from.isFinite, time > from, time - from - leftOut <= Self.stepPerSpeed * max(speed, 1) else { return nil }
        return from...time
    }

    /// The run ends at `place`. Returns the span not yet counted, or nil.
    public mutating func end(at place: Double, speed: Double) -> ClosedRange<Double>? {
        let span = reached(place, speed: speed)
        last = nil
        return span
    }
}
