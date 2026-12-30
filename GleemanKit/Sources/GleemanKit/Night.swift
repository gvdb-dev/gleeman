import Foundation

/// The hours a listener calls night, on the clock, over midnight as a rule.
public struct NightHours: Equatable, Hashable, Sendable {
    public let from: Int, to: Int

    public init(from: Int, to: Int) { (self.from, self.to) = (from, to) }

    public static let usual = NightHours(from: 22, to: 6)
    public static let offered = [NightHours(from: 20, to: 6), NightHours(from: 21, to: 6), usual, NightHours(from: 23, to: 7), NightHours(from: 0, to: 8)]

    /// "22-6". Anything that makes no sense is the usual night.
    public init(saved: String) {
        let parts = saved.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        if parts.count == 2, let a = parts[0], let b = parts[1], (0..<24).contains(a), (0..<24).contains(b), a != b { self.init(from: a, to: b) } else { self = .usual }
    }
    public var saved: String { "\(from)-\(to)" }

    /// When the night this moment is in began. Nil by day.
    public func start(at now: Date, calendar: Calendar = .current) -> Date? {
        let hour = calendar.component(.hour, from: now), today = calendar.startOfDay(for: now)
        let begins = { (day: Date) in calendar.date(bySettingHour: self.from, minute: 0, second: 0, of: day) }
        if from < to { return (from..<to).contains(hour) ? begins(today) : nil }
        if hour >= from { return begins(today) }
        guard hour < to, let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return nil }
        return begins(yesterday)
    }
}

/// Whether play starts the last sleep timer again: within two minutes of it stopping the book, and for those who chose it,
/// at any press of play at night. `turnedOff` is when the listener last turned a timer off: it stays off for that night, or after that stop.
public func sleepsAgain(now: Date, stopped: Date?, atNight: Bool, hours: NightHours, turnedOff: Date?, byItself: Bool, car: Bool, calendar: Calendar = .current) -> Bool {
    if let stopped, (0..<120).contains(now.timeIntervalSince(stopped)) { return turnedOff.map { $0 < stopped } ?? true }
    guard atNight, !byItself, !car, let night = hours.start(at: now, calendar: calendar) else { return false }
    return turnedOff.map { $0 < night } ?? true
}

/// Finds a shake in what the phone feels: three hard swings within a second and a half. Turning over in bed or a knock is not one.
public struct ShakeFinder: Sendable {
    private static let hard = 1.2, soft = 0.8, swings = 3, within = 1.5, rest = 2.0
    private var times: [Double] = []
    private var swinging = false
    private var quietUntil = -Double.infinity

    public init() {}

    /// One sample, in g, gravity and all. True at the moment a shake is found, once for each.
    public mutating func felt(x: Double, y: Double, z: Double, at time: Double) -> Bool {
        let force = abs((x * x + y * y + z * z).squareRoot() - 1)
        if force < Self.soft { swinging = false }
        guard force > Self.hard, !swinging else { return false }
        swinging = true
        guard time >= quietUntil else { return false }
        times = times.filter { time - $0 < Self.within } + [time]
        guard times.count >= Self.swings else { return false }
        times = []
        quietUntil = time + Self.rest
        return true
    }
}

/// The morning after the sleep timer stopped the book: from the listener's last touch to where the timer stopped it.
public struct Morning: Equatable, Sendable {
    /// Book seconds, and the clock when that was heard.
    public let from: Double, began: Date
    public let to: Double, stopped: Date
    /// False when the book had gone on by itself, as the next of a series, and was never touched: `from` is then its start that night.
    public let touched: Bool

    /// The card waits this long after the timer stopped the book; before that nobody has slept.
    static let after = 3_600.0
    /// Less than this played since the last touch is not worth going back for.
    static let shortest = 120.0

    /// Nil when there is nothing to offer: the book was stopped by hand, has moved or been played since, or it is too soon or a day ago.
    public init?(log: PlayLog, place: Double, now: Date) {
        guard log.open == nil, let last = log.visits.last, last.kind == .played, last.byTimer == true, abs(place - last.to) < 2 else { return nil }
        let since = now.timeIntervalSince(last.ended)
        guard since >= Self.after, since < CatchUpRule.cardAway else { return nil }
        (from, began, touched) = (last.touch ?? last.from, last.touchedAt ?? last.began, last.touch != nil && last.touchedAt != nil)
        (to, stopped) = (last.to, last.ended)
        guard to - from >= Self.shortest, stopped > began else { return nil }
    }

    /// The clock when a place was heard. Measured, not worked out from the speed, so whatever shortened the listening is in it.
    public func time(at place: Double) -> Date {
        began.addingTimeInterval((place - from) / (to - from) * stopped.timeIntervalSince(began))
    }

    /// A place to go back to: a line heard there, or none when that part has no words yet.
    public struct Spot: Equatable, Sendable, Identifiable {
        public let place: Double, time: Date, line: String?
        public var id: Double { place }
    }

    /// One every two minutes from the last touch, or further apart so there are never more than twelve. Nothing from past where the timer stopped.
    public func spots(words: [TimedWord]) -> [Spot] {
        let span = stopped.timeIntervalSince(began)
        let step = ([120, 300, 600].first { span / $0 <= 12 } ?? span / 12) * (to - from) / span
        let sentences = Sentences.split(words.filter { $0.start >= from - 60 && $0.start < to })
        var out: [Spot] = [], at = from
        while at < to - 0.5, out.count < 12 {
            // The first is the line being read at the touch; the others are lines that begin a little after.
            let found = sentences.first { at == from ? $0.end > at && $0.start < at + step : $0.start >= at && $0.start < at + step }
            let place = found?.start ?? at
            out.append(Spot(place: place, time: time(at: max(from, place)), line: found.map { morningLine($0.text) }))
            at += step
        }
        return out
    }
}

/// A line short enough for the list: its first fourteen words.
public func morningLine(_ text: String) -> String {
    let words = text.split(separator: " ")
    return words.count <= 14 ? text : words.prefix(14).joined(separator: " ").trimmingCharacters(in: .punctuationCharacters) + "\u{2026}"
}

/// "Fell asleep last night?", or "Fell asleep?" for a nap by day.
public func morningTitle(stopped: Date, calendar: Calendar = .current) -> String {
    (6..<18).contains(calendar.component(.hour, from: stopped)) ? "Fell asleep?" : "Fell asleep last night?"
}
