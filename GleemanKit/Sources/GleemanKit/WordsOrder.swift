import Foundation

/// In what order the words of a book are made from its audio: what the listener marked, then what was listened to,
/// then the rest from where the book is up to, wrapping round to the start. Off the charger only the first two are made:
/// the rest waits for the charger, unless the listener asked for the whole book.
public enum WordsOrder {
    /// The most seconds of a book made in one go.
    public static let longest = 300.0
    /// Gaps shorter than this between made stretches are rounding, and are not made again.
    static let slack = 0.5
    /// Off the charger, the least of a stretch still being listened to that is made in one go, unless it reaches its piece's end.
    public static let followShortest = 60.0

    /// The next stretch to make words for: at most 300 s, inside one chapter, on the same grid of pieces a chapter is cut into,
    /// and overlapping nothing in `made`. Nil when every second of the book is made.
    /// `marks` and `listened` are in book seconds; `place` is where the book is now. `charging` says the phone is on its charger,
    /// and `asked` that the listener pressed "Make the words": with neither, nil once the marks and what was listened to are made.
    /// `reading` says the words are open: the piece at the place comes next after the marks, and the one after it once the place
    /// is within five minutes of it, so there are words where the listener looks, ahead of what was heard.
    public static func next(duration: Double, chapters: [Chapter], made: [ClosedRange<Double>], marks: [ClosedRange<Double>], listened: Listened, place: Double,
                            charging: Bool = true, asked: Bool = false, reading: Bool = false) -> ClosedRange<Double>? {
        guard duration.isFinite, duration > 0 else { return nil }
        let done = merged(made, slack: slack), grid = grid(chapters: chapters, duration: duration)
        func stretch(from range: ClosedRange<Double>) -> ClosedRange<Double>? {
            firstOpen(in: range, made: done, duration: duration).flatMap { piece(holding: $0, grid: grid, made: done) }
        }
        for mark in marks.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let found = stretch(from: mark) { return found }
        }
        let at = min(max(0, place.isFinite ? place : 0), duration)
        if reading, let found = stretch(from: at...min(duration, at + longest)) { return found }
        let rest = charging || asked
        for heard in listened.stretches {
            guard let found = stretch(from: heard) else { continue }
            if rest { return found }
            // Off the charger nothing outside what was heard is made: the piece is cut back to the stretch. The stretch still
            // growing at the place waits until a minute of it is open, or it reaches the piece's end, so the pieces are not slivers.
            let cut = max(found.lowerBound, heard.lowerBound)...max(max(found.lowerBound, heard.lowerBound), min(found.upperBound, heard.upperBound))
            guard cut.upperBound - cut.lowerBound > slack else { continue }
            let live = heard.upperBound >= place - slack, short = cut.upperBound < found.upperBound - slack
            if live, short, cut.upperBound - cut.lowerBound < followShortest { continue }
            return cut
        }
        guard rest else { return nil }
        return stretch(from: at...duration) ?? stretch(from: 0...at)
    }

    /// The chapters as stretches of the book, one for each, in the order given.
    public static func chapterRanges(chapters: [Chapter], duration: Double) -> [ClosedRange<Double>] {
        chapters.indices.map { index in
            let start = chapters[index].start
            return start...max(start, index + 1 < chapters.count ? chapters[index + 1].start : duration)
        }
    }

    /// Every piece a book is cut into: each chapter in steps of 300 s from its start, and what comes before the first chapter the same.
    public static func grid(chapters: [Chapter], duration: Double) -> [ClosedRange<Double>] {
        var spans = chapterRanges(chapters: chapters, duration: duration)
        if let first = chapters.map(\.start).min(), first > 0 { spans.append(0...first) }
        if chapters.isEmpty { spans = [0...max(0, duration)] }
        return spans.sorted { $0.lowerBound < $1.lowerBound }.flatMap { ReadAlongOrder.pieces(of: $0, length: longest) }
    }

    /// Stretches sorted and joined where they touch, or are `slack` apart.
    static func merged(_ stretches: [ClosedRange<Double>], slack: Double = 0) -> [ClosedRange<Double>] {
        var result: [ClosedRange<Double>] = []
        for stretch in stretches.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = result.last, stretch.lowerBound <= last.upperBound + slack {
                result[result.count - 1] = last.lowerBound...max(last.upperBound, stretch.upperBound)
            } else {
                result.append(stretch)
            }
        }
        return result
    }

    /// The first second at or after the start of `range`, and not past its end, that is not made. Nil when there is none.
    private static func firstOpen(in range: ClosedRange<Double>, made: [ClosedRange<Double>], duration: Double) -> Double? {
        var time = max(0, range.lowerBound)
        let end = min(range.upperBound, duration)
        for stretch in made where stretch.lowerBound <= time && time < stretch.upperBound { time = stretch.upperBound }
        let inside = range.lowerBound == range.upperBound ? time <= end : time < end
        return time < duration - slack && inside ? time : nil
    }

    /// The piece that holds `time`, cut back to start after what is made before it and to end before what is made after it.
    private static func piece(holding time: Double, grid: [ClosedRange<Double>], made: [ClosedRange<Double>]) -> ClosedRange<Double>? {
        guard let cell = grid.first(where: { $0.contains(time) && time < $0.upperBound }) ?? grid.last(where: { $0.lowerBound <= time }) else { return nil }
        let start = max(cell.lowerBound, made.last { $0.upperBound <= time }?.upperBound ?? cell.lowerBound)
        let end = min(cell.upperBound, made.first { $0.lowerBound > time }?.lowerBound ?? cell.upperBound)
        return end > start ? start...end : nil
    }
}
