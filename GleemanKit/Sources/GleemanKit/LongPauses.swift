import Accelerate
import AVFoundation

/// "Shorten long pauses": which silences are long, and what of each is left out. The rhythm stays: a longer pause is still the longer one.
public enum LongPauses {
    /// A pause up to this is left alone, and one that is longer keeps this much and a little of the rest, up to `most`.
    private static let usual = 0.6, most = 1.3, share = 0.2
    /// How much of what is kept comes before the part left out. The rest leads in the voice.
    private static let before = 0.45

    /// The part of a pause left out, or nil for one that is not long.
    public static func cut(_ pause: ClosedRange<Double>) -> ClosedRange<Double>? {
        let length = pause.upperBound - pause.lowerBound, kept = min(most, usual + (length - usual) * share)
        guard length - kept >= 0.1 else { return nil }
        return (pause.lowerBound + kept * before)...(pause.upperBound - kept * (1 - before))
    }

    /// A cut moved by up to a hundredth of a second at each end, to where the sound before it goes on in the sound after it.
    /// Even a quiet room makes a wave, and one that jumps at the join is heard as a click. `begins` is the second `samples` start at.
    static func joined(_ cut: ClosedRange<Double>, in samples: [Float], rate: Double, begins: Double) -> ClosedRange<Double> {
        let from = Int(((cut.lowerBound - begins) * rate).rounded()), to = Int(((cut.upperBound - begins) * rate).rounded())
        // The sound is compared for half a thousandth of a second to each side: over longer, its hiss hides the jump.
        let reach = Int(0.01 * rate), side = max(4, Int(0.0005 * rate)), step = max(1, reach / 20)
        guard from - reach - side >= 0, to + reach + side < samples.count, to - from > 4 * (reach + side) else { return cut }
        var best = (apart: Float.infinity, from: from, to: to)
        // All the places on the far side at once, by how alike they are: far less work than one at a time.
        let places = 2 * reach + 1, wide = vDSP_Length(2 * side), ones = [Float](repeating: 1, count: 2 * side)
        var alike = [Float](repeating: 0, count: places), loud = alike, squares = [Float](repeating: 0, count: places + 2 * side)
        samples.withUnsafeBufferPointer { all in
            let far = all.baseAddress! + to - reach - side
            vDSP_vsq(far, 1, &squares, 1, vDSP_Length(squares.count))
            vDSP_conv(squares, 1, ones, 1, &loud, 1, vDSP_Length(places), wide)
            for one in stride(from: from - reach, through: from + reach, by: step) {
                let near = all.baseAddress! + one - side
                var own: Float = 0, minus: Float = -2, apart: Float = 0, at: vDSP_Length = 0
                vDSP_svesq(near, 1, &own, wide)
                vDSP_conv(far, 1, near, 1, &alike, 1, vDSP_Length(places), wide)
                vDSP_vsma(alike, 1, &minus, loud, 1, &alike, 1, vDSP_Length(places))
                vDSP_minvi(alike, 1, &apart, &at, vDSP_Length(places))
                if apart + own < best.apart { best = (apart + own, one, to - reach + Int(at)) }
            }
        }
        return (begins + Double(best.from) / rate)...(begins + Double(best.to) / rate)
    }

    /// The silences of half a second or more in some sound, in book seconds. `offset` is where the sound begins.
    /// Stricter than `Pauses`, which looks for a place to cut a replay: here a mistake would take away something meant to be heard.
    public static func find(in samples: [Float], rate: Double, offset: Double) -> [ClosedRange<Double>] {
        let size = max(1, Int(0.02 * rate))
        guard samples.count >= size * 50 else { return [] }
        var levels: [Float] = []
        levels.reserveCapacity(samples.count / size)
        samples.withUnsafeBufferPointer { all in
            var at = 0
            while at + size <= all.count {
                var power: Float = 0
                vDSP_measqv(all.baseAddress! + at, 1, &power, vDSP_Length(size))
                levels.append(10 * log10(max(power, 1e-12)))
                at += size
            }
        }
        let sorted = levels.sorted(), floor = sorted[sorted.count / 50]
        // The voice: the middle of what is within 30 dB of the loudest, so a stretch that is mostly silence still has one.
        let loud = sorted[max(0, sorted.count - 1 - sorted.count / 50)], voices = sorted.drop { $0 < loud - 30 }
        let voice = voices[voices.startIndex + voices.count / 2]
        // Something is always playing under the voice, or there is no voice.
        guard voice > -60, floor < voice - 24 else { return [] }
        // In a room with some noise, what is about as quiet as the room. No word is heard in that. In a silent one, what is far below the voice.
        let limit = max(floor + 6, voice - 35)
        let length = Double(size) / rate
        var out: [ClosedRange<Double>] = [], start: Int?
        func close(_ end: Int) {
            if let from = start, Double(end - from) * length >= 0.5 { out.append((offset + Double(from) * length)...(offset + Double(end) * length)) }
            start = nil
        }
        for (i, level) in levels.enumerated() { if level <= limit { if start == nil { start = i } } else { close(i) } }
        close(levels.count)
        return out
    }

