import Foundation

/// What Previously plays: the replay range moved to real pauses at its two ends, as pieces of the book's files.
public struct ReplayCut: Equatable, Sendable {
    /// A stretch of one file, in that file's own seconds: `file`, `from` and `to`.
    public typealias Piece = Book.Stretch

    /// In book order. The pieces follow on from each other in the book, with nothing between them.
    public var pieces: [Piece]
    /// Seconds the sound takes to come up at the start, and to go at the end.
    public var fadeIn: Double
    public var fadeOut: Double
    /// Where the cut starts and ends, in book seconds.
    public var start: Double
    public var end: Double

    public init(pieces: [Piece], fadeIn: Double, fadeOut: Double, start: Double, end: Double) {
        self.pieces = pieces
        self.fadeIn = fadeIn
        self.fadeOut = fadeOut
        self.start = start
        self.end = end
    }

    /// How long the cut plays, in book seconds.
    public var length: Double { end - start }
}

/// The measured rule for cutting a replay (the research's montage render, round 18).
public enum ReplayRule {
    /// The start is looked for from this long before the range to this long after its start.
    public static let startWindow = (before: 0.8, after: 0.5)
    /// The end is looked for from this long before the place to this long after it.
    public static let endWindow = (before: 0.2, after: 2.0)
    /// Fades for plain narration, kept inside the pause.
    public static let fadeIn = 0.04, fadeOut = 0.12
    /// The shortest fades, for a cut with no pause to hide in.
    public static let shortestIn = 0.005, shortestOut = 0.01
    /// Fades for a book with music under the voice.
    public static let musicIn = 0.3, musicOut = 1.5
}

/// Moves the replay's ends to real pauses and splits it into the book's files. `pauses` are in book seconds, as found
/// around the two ends (a stretch of 20 ms stands for the quietest moment where no pause was found). The start is the
/// middle of the last pause before `range.lowerBound + 0.5`, and the end the middle of the first pause after the place
/// less 0.2 s that starts no later than 0.3 s past the place (its middle may be later, never past the place and 2 s), so
/// nothing after the place plays; without a pause the range's own end is used. When `startsAStretch`,
/// the range begins where listening began, and the cut never starts before it.
///
/// Plain narration: each fade (40 ms in, 120 ms out at most) fits in the part of its pause on the replay's side.
/// Music under the voice, as the research's bed path: the start is moved back by up to 0.3 s of pause before the cut and
/// fades in over that lead-in; the end is moved on by up to 1.5 s of pause after the cut (no further than 2 s past the
/// place) and fades out from 0.3 s before the cut, never from earlier than 0.3 s before the place. So no words before
/// the place fade much, and no unheard words play.
public func replayCut(_ range: ClosedRange<Double>, pauses: [ClosedRange<Double>], files: [BookFile], music: Bool,
                      startsAStretch: Bool = false) -> ReplayCut {
    let total = files.reduce(0) { $0 + $1.duration }
    let place = range.upperBound
    let sorted = pauses.sorted { $0.lowerBound < $1.lowerBound }

    // Each pause seen only within its window, as the research measured it.
    func clipped(_ pause: ClosedRange<Double>, to window: ClosedRange<Double>) -> ClosedRange<Double>? {
        let a = max(pause.lowerBound, window.lowerBound), b = min(pause.upperBound, window.upperBound)
        return a <= b ? a...b : nil
    }
    let startWindow = (range.lowerBound - ReplayRule.startWindow.before)...(range.lowerBound + ReplayRule.startWindow.after)
    let endWindow = (place - ReplayRule.endWindow.before)...(place + ReplayRule.endWindow.after)

    // Room is the quiet part of each pause: after the start cut and before the end cut on the replay's side,
    // before the start cut and after the end cut outside it.
    var start = range.lowerBound, roomIn = 0.0, roomBefore = 0.0
    if let pause = sorted.compactMap({ clipped($0, to: startWindow) }).last {
        start = (pause.lowerBound + pause.upperBound) / 2
        roomIn = pause.upperBound - start
        roomBefore = start - pause.lowerBound
    }
    if startsAStretch, start < range.lowerBound {
        roomIn -= range.lowerBound - start
        start = range.lowerBound
        roomBefore = 0
    }
    var end = place, roomOut = 0.0, roomAfter = 0.0
    // Nothing after the place plays: only a pause that starts by 0.3 s past the place can end the replay.
    let byThePlace = sorted.filter { $0.lowerBound <= place + ReplayRule.latestEndPause }
    if let pause = byThePlace.compactMap({ clipped($0, to: endWindow) }).first {
        end = (pause.lowerBound + pause.upperBound) / 2
        roomOut = end - pause.lowerBound
        roomAfter = pause.upperBound - end
    }
    start = min(max(0, start), total)
    end = min(max(start, end), total)

    var fadeIn: Double, fadeOut: Double
    if music {
        var head = min(ReplayRule.musicIn, roomBefore, start)
        if startsAStretch { head = min(head, max(0, start - range.lowerBound)) }
        let tail = max(0, min(ReplayRule.musicOut, roomAfter, place + ReplayRule.endWindow.after - end, total - end))
        let before = min(ReplayRule.musicIn, max(0, end - (place - ReplayRule.musicIn)), end - start)
        start -= head
        end += tail
        // Over the lead-in; with little or none, a short fade forward from the start, so the music never clicks in.
        fadeIn = max(head, min(ReplayRule.shortestIn, end - start))
        fadeOut = tail + before
    } else {
        let length = end - start
        fadeIn = min(ReplayRule.fadeIn, max(ReplayRule.shortestIn, roomIn))
        fadeOut = min(ReplayRule.fadeOut, max(ReplayRule.shortestOut, roomOut), length / 4)
    }
    return ReplayCut(pieces: Book.stretches(of: start...end, in: files), fadeIn: fadeIn, fadeOut: fadeOut, start: start, end: end)
}

