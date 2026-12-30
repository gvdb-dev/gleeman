import Foundation

/// "11 hours 42 minutes", in whole words for VoiceOver, never seconds. Nil when the length is not known.
public func spokenLength(_ seconds: Double) -> String? {
    guard seconds.isFinite, seconds > 0, seconds < 1e9 else { return nil }
    let minutes = Int((seconds / 60).rounded()), h = minutes / 60, m = minutes % 60
    if minutes == 0 { return "less than a minute" }
    return [h > 0 ? "\(h) \(h == 1 ? "hour" : "hours")" : nil, m > 0 ? "\(m) \(m == 1 ? "minute" : "minutes")" : nil].compactMap { $0 }.joined(separator: " ")
}

/// A series' length: all its books together. Nil when one of them is not known, as a total too short misleads.
public func spokenLength(of books: [Double]) -> String? {
    guard books.allSatisfy({ $0.isFinite && $0 > 0 }) else { return nil }
    return spokenLength(books.reduce(0, +))
}

/// One bar on Listening as VoiceOver says it: "Monday, 1 hour 20 minutes".
public func spokenBar(_ name: String, _ seconds: Double, underWay: Bool = false, toCome: Bool = false) -> String {
    if toCome { return "\(name), still to come" }
    return "\(name), \(spokenLength(seconds) ?? "nothing")\(underWay ? " so far" : "")"
}
