import Foundation

/// One entry in a book's log: a stretch that was played, or a jump of more than a minute.
public struct Visit: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case played, jumped }

    public var id: UUID
    public var kind: Kind
    /// Book seconds: where the stretch began, or where the jump left from.
    public var from: Double
    /// Book seconds: where the stretch ended, or where the jump landed.
    public var to: Double
    public var began: Date
    public var ended: Date
    /// For a stretch that played on untouched for half an hour or more: the place at the last touch.
    public var quietFrom: Double?
    /// Played through the car.
    public var car: Bool
    /// The sleep timer ended this stretch. Then `touch` and `touchedAt` are the listener's last touch, if there was one, for the morning after.
    public var byTimer: Bool?
    public var touch: Double?
    public var touchedAt: Date?

    public init(id: UUID = UUID(), kind: Kind, from: Double, to: Double, began: Date, ended: Date, quietFrom: Double? = nil, car: Bool = false) {
        self.id = id
        self.kind = kind
        self.from = from
        self.to = to
        self.began = began
        self.ended = ended
        self.quietFrom = quietFrom
        self.car = car
    }

    public var quiet: Bool { quietFrom != nil }

    /// Where a tap on this entry goes: where a jump left from, or where a stretch began (or was last touched, for a quiet one).
    public var target: Double { kind == .jumped ? from : quietFrom ?? from }
}

/// Where a book has been played, and every big jump in it, for the last 30 days.
public struct PlayLog: Codable, Equatable, Sendable {
    /// Closed entries, oldest first.
    public private(set) var visits: [Visit] = []
    /// The stretch playing now.
    public private(set) var open: Visit?
    private var touchPlace: Double?
    private var touchTime: Date?
    /// The last thing done by hand, kept over a call that stopped the book for a while; and the timer's word that it is stopping the book.
    private var hand: Double?
    private var handTime: Date?
    private var timer: Bool?

    public static let keepFor = 30 * 86_400.0
    /// A stretch that ran this long with nothing touched is marked as played on.
    public static let quietAfter = 1_800.0
    /// Stretches shorter than this, in book seconds, are not kept.
    public static let shortest = 5.0

    public init() {}

    /// `byHand` is false when nobody pressed play: after a call, or the next book.
    public mutating func started(at place: Double, now: Date, car: Bool, byHand: Bool = true) {
        if let open { stopped(at: open.to, now: open.ended) }
        open = Visit(kind: .played, from: place, to: place, began: now, ended: now, car: car)
        touchPlace = place
        touchTime = now
        timer = nil
        if byHand {
            (hand, handTime) = (place, now)
        } else if visits.last.map({ now.timeIntervalSince($0.ended) > 7_200 }) ?? true {
            // Going on after a call. A touch from another day is not this night's.
            (hand, handTime) = (nil, nil)
        }
    }

    /// The sleep timer is about to stop the book: the stretch that ends next is ended by it.
    public mutating func timerStops() { if open != nil { timer = true } }

    public mutating func reached(_ place: Double, now: Date) {
        guard var stretch = open else { return }
        // Just after a jump the player can still report the place it left; that is not where the stretch went.
        if now.timeIntervalSince(stretch.began) < 1.5, abs(place - stretch.from) > Jumps.big { return }
        stretch.to = place
        stretch.ended = max(now, stretch.began)
        open = stretch
    }

    /// The listener did something while it played: a skip, a speed, the sleep timer, a mark.
    public mutating func touched(at place: Double, now: Date) {
        guard open != nil else { return }
        touchPlace = place
        touchTime = now
        (hand, handTime) = (place, now)
    }

    public mutating func stopped(at place: Double, now: Date) {
        guard var stretch = open else { return }
        open = nil
        stretch.to = place
        // A clock moved back keeps the last moment the stretch was seen playing.
        stretch.ended = max(now, stretch.ended)
        defer { touchPlace = nil; touchTime = nil; timer = nil }
        // Measured in time listened, so a skip back that ends behind the start does not lose the stretch.
        guard stretch.ended.timeIntervalSince(stretch.began) >= Self.shortest else { return }
        if stretch.ended.timeIntervalSince(touchTime ?? stretch.began) >= Self.quietAfter { stretch.quietFrom = touchPlace ?? stretch.from }
        if timer == true { (stretch.byTimer, stretch.touch, stretch.touchedAt) = (true, hand, handTime) }
        visits.append(stretch)
    }

    /// A move the listener made. Only one of more than a minute is kept; while playing it ends one stretch and starts the next.
    public mutating func jumped(from: Double, to: Double, now: Date, playing: Bool, car: Bool) {
        guard abs(to - from) > Jumps.big else { return }
        if playing { stopped(at: from, now: now) }
        visits.append(Visit(kind: .jumped, from: from, to: to, began: now, ended: now, car: car))
        if playing { started(at: to, now: now, car: car) }
    }

    /// Newest first, the stretch playing now at the top, nothing older than 30 days.
    public func newest(_ count: Int?, now: Date) -> [Visit] {
        let all = (open.map { [$0] } ?? []) + visits.reversed().filter { now.timeIntervalSince($0.ended) <= Self.keepFor }
        return count.map { Array(all.prefix($0)) } ?? all
    }

