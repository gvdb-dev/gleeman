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

    /// A linked book whose file has never been fetched, so only its file name is known.
    public var isWaiting: Bool { link != nil && duration == 0 }

    /// Marks the book finished, or not, and notes when. Saying what it already is changes nothing.
    public mutating func setFinished(_ now: Bool, at: Date = .now) {
        guard now != finished else { return }
        finished = now
        finishedAt = at
    }

    /// Whether the volume is evened out for this book: its own choice, else the switch for all books.
    public func evens(app: Bool) -> Bool { evenVolume ?? app }
    public func markButton(app: MarkButton) -> MarkButton { markButton ?? app }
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
