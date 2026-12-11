import Foundation

/// What happened and when, a line of JSON for each event, on disk before `write` returns. It never holds a book's words.
public actor EventLog {
    private let file: URL
    private let state: @Sendable () async -> [String: String]

    /// The phone's own date and time, so they match what its owner writes down: 2026-12-10 21:22:02 +08:00.
    private static let local = Date.VerbatimFormatStyle(
        format: "\(year: .padded(4))-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits) \(timeZone: .iso8601(.long))",
        locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: Calendar(identifier: .gregorian))

    /// `state` describes the phone at that moment: battery, whether it is locked, and so on.
    public init(file: URL, state: @escaping @Sendable () async -> [String: String] = { [:] }) {
        self.file = file
        self.state = state
    }

    public func write(_ event: String, _ fields: [String: String] = [:]) async {
        let time = Date.now.formatted(Self.local)
        let line = fields.merging(await state()) { mine, _ in mine }.merging(["event": event, "time": time]) { $1 }
        do {
            let json = JSONEncoder()
            json.outputFormatting = .sortedKeys
            if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: try json.encode(line) + Data("\n".utf8))
            try handle.synchronize()
        } catch {
            print("The log could not be written: \(error)")
        }
    }

    public func text() -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }
}