    /// The logs of books joined into one, each moved on by where its part starts in the whole.
    public static func joined(_ parts: [(log: PlayLog, offset: Double)]) -> PlayLog {
        var whole = PlayLog()
        for (log, offset) in parts {
            var closed = log
            if let open = closed.open { closed.stopped(at: open.to, now: open.ended) }
            whole.visits += closed.visits.map { visit in
                var moved = visit
                moved.from += offset
                moved.to += offset
                moved.quietFrom = visit.quietFrom.map { $0 + offset }
                moved.touch = visit.touch.map { $0 + offset }
                return moved
            }
        }
        whole.visits.sort { $0.ended < $1.ended }
        return whole
    }

    /// Lets go of entries older than 30 days, all but the newest played stretch: that is the last session, which someone
    /// coming back after a month or more is reminded of.
    public mutating func prune(now: Date) {
        let newest = visits.lastIndex { $0.kind == .played }
        visits = visits.indices.filter { $0 == newest || now.timeIntervalSince(visits[$0].ended) <= Self.keepFor }.map { visits[$0] }
    }
}

/// One small file a book, beside its place.
public actor PlayLogStore {
    private let folder: URL
    /// Books opened while their log was there but could not be read: it is not saved over until it has been, as with places.
    private var unreadable: Set<UUID> = []

    public init(folder: URL) {
        self.folder = folder.appending(path: "PlayLogs")
    }

    public func log(for book: UUID) -> PlayLog {
        (try? Data(contentsOf: file(book))).flatMap { try? JSONDecoder().decode(PlayLog.self, from: $0) } ?? PlayLog()
    }

    /// The log for the player, which goes on with it and saves it.
    public func logToOpen(for book: UUID) -> PlayLog {
        switch SavedFile.read(PlayLog.self, from: file(book)) {
        case .kept(let log): unreadable.remove(book); return log
        case .missing: unreadable.remove(book); return PlayLog()
        case .unreadable: unreadable.insert(book); return PlayLog()
        }
    }

    public func save(_ log: PlayLog, for book: UUID) throws {
        guard !unreadable.contains(book) else { throw SavedFileUnreadable(file(book)) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(log).write(to: file(book), options: .atomic)
    }

    /// A book removed or split: its log goes with it.
    public func remove(for book: UUID) {
        try? FileManager.default.removeItem(at: file(book))
    }

    private func file(_ book: UUID) -> URL { folder.appending(path: "\(book.uuidString).json") }
}

/// "Solitude 4:12": the chapter and the time within it. A book of one chapter gets the time alone.
public func placeWords(_ seconds: Double, chapters: [Chapter], bookTitle: String) -> String {
    guard !chapters.isEmpty else { return clockWords(seconds) }
    let chapter = chapters[chapterIndex(at: seconds, in: chapters)]
    let time = clockWords(seconds - chapter.start)
    return chapters.count == 1 || chapter.title == bookTitle ? time : "\(chapter.title) \(time)"
}

/// "Jumped from Solitude 4:12", or "Solitude 0:00 to 4:12", or "Sounds 38:00 to Solitude 0:00".
public func visitTitle(_ visit: Visit, chapters: [Chapter], bookTitle: String) -> String {
    if visit.kind == .jumped { return "Jumped from \(placeWords(visit.from, chapters: chapters, bookTitle: bookTitle))" }
    let same = chapters.isEmpty || chapterIndex(at: visit.from, in: chapters) == chapterIndex(at: visit.to, in: chapters)
    let end = same ? visitTarget(Visit(kind: .jumped, from: visit.to, to: visit.to, began: visit.began, ended: visit.ended), chapters: chapters) : placeWords(visit.to, chapters: chapters, bookTitle: bookTitle)
    return "\(placeWords(visit.from, chapters: chapters, bookTitle: bookTitle)) to \(end)"
}

/// "22:41 · to Visitors 3:10", "22:05 to 22:41 · 36 min", "23:02 to 00:15 · played on, nothing touched", with " · in the car".
public func visitDetail(_ visit: Visit, chapters: [Chapter], bookTitle: String, calendar: Calendar = .current, locale: Locale = .current) -> String {
    let clock = DateFormatter()
    clock.locale = locale
    clock.calendar = calendar
    clock.timeZone = calendar.timeZone
    clock.setLocalizedDateFormatFromTemplate("jmm")
    var words: String
    if visit.kind == .jumped {
        words = "\(clock.string(from: visit.began)) · to \(placeWords(visit.to, chapters: chapters, bookTitle: bookTitle))"
    } else {
        words = "\(clock.string(from: visit.began)) to \(clock.string(from: visit.ended)) · "
        words += visit.quiet ? "played on, nothing touched" : lengthWords(max(1, visit.ended.timeIntervalSince(visit.began)))
    }
    return visit.car ? words + " · in the car" : words
}

/// "Tonight", "Today", "Yesterday", "Sunday", or "3 December".
public func visitDay(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    switch days {
    case ...0: return calendar.component(.hour, from: date) >= 18 ? "Tonight" : "Today"
    case 1: return "Yesterday"
    default:
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        if days < 7 { f.dateFormat = "EEEE" } else { f.setLocalizedDateFormatFromTemplate("dMMMM") }
        return f.string(from: date)
    }
}

/// "4:12": where a tap goes, as a time within its chapter.
public func visitTarget(_ visit: Visit, chapters: [Chapter]) -> String {
    let place = visit.target
    guard !chapters.isEmpty else { return clockWords(place) }
    return clockWords(place - chapters[chapterIndex(at: place, in: chapters)].start)
}
