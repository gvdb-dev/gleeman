import AVFoundation
import Speech

/// Turns a stretch of a book into timed words with Apple's on-device transcriber. Nothing leaves the phone.
public actor Transcriber {
    public init() {}

    private static func module() -> SpeechTranscriber {
        SpeechTranscriber(locale: Locale(identifier: "en_US"), transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange, .transcriptionConfidence])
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
        let transcriber = Self.module(), analyzer = SpeechAnalyzer(modules: [transcriber])
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) ?? AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
        // Held in memory, 32 KB for a second. Written to a file, an hour of listening came to more than a gigabyte.
        let (sound, more) = AsyncStream.makeStream(of: AnalyzerInput.self)
        try Self.sound(url, from: from, to: to, as: format) { more.yield(AnalyzerInput(buffer: $0)) }
        more.finish()
        return try await withTaskCancellationHandler {
            async let words = Self.collect(transcriber, offset: from)
            if let last = try await analyzer.analyzeSequence(sound) {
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
    public nonisolated func words(in url: URL, from: Double, to: Double, giveUpAfter seconds: Double, gaveUp: @escaping @Sendable () -> Void = {}) async throws -> [TimedWord] {
        try await twice(giveUpAfter: seconds, gaveUp: gaveUp) { try await self.words(in: url, from: from, to: to) }
    }

    private static func collect(_ transcriber: SpeechTranscriber, offset: Double) async throws -> [TimedWord] {
        var words: [TimedWord] = []
        for try await result in transcriber.results {
            for run in result.text.runs {
                let text = String(result.text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, let time = run.audioTimeRange else { continue }
                words.append(TimedWord(text: text, start: offset + time.start.seconds, end: offset + time.end.seconds, confidence: run.transcriptionConfidence))
            }
        }
        return words
    }

    /// The sound between two places of a file, in the form asked for, a second at a time.
    static func sound(_ url: URL, from: Double, to: Double, as format: AVAudioFormat, _ give: (AVAudioPCMBuffer) -> Void) throws {
        let file = try AVAudioFile(forReading: url), own = file.processingFormat
        file.framePosition = min(file.length, AVAudioFramePosition(from * own.sampleRate))
        guard let converter = AVAudioConverter(from: own, to: format), let read = AVAudioPCMBuffer(pcmFormat: own, frameCapacity: 65536) else { throw CocoaError(.fileReadCorruptFile) }
        // Both channels are heard. Without this only the first would be.
        converter.downmix = true
        // The converter asks for more while `convert` runs, on this thread, and never after.
        nonisolated(unsafe) var left = min(AVAudioFramePosition((to - from) * own.sampleRate), file.length - file.framePosition)
        nonisolated(unsafe) var failed: (any Error)?
        nonisolated(unsafe) let source = file, buffer = read
        while true {
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate)) else { throw CocoaError(.fileReadCorruptFile) }
            var trouble: NSError?
            let status = converter.convert(to: out, error: &trouble) { _, state in
                guard left > 0, failed == nil else { state.pointee = .endOfStream; return nil }
                do { try source.read(into: buffer, frameCount: AVAudioFrameCount(min(left, 65536))) } catch { failed = error }
                guard failed == nil, buffer.frameLength > 0 else { left = 0; state.pointee = .endOfStream; return nil }
                left -= AVAudioFramePosition(buffer.frameLength)
                state.pointee = .haveData
                return buffer
            }
            if let error = failed ?? trouble { throw error }
            if out.frameLength > 0 { give(out) }
            guard status == .haveData else { return }
        }
    }
}
