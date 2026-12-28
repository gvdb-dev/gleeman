import Foundation

/// Whether a setting is one the listener is looking for: every word typed is somewhere in its name, its group, or what is said
/// under it. Nothing typed finds everything.
public func settingFound(_ query: String, in words: [String?]) -> Bool {
    func straight(_ s: String) -> String { s.replacingOccurrences(of: "\u{2019}", with: "'") }
    let all = words.compactMap { $0.map(straight) }
    return straight(query).split(whereSeparator: \.isWhitespace).allSatisfy { typed in all.contains { $0.localizedStandardContains(typed) } }
}
