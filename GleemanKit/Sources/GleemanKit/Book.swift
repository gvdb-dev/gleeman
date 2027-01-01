import Foundation

/// A chapter, by where it starts: seconds from the start of the book.
public struct Chapter: Codable, Equatable, Sendable {
    public var title: String
    public var start: Double

    public init(title: String, start: Double) {
        self.title = title
        self.start = start
    }
}

/// One audio file of a book, as kept in the book's folder.
public struct BookFile: Codable, Equatable, Sendable {
    public var name: String
    public var duration: Double
    /// Tells the same file apart from any other, wherever it is added from.
    public var fingerprint: String
    /// For a file of a linked book: its path inside the linked folder.
    public var path: String?

    public init(name: String, duration: Double, fingerprint: String, path: String? = nil) {
        self.name = name
        self.duration = duration
        self.fingerprint = fingerprint
        self.path = path
    }
}

public struct Book: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var author: String
    public var narrator: String
    public var series: String?
    public var seriesNumber: Double?
    public var files: [BookFile]
    /// Never empty: a book with no chapters of its own has one, with its title.
    public var chapters: [Chapter]
    public var hasCover: Bool
    public var added: Date
    public var lastPlayed: Date?
    public var finished: Bool
    /// When "finished" was last set or cleared, here or on another device. Nil for a book it was never set on.
    public var finishedAt: Date?
    /// Whether it was last finished in Gleeman, and not on another device. Nil for one finished before this was kept.
    public var finishedHere: Bool?
    /// When it was first played here, from its beginning. Nil for one started before this was kept, or already under way elsewhere.
    public var firstPlayed: Date?
    /// Each time it was finished after being started from the beginning. Nil before the first, and for one finished before this was kept.
    public var finishes: [Date]?
    /// Started from the beginning again since it was last finished.
    public var begunAgain: Bool?
    /// Nil means the speed set for all books.
    public var speed: Double?
    /// Nil means the sound of its narrator, or of all books.
    public var sound: Sound?
    /// For a book in a linked folder: where its file is.
    public var link: BookLink?
    /// The listener's own choice to keep a linked book on this phone, or not. Nil means Gleeman decides.
    public var keep: Bool?
    /// "Even out the volume" for this book alone. Nil means the switch for all books.
    public var evenVolume: Bool?
    /// How big the Mark button is while this book plays. Nil means the size chosen for new books.
    public var markButton: MarkButton?
    /// The book's text, for reading along. Nil for a book that has none.
    public var text: BookTextFile?
    /// Whether the listener last had the words open on the playing screen.
    public var readsAlong: Bool?
    /// A sound VoxCarrel suggests for this book. Shown in the Sound panel, and never played until the listener picks it.
    public var suggested: Sound?
    /// True for the Walden sample the app offers on an empty library: tagged as one, and offered for removal once a book of the listener's own arrives.
    public var sample: Bool?
    /// Its ISBN and ASIN, where its files or the Mac say them.
    public var numbers: BookNumbers?
    /// The listener's own choice to show Cast for this book, or not. Nil means the book rule decides.
    public var showCast: Bool?

    public init(id: UUID = UUID(), title: String, author: String, narrator: String, series: String? = nil, seriesNumber: Double? = nil,
                files: [BookFile], chapters: [Chapter], hasCover: Bool, added: Date = .now, lastPlayed: Date? = nil,
                finished: Bool = false, speed: Double? = nil, sound: Sound? = nil) {
        self.id = id
        self.title = title
        self.author = author
        self.narrator = narrator
        self.series = series
        self.seriesNumber = seriesNumber
        self.files = files
        self.chapters = chapters
        self.hasCover = hasCover
        self.added = added
        self.lastPlayed = lastPlayed
        self.finished = finished
        self.speed = speed
        self.sound = sound
    }

    public var duration: Double { files.reduce(0) { $0 + $1.duration } }

    /// Where it opens, for the place that was kept. One whose length is not known keeps it, and is never at its end.
    public func opening(at kept: Double) -> Double { duration > 0 ? min(kept, max(0, duration - 1)) : kept }

    /// Whether Play begins it again from here.
    public func isAtEnd(_ seconds: Double) -> Bool { duration > 0 && seconds >= duration - 1 }

    static let mostChapters = 5_000

    /// Without what no book has and a file or a server can claim: a million chapters, or none, a title as long as a page, a speed of a thousand.
    var isSane: Bool { !chapters.isEmpty && chapters.count <= Self.mostChapters && (speed.map((0.5...3.5).contains) ?? true) && chapters.allSatisfy { $0.title.utf8.count <= 500 } }
    var sane: Book {
        var out = self
        if chapters.isEmpty { out.chapters = [Chapter(title: title, start: 0)] }
        if chapters.count > Self.mostChapters { out.chapters = Array(chapters.prefix(Self.mostChapters)) }
        for i in out.chapters.indices where out.chapters[i].title.utf8.count > 500 { out.chapters[i].title = String(out.chapters[i].title.prefix(500)) }
        if let speed, !(0.5...3.5).contains(speed) { out.speed = speed.isFinite ? min(3.5, max(0.5, speed)) : nil }
        return out
    }

    /// Whether this is its end.
    public func isOver(at seconds: Double) -> Bool { duration > 0 && seconds >= duration - 0.6 }

    var hasSeries: Bool { series.map { !seriesKey($0).isEmpty } ?? false }

    /// A linked book whose file has never been fetched, so only its file name is known.
    public var isWaiting: Bool { link != nil && duration == 0 }

    /// Marks the book finished, or not, and notes when. Saying what it already is changes nothing.
    public mutating func setFinished(_ now: Bool, at: Date = .now) {
        guard now != finished else { return }
        finished = now
        finishedAt = at
        guard now else { return }
        finishedHere = true
        if finishes?.isEmpty != false { finishes = [at] } else if begunAgain == true { finishes?.append(at) }
        begunAgain = nil
    }

    /// Finished on another device, as far as can be told: one from a server or a folder that was never played here did not get there by itself.
    var isFromElsewhere: Bool { finishedHere.map { !$0 } ?? (link != nil && lastPlayed == nil) }

    /// Finished in Gleeman. Only these count for the badges.
    public var isFinishedHere: Bool { finished && !isFromElsewhere }

    /// What another device says of it, with when it was said there. It is not counted among the times it was finished here.
    public mutating func take(finished now: Bool, at: Date) {
        finished = now
        finishedAt = at
        guard now else { return }
        finishedHere = false
        begunAgain = nil
    }

    /// The listener pressed play at `place`.
    public mutating func played(from place: Double, at now: Date = .now) {
        if lastPlayed == nil, firstPlayed == nil, !finished, place < 60 { firstPlayed = now }
        // What was counted before it was kept where a book was finished.
        if finishedHere == nil, isFromElsewhere { finishes = nil }
        if finished, !isFromElsewhere, finishes == nil { finishes = [finishedAt ?? lastPlayed ?? now] }
        // The opening credits may be skipped before play is pressed.
        if finishes?.isEmpty == false, place < max(60, duration * 0.05) { begunAgain = true }
        lastPlayed = now
        setFinished(false, at: now)
    }

    /// Whether the volume is evened out for this book: its own choice, else the switch for all books.
    public func evens(app: Bool) -> Bool { evenVolume ?? app }
    public func markButton(app: MarkButton) -> MarkButton { markButton ?? app }
    /// Whether the book's words show on the playing screen: the listener's own choice for this book, else the iPhone's captions setting.
    public func wordsOpen(captions: Bool) -> Bool { text != nil && (readsAlong ?? captions) }
}

/// How big the Mark button is on the playing screen. Marking from the Action Button, headphones, the lock screen and the car is never affected.
public enum MarkButton: String, Codable, CaseIterable, Sendable {
    case large, small, hidden

    /// What a saved setting says. Anything else is the large button.
    public init(saved: String?) { self = saved.flatMap(MarkButton.init(rawValue:)) ?? .large }

    public var name: String {
        switch self {
        case .large: "Large"
        case .small: "Small"
        case .hidden: "Hidden"
        }
    }

    /// The small bar keeps its round Mark button unless the book hides marking.
    public var showsOnSmallBar: Bool { self != .hidden }
}
