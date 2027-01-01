import Foundation

/// The player's timeline: the chapter, or the whole book for a listener who chose that.
public struct PlayerLine: Equatable, Sendable {
    public let whole: Bool
    public let start: Double, end: Double
    /// Of the chapter playing, whichever is shown: a VoiceOver swipe goes by it.
    private let chapterLength: Double

    public init(whole: Bool, chapter: ClosedRange<Double>, length: Double) {
        self.whole = whole
        start = whole ? 0 : chapter.lowerBound
        end = whole ? max(0, length) : chapter.upperBound
        chapterLength = chapter.upperBound - chapter.lowerBound
    }

    public func fraction(of place: Double) -> Double {
        guard end > start, place.isFinite else { return 0 }
        return min(1, max(0, (place - start) / (end - start)))
    }

    public func place(at fraction: Double) -> Double { start + min(1, max(0, fraction)) * (end - start) }

    /// Whether a mark made here has its tick on this line.
    public func holds(_ place: Double) -> Bool { place >= start && place < end }

    /// Where one VoiceOver swipe goes. Nil when there is nowhere left to go.
    public func step(from place: Double, forward: Bool) -> Double? {
        guard whole else { return chapterStep(from: place, start: start, end: end, forward: forward) }
        let step = max(15, chapterLength / 20)
        let target = forward ? min(place + step, end - 1) : max(place - step, 0)
        return forward ? (target > place ? target : nil) : (target < place ? target : nil)
    }
}

/// "23% of the book".
public func bookPercentWords(_ fraction: Double) -> String {
    "\(fraction.isFinite ? Int(min(1, max(0, fraction)) * 100) : 0)% of the book"
}

/// What next or previous on a headset does.
public enum HeadsetPress: Equatable, Sendable { case chapter, skip, mark }

/// `marks`: next was chosen to make a mark. `skips`: both were chosen to skip seconds. CarPlay's buttons send the same presses, and keep changing chapter.
public func headsetPress(forward: Bool, marks: Bool, skips: Bool, carPlay: Bool) -> HeadsetPress {
    if forward, marks { return .mark }
    return skips && !carPlay ? .skip : .chapter
}