/// The place while Previously plays. Previously has its own playhead, so stopping or finishing it always goes on from the
/// place the book had when it began.
public struct ReplayState: Equatable, Sendable {
    public let place: Double
    public private(set) var playing = false

    public init(place: Double) { self.place = place }

    public mutating func start() { playing = true }

    /// Stopped by the listener, or by something else: returns the place to go on from.
    public mutating func stop() -> Double {
        playing = false
        return place
    }

    /// Played to its end: returns the place to go on from.
    public mutating func finish() -> Double {
        playing = false
        return place
    }
}

/// The pauses around the two ends of a replay, in book seconds, for `replayCut`. It reads about a second and a half of
/// audio at each end, as the research did (0.8 s before to 0.5 s after the start; 0.2 s before to 2 s after the place),
/// and a few seconds of the replay's body for the level of the speech. Where a window has no pause, its quietest 20 ms
/// stands in for one. Nothing is found for an end whose audio cannot be read. Reads off the caller's actor.
@concurrent public func findReplayPauses(book: Book, folder: URL, range: ClosedRange<Double>) async -> [ClosedRange<Double>] {
    let files = book.files
    /// Mono samples between two book times, from the one file that holds `at`, with the book time of the first sample.
    func read(_ from: Double, _ to: Double, at: Double) -> (samples: [Float], rate: Double, offset: Double)? {
        guard !files.isEmpty else { return nil }
        let index = book.locate(max(0, at)).file, start = book.offset(ofFile: index)
        let a = max(0, from - start), b = min(files[index].duration, to - start)
        guard b > a, let read = try? readSamples(folder.appending(path: files[index].name), from: a, to: b), !read.samples.isEmpty else { return nil }
        return (read.samples, read.rate, start + a)
    }

    // The level of the speech: the median of the 50 ms frames of a few seconds from the middle of the replay.
    let middle = (range.lowerBound + range.upperBound) / 2, half = min(ReplayRule.speechSample, range.upperBound - range.lowerBound) / 2
    let speech = read(middle - half, middle + half, at: middle).map { Pauses.find(in: $0.samples, rate: $0.rate, offset: $0.offset).loudness.speech }

    var found: [ClosedRange<Double>] = []
    let place = range.upperBound
    let windows: [(from: Double, to: Double, at: Double, end: Bool)] = [
        (max(0, range.lowerBound - ReplayRule.startWindow.before), range.lowerBound + ReplayRule.startWindow.after, range.lowerBound, false),
        (place - ReplayRule.endWindow.before, place + ReplayRule.endWindow.after, max(0, place - 0.001), true),
    ]
    for window in windows {
        guard let w = read(window.from, window.to, at: window.at) else { continue }
        found += replayPauses(in: w.samples, rate: w.rate, offset: w.offset, speech: speech,
                              latest: window.end ? place + ReplayRule.latestEndPause : nil)
    }
    return found.sorted { $0.lowerBound < $1.lowerBound }
}

extension ReplayRule {
    /// Seconds of the replay's body measured for the level of its speech.
    public static let speechSample = 6.0
    /// The end of a replay is in a pause that starts no later than this past the place, or, with none, at the quietest
    /// moment no later than this past it, so no unheard words play.
    public static let latestEndPause = 0.3
}

/// The pauses in one window of audio, in book seconds (`offset` is the book time of the first sample). The whole window
/// gives the floor. With `latest`, only pauses that start by then count; with none that do, the quietest 20 ms up to
/// `latest` stands in for one. Without `latest`, the quietest 20 ms of the whole window stands in when there is no pause.
func replayPauses(in samples: [Float], rate: Double, offset: Double, speech: Float?, latest: Double?) -> [ClosedRange<Double>] {
    let all = Pauses.find(in: samples, rate: rate, offset: offset, speech: speech).pauses
    let pauses = latest.map { latest in all.filter { $0.lowerBound <= latest } } ?? all
    guard pauses.isEmpty, !samples.isEmpty else { return pauses }
    let count = latest.map { min(samples.count, max(0, Int((($0 - offset) * rate).rounded(.down)))) } ?? samples.count
    guard count > 0 else { return [] }
    let centre = offset + quietest(Array(samples[..<count]), rate: rate)
    let upper = min(latest ?? .infinity, centre + 0.01)
    return [min(upper, max(offset, centre - 0.01))...upper]
}

/// The middle of the quietest 20 ms in these samples (10 ms steps), in seconds from the first.
func quietest(_ samples: [Float], rate: Double) -> Double {
    let width = max(1, Int(0.02 * rate)), hop = max(1, Int(0.01 * rate))
    guard samples.count > width else { return Double(samples.count) / 2 / rate }
    var best = (at: width / 2, level: Float.infinity), i = 0
    while i + width <= samples.count {
        let level = samples[i..<i + width].reduce(0) { $0 + $1 * $1 }
        if level < best.level { best = (i + width / 2, level) }
        i += hop
    }
    return Double(best.at) / rate
}
