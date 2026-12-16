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

    /// Counts everything before `place` as listened, the first time a book is opened with no record. Later calls do nothing.
    public mutating func firstOpen(at place: Double) {
        guard !opened else { return }
        opened = true
        add(from: 0, to: place)
    }

    public static func read(_ url: URL) -> Listened? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Listened.self, from: data)
    }

    public func write(to url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}
