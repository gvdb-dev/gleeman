import AVFoundation
import Speech

/// Turns a stretch of a book into timed words with Apple's on-device transcriber. Nothing leaves the phone.
public actor Transcriber {
    public init() {}

    private static func module() -> SpeechTranscriber {
        SpeechTranscriber(locale: Locale(identifier: "en_US"), transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
    }

    /// Whether this device can transcribe at all, and whether its model is here.
    public func support() async -> [String: String] {
        [
            "available": SpeechTranscriber.isAvailable ? "yes" : "no",
            "languages": String(await SpeechTranscriber.supportedLocales.count),
            "model": "\(await AssetInventory.status(forModules: [Self.module()]))",
            "reserved": await AssetInventory.reservedLocales.map(\.identifier).joined(separator: " "),
        ]
    }

    /// Fetches the speech model if this device has none. False if it was already here.
    public func prepare() async throws -> Bool {
        let locale = Locale(identifier: "en_US")
        if !(await AssetInventory.reservedLocales.contains { $0.identifier(.bcp47) == locale.identifier(.bcp47) }) {
            try await AssetInventory.reserve(locale: locale)
        }
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [Self.module()]) else { return false }
        try await request.downloadAndInstall()
        return true
    }

    /// The words between two places, timed in seconds from the start of the file.
    public func words(in url: URL, from: Double, to: Double) async throws -> [TimedWord] {
        let piece = URL.temporaryDirectory.appending(path: "piece-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: piece) }
        try Self.copy(url, from: from, to: to, into: piece)
        let transcriber = Self.module(), analyzer = SpeechAnalyzer(modules: [transcriber])
        return try await withTaskCancellationHandler {
            async let words = Self.collect(transcriber, offset: from)
            if let last = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: piece)) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            let found = try await words
            try Task.checkCancellation()
            return found
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    /// The same, given up on when it takes too long and tried once more. The transcriber has been seen to stop without a word.
    public nonisolated func words(in url: URL, from: Double, to: Double, giveUpAfter seconds: Double) async throws -> [TimedWord] {
        do {
            return try await withTimeLimit(seconds) { try await self.words(in: url, from: from, to: to) }
        } catch is TimedOut {
            return try await withTimeLimit(seconds) { try await self.words(in: url, from: from, to: to) }
        }
    }

    private static func collect(_ transcriber: SpeechTranscriber, offset: Double) async throws -> [TimedWord] {
        var words: [TimedWord] = []
        for try await result in transcriber.results {
            for run in result.text.runs {
                let text = String(result.text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, let time = run.audioTimeRange else { continue }
                words.append(TimedWord(text: text, start: offset + time.start.seconds, end: offset + time.end.seconds))
            }
        }
        return words
    }

    private static func copy(_ url: URL, from: Double, to: Double, into piece: URL) throws {
        let file = try AVAudioFile(forReading: url), format = file.processingFormat
        file.framePosition = min(file.length, AVAudioFramePosition(from * format.sampleRate))
        let out = try AVAudioFile(forWriting: piece, settings: format.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65536)!
        var left = min(AVAudioFramePosition((to - from) * format.sampleRate), file.length - file.framePosition)
        while left > 0 {
            try file.read(into: buffer, frameCount: AVAudioFrameCount(min(left, 65536)))
            guard buffer.frameLength > 0 else { break }
            try out.write(from: buffer)
            left -= AVAudioFramePosition(buffer.frameLength)
        }
    }
}
