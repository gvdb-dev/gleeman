import Foundation

/// The chapter being played: the last one that has started.
public func chapterIndex(at seconds: Double, in chapters: [Chapter]) -> Int {
    max(0, (chapters.lastIndex { $0.start <= seconds }) ?? 0)
}

/// How far back to restart after a pause: the longer away, the more is replayed.
public func restartBack(pausedFor seconds: Double) -> Double {
    switch seconds {
    case ..<60: 0
    case ..<3600: 3
    case ..<86400: 10
    default: 30
    }
}

/// Where to restart after a pause. Never before the start of the chapter.
public func restartPlace(from place: Double, pausedFor: Double, chapters: [Chapter]) -> Double {
    let start = chapters.isEmpty ? 0 : chapters[chapterIndex(at: place, in: chapters)].start
    return max(start, place - restartBack(pausedFor: pausedFor))
}

/// How long before it stops the book the sleep timer turns the sound down.
public let sleepFade = 20.0

/// The sleep timer's volume: full until the last twenty seconds, then down to nothing.
public func sleepVolume(secondsLeft: Double) -> Double {
    min(1, max(0, secondsLeft / sleepFade))
}

/// The speeds offered: 0.5 to 3.5 in steps of 0.05.
public let speeds: [Double] = (0...60).map { (50 + Double($0) * 5) / 100 }

extension Book {
    /// The chapter at this place. A book that has none is one chapter, with its title.
    public func chapter(at seconds: Double) -> Chapter {
        chapters.isEmpty ? Chapter(title: title, start: 0) : chapters[chapterIndex(at: seconds, in: chapters)]
    }

    /// Where play starts from: the beginning for a book heard to its end, or a little back after a pause. `pausedFor` is nil when it
    /// is not to step back. The end is asked about first, since a step back would leave it.
    public func playPlace(from place: Double, pausedFor: Double?) -> Double {
        if isAtEnd(place) { return 0 }
        return pausedFor.map { restartPlace(from: place, pausedFor: $0, chapters: chapters) } ?? place
    }
}
