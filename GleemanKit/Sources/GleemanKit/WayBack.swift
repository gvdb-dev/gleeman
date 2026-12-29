import Foundation

/// A place the listener can return to after a jump.
public struct WayBack: Hashable, Sendable {
    public let place: Double
    /// True when this undoes a return, so it leads forward again.
    public let forward: Bool

    public init(place: Double, forward: Bool) {
        self.place = place
        self.forward = forward
    }
}

/// Remembers the place before a big jump, or a run of them, for a short while.
public struct Jumps: Sendable {
    /// A move of more than this many seconds is a jump worth a way back.
    public static let big = 60.0
    /// How long the way back is offered, and how long with VoiceOver, where it has to be heard and then found.
    public static let usual = 10.0, spoken = 60.0

    /// How long the next one is offered.
    public var lasts = Jumps.usual

    private var kept: (way: WayBack, at: Date)?

    public init() {}

    /// Called for every move the listener makes. Small ones change nothing.
    /// A big one made while the way back still shows keeps the place the run started from, for ten more seconds.
    public mutating func moved(from: Double, to: Double, at now: Date) {
        guard abs(to - from) > Self.big else { return }
        var origin = from
        if let showing = offer(at: now), !showing.forward { origin = showing.place }
        kept = abs(to - origin) > Self.big ? (WayBack(place: origin, forward: false), now) : nil
    }

    /// The way back on offer, if there still is one.
    public func offer(at now: Date) -> WayBack? {
        guard let kept, now.timeIntervalSince(kept.at) < lasts else { return nil }
        return kept.way
    }

    /// Takes the offer and returns where to go. Going back offers the way forward once; going forward offers nothing.
    public mutating func take(from place: Double, at now: Date) -> Double? {
        guard let way = offer(at: now) else { return nil }
        kept = way.forward ? nil : (WayBack(place: place, forward: true), now)
        return way.place
    }

    /// The listener chose a place to go back to: the way forward to where they were is offered once, for ten seconds.
    public mutating func went(from: Double, to: Double, at now: Date) {
        kept = abs(to - from) > 0.5 ? (WayBack(place: from, forward: true), now) : nil
    }

    public mutating func forget() { kept = nil }
}

/// "Back to Sounds · 12:40": the chapter and the time within it. A book of one chapter gets the time alone.
public func wayBackWords(_ way: WayBack, chapters: [Chapter], bookTitle: String) -> String {
    let lead = way.forward ? "Forward to" : "Back to"
    guard !chapters.isEmpty else { return "\(lead) \(clockWords(way.place))" }
    let chapter = chapters[chapterIndex(at: way.place, in: chapters)]
    let time = clockWords(way.place - chapter.start)
    return chapters.count == 1 || chapter.title == bookTitle ? "\(lead) \(time)" : "\(lead) \(chapter.title) · \(time)"
}

/// 12:40, or 1:02:05.
public func clockWords(_ seconds: Double) -> String {
    let s = Int(told(seconds))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

/// Seconds that can be said: a file made elsewhere can hold any number.
func told(_ seconds: Double) -> Double { seconds.isNaN ? 0 : min(max(0, seconds), 1e9) }
