import AVFoundation

/// How loud the voice is, and how loud the quietest moments are, in dB.
public struct Loudness: Sendable {
    public var speech: Float
    public var floor: Float
    public init(speech: Float, floor: Float) { self.speech = speech; self.floor = floor }
}

/// Real pauses in the audio, and whether something plays under the voice.
public enum Pauses {
    private static func rms(_ x: ArraySlice<Float>) -> Float {
        x.isEmpty ? 0 : (x.reduce(0) { $0 + $1 * $1 } / Float(x.count)).squareRoot()
    }
    private static func db(_ x: Float) -> Float { 20 * log10(max(x, 1e-7)) }

    /// Frames are 10 ms. A frame is quiet when its level is at or below
    /// max(floor + 8, min(speech - 35, floor + 29.5)) dB (the research script's rule): 35 dB under the speech,
    /// but never less than 8 dB over the floor and never more than about 30 dB over it. A pause is 150 ms or more
    /// of quiet frames. `offset` is added to every time, so they are book seconds.
    ///
    /// The floor is the 10th percentile of the 10 ms frame levels in `samples`, so `samples` must hold at least
    /// 10% quiet frames for it to be valid. The research called this on a window of about 1.3 s around each cut
    /// point (0.8 s before to 0.5 s after the first word, 0.2 s before to 1.0 s after the last), with `speech`
    /// the clip body's level in dB (median of its 50 ms frames). Do the same: pass `speech`, and a window.
    /// Without `speech` it is the median of the 50 ms frame levels in `samples`. If the floor is within 8 dB of
    /// the speech there is nothing quiet to find, and there are no pauses (the loudness is still returned).
    public static func find(in samples: [Float], rate: Double, offset: Double, speech given: Float? = nil) -> (pauses: [ClosedRange<Double>], loudness: Loudness) {
        let f = max(1, Int(0.01 * rate)), w = max(1, Int(0.05 * rate))
        var frames: [Float] = [], i = 0
        while i + f <= samples.count { frames.append(rms(samples[i..<i + f])); i += f }
        var wide: [Float] = []
        i = 0
        while i + w <= samples.count { wide.append(rms(samples[i..<i + w])); i += w }
        guard !frames.isEmpty, !wide.isEmpty else { return ([], Loudness(speech: -140, floor: -140)) }
        let speech = given ?? db(wide.sorted()[wide.count / 2]), floor = db(frames.sorted()[frames.count / 10])
        guard floor < speech - 8 else { return ([], Loudness(speech: speech, floor: floor)) }
        let limit = max(floor + 8, min(speech - 35, floor + 29.5))
        var pauses: [ClosedRange<Double>] = [], start = -1
        func close(_ end: Int) {
            if start >= 0, end - start >= 15 {
                pauses.append((offset + Double(start * f) / rate)...(offset + Double(end * f) / rate))
            }
            start = -1
        }
        for (k, v) in frames.enumerated() {
            if db(v) <= limit { if start < 0 { start = k } } else { close(k) }
        }
        close(frames.count)
        return (pauses, Loudness(speech: speech, floor: floor))
    }

    /// Music or sound under the voice: the quiet moments are not much quieter than the speech.
    public static func musicBed(_ l: Loudness) -> Bool { l.floor - l.speech > -38 }
}

/// Mono samples of an audio file between two times (seconds), and their sample rate. The range is clamped to the
/// file. It is read about a second at a time and mixed down as it goes, so only the result is held in memory.
public func readSamples(_ url: URL, from: Double, to: Double) throws -> (samples: [Float], rate: Double) {
    let file = try AVAudioFile(forReading: url)
    let format = file.processingFormat, rate = format.sampleRate
    let a = min(file.length, max(0, AVAudioFramePosition(max(0, from) * rate)))
    let b = min(file.length, max(a, AVAudioFramePosition(max(0, to) * rate)))
    guard b > a else { return ([], rate) }
    file.framePosition = a
    let chunk = AVAudioFrameCount(max(1, rate))
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else {
        throw CocoaError(.fileReadUnknown)
    }
    let channels = Int(format.channelCount)
    var out = [Float](), left = b - a
    out.reserveCapacity(Int(left))
    while left > 0 {
        let want = AVAudioFrameCount(min(Int64(chunk), left))
        try file.read(into: buffer, frameCount: want)
        let n = Int(buffer.frameLength)
        if n == 0 { break }
        guard let data = buffer.floatChannelData else { throw CocoaError(.fileReadUnknown) }
        for i in 0..<n {
            var sum: Float = 0
            for c in 0..<channels { sum += data[c][i] }
            out.append(sum / Float(channels))
        }
        left -= Int64(n)
    }
    return (out, rate)
}
