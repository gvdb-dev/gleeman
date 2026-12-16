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

    /// Frames are 10 ms. A frame is quiet when it is below both 35 dB under the speech and 8 dB over the floor.
    /// A pause is 150 ms or more of quiet frames. `offset` is added to every time, so they are book seconds.
    /// Speech is the median of the 50 ms frame levels, and the floor is the 10th percentile of the 10 ms frame
    /// levels, as in the research script. A file with no quiet frames has no pauses, but still has a loudness.
    public static func find(in samples: [Float], rate: Double, offset: Double) -> (pauses: [ClosedRange<Double>], loudness: Loudness) {
        let f = max(1, Int(0.01 * rate)), w = max(1, Int(0.05 * rate))
        var frames: [Float] = [], i = 0
        while i + f <= samples.count { frames.append(rms(samples[i..<i + f])); i += f }
        var wide: [Float] = []
        i = 0
        while i + w <= samples.count { wide.append(rms(samples[i..<i + w])); i += w }
        guard !frames.isEmpty, !wide.isEmpty else { return ([], Loudness(speech: -140, floor: -140)) }
        let speech = db(wide.sorted()[wide.count / 2]), floor = db(frames.sorted()[frames.count / 10])
        let limit = min(speech - 35, floor + 8)
        var pauses: [ClosedRange<Double>] = [], start = -1
        func close(_ end: Int) {
            if start >= 0, end - start >= 15 {
                pauses.append((offset + Double(start * f) / rate)...(offset + Double(end * f) / rate))
            }
            start = -1
        }
        for (k, v) in frames.enumerated() {
            if db(v) < limit { if start < 0 { start = k } } else { close(k) }
        }
        close(frames.count)
        return (pauses, Loudness(speech: speech, floor: floor))
    }

    /// Music or sound under the voice: the quiet moments are not much quieter than the speech.
    public static func musicBed(_ l: Loudness) -> Bool { l.floor - l.speech > -38 }
}

/// Mono samples of an audio file between two times (seconds), and their sample rate.
public func readSamples(_ url: URL, from: Double, to: Double) throws -> (samples: [Float], rate: Double) {
    let file = try AVAudioFile(forReading: url)
    let format = file.processingFormat, rate = format.sampleRate
    let a = min(file.length, max(0, AVAudioFramePosition(from * rate)))
    let b = min(file.length, max(a, AVAudioFramePosition(to * rate)))
    guard b > a else { return ([], rate) }
    file.framePosition = a
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(b - a))!
    try file.read(into: buffer, frameCount: AVAudioFrameCount(b - a))
    let n = Int(buffer.frameLength), channels = Int(format.channelCount)
    var out = [Float](repeating: 0, count: n)
    for c in 0..<channels {
        let p = buffer.floatChannelData![c]
        for i in 0..<n { out[i] += p[i] / Float(channels) }
    }
    return (out, rate)
}