    /// What is left out of a file, in book seconds, or of the pauses that begin in one part of it, given in the file's own seconds.
    /// `offset` is where the file begins. It is read once, a minute at a time.
    /// Nothing for a damaged one: what comes after the damage is read as if it were earlier, so a word could be cut.
    /// Nil when it could not be opened, or this was stopped.
    /// It works a fifth of the time and rests the others: iOS closes an app that is busy for most of a minute while the phone is locked.
    @concurrent public static func cuts(in url: URL, offset: Double, part: ClosedRange<Double>? = nil, piece: Double = 60) async -> [ClosedRange<Double>]? {
        await cuts(in: url, offset: offset, part: part, piece: piece, rest: { try await Task.sleep(for: $0) }) {
            try $0.read(into: $1, frameCount: AVAudioFrameCount(min(Int64($1.frameCapacity), $0.length - $0.framePosition)))
        }
    }

    @concurrent static func cuts(in url: URL, offset: Double, part: ClosedRange<Double>? = nil, piece: Double = 60, rest: @Sendable (Duration) async throws -> Void,
                                 read: @Sendable (AVAudioFile, AVAudioPCMBuffer) throws -> Void) async -> [ClosedRange<Double>]? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat, rate = format.sampleRate, channels = Int(format.channelCount)
        // A rate no recording has would fill the memory: such a file is left as it is.
        guard (4_000...400_000).contains(rate) else { return [] }
        guard channels > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate)) else { return nil }
        let length = Double(file.length) / rate, from = min(max(0, part?.lowerBound ?? 0), length)
        // Some way past the part, for a pause over its end.
        let last = part.map { min(file.length, AVAudioFramePosition(($0.upperBound + 10) * rate)) } ?? file.length
        // An MP3 is only ever read from its start.
        if from > 0 { file.framePosition = AVAudioFramePosition(from * rate) }
        guard file.framePosition < last else { return [] }
        var samples: [Float] = [], begins = Int(file.framePosition), out: [ClosedRange<Double>] = [], ended = false
        while !Task.isCancelled {
            let began = ContinuousClock.now
            // The last pause of the minute before may go on, so it is still in `samples`.
            let wanted = samples.count + Int(piece * rate)
            while !ended, samples.count < wanted, file.framePosition < last {
                buffer.frameLength = 0
                guard (try? read(file, buffer)) != nil, buffer.frameLength > 0, let data = buffer.floatChannelData else {
                    // A few frames short at the very end is no damage.
                    if Double(file.length - file.framePosition) < 0.1 * rate { ended = true; break }
                    return []
                }
                let count = Int(buffer.frameLength)
                for channel in 1..<max(channels, 2) where channel < channels { vDSP_vadd(data[0], 1, data[channel], 1, data[0], 1, vDSP_Length(count)) }
                var share = 1 / Float(channels)
                vDSP_vsmul(data[0], 1, &share, data[0], 1, vDSP_Length(count))
                samples.append(contentsOf: UnsafeBufferPointer(start: data[0], count: count))
            }
            let over = ended || file.framePosition >= last, end = Double(begins + samples.count) / rate
            var pauses = find(in: samples, rate: rate, offset: Double(begins) / rate)
            var next = begins + samples.count
            if !over, let last = pauses.last, last.upperBound > end - 0.1, end - last.lowerBound < piece * 2 {
                pauses.removeLast()
                // With some of what comes before it, so that there is a voice to measure by.
                next = max(begins, Int((last.lowerBound - 10) * rate))
                pauses.removeAll { $0.upperBound > Double(next) / rate }
            }
            if let part { pauses.removeAll { $0.lowerBound >= part.upperBound } }
            let start = Double(begins) / rate
            out += pauses.compactMap(cut).map { joined($0, in: samples, rate: rate, begins: start) }.map { ($0.lowerBound + offset)...($0.upperBound + offset) }
            guard (try? await rest((ContinuousClock.now - began) * 4)) != nil else { return nil }
            if over { return out }
            samples.removeFirst(next - begins)
            begins = next
        }
        return nil
    }
}
