import AVFoundation
import Foundation
import os

/// What a book is about, in its publisher's words, as its file, the Mac or a server says it. Kept as a small file beside the
/// book and not in the library, which is written whole at every change and would grow by megabytes.
public enum BookAbout: Equatable, Sendable {
    case notAsked, none, text(String)

    static let fileName = "about.txt"
    /// More than this is a mistake, or a whole chapter.
    static let longest = 8_000

    public static func read(_ folder: URL) -> BookAbout {
        guard let text = try? String(contentsOf: folder.appending(path: fileName), encoding: .utf8) else { return .notAsked }
        return text.isEmpty ? .none : .text(text)
    }

    /// Nil notes that the book was asked and says nothing, so its file is not read again.
    public static func write(_ text: String?, _ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data((text ?? "").utf8).write(to: folder.appending(path: fileName), options: .atomic)
    }

    /// What was said of each folder's book when it was last noted, so the same words are not tidied again at every round.
    private static let noted = OSAllocatedUnfairLock<[String: Int]>(initialState: [:])
    /// Counts those tidied, for the test that set it. A count for the whole app would take in what other tests tidy.
    @TaskLocal static var tidied: OSAllocatedUnfairLock<Int>?

    /// Keeps what a server says of many books (`ShelfBook.descriptions`), writing only what is new. Says how many were.
    @discardableResult @concurrent public static func note(_ all: [(folder: URL, said: [String])]) async -> Int {
        all.reduce(0) { written, one in
            let said = one.said.hashValue
            if noted.withLock({ $0[one.folder.path] }) == said, FileManager.default.fileExists(atPath: one.folder.appending(path: fileName).path) { return written }
            tidied?.withLock { $0 += 1 }
            guard let text = tidy(all: one.said) else { return written }
            let isNew = read(one.folder) != .text(text)
            guard !isNew || (try? write(text, one.folder)) != nil else { return written }
            noted.withLock { $0[one.folder.path] = said }
            return written + (isNew ? 1 : 0)
        }
    }

    /// What an audio file says of itself.
    public static func said(byFile url: URL) async -> String? {
        guard let all = try? await AVURLAsset(url: url).load(.metadata) else { return nil }
        var tags: [String: String] = [:]
        for item in all {
            var name = AVBookReader.shortName(item.identifier?.rawValue)
            // An MP3 keeps tags of its own under one name, and says which it is beside the value.
            if name == "TXXX", let extra = try? await item.load(.extraAttributes) { name = extra[.info] as? String }
            guard let name, names.contains(name.uppercased()), let value = try? await item.load(.stringValue) else { continue }
            tags[name] = value
        }
        return said(by: tags)
    }

    private static let names: Set<String> = ["LDES", "DESC", "DESCRIPTION", "SYNOPSIS", "TDES"]

    /// The longest, as the short one is often the long one cut off. Comments are left out: they are mostly about the copying.
    static func said(by tags: [String: String]) -> String? {
        tags.filter { names.contains($0.key.uppercased()) }.compactMap { tidy($0.value) }.max { $0.count < $1.count }
    }

    /// The first of these that says anything, in plain words.
    static func tidy(all said: [String]) -> String? { said.lazy.compactMap { tidy($0) }.first }

    /// Plain words, from text that may have been written for a web page.
    static func tidy(_ said: String?) -> String? {
        guard var text = said?.replacingOccurrences(of: "\r\n", with: "\n") else { return nil }
        text.replace(/<br\s*\/?>/.ignoresCase(), with: "\n")
        text.replace(/<\/(p|div|li|h[1-6])\s*>/.ignoresCase(), with: "\n\n")
        text.replace(/<\/?[A-Za-z][^<>]*>/, with: "")
        let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "rsquo": "\u{2019}", "lsquo": "\u{2018}",
                     "rdquo": "\u{201D}", "ldquo": "\u{201C}", "mdash": "\u{2014}", "ndash": "\u{2013}", "hellip": "\u{2026}"]
        // All in one pass, so a code that was itself escaped is read once only.
        text.replace(/&(#[xX][0-9A-Fa-f]{1,6}|#[0-9]{1,7}|[A-Za-z]{2,6});/) { match in
            let code = match.1
            guard code.hasPrefix("#") else { return named[String(code)] ?? String(match.0) }
            let hex = code.dropFirst().first.map { $0 == "x" || $0 == "X" } ?? false
            let number = hex ? UInt32(code.dropFirst(2), radix: 16) : UInt32(code.dropFirst())
            return number.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ""
        }
        text.replace("\u{A0}", with: " ")
        text = text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
        text.replace(/\n{3,}/, with: "\n\n")
        text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(longest))
        return text.isEmpty ? nil : text
    }
}
