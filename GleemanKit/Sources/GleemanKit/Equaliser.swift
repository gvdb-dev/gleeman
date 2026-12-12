import Foundation

/// Six sliders on the sound of a book while it plays: the first and last tilt the ends, the four between each
/// lift or lower their own part. A change glides in, so there is never a click. With every slider at nought
/// the sound passes through untouched.
///
/// For each block: `begin`, then `run` on every channel. Nothing here allocates after `init`.
public struct Equaliser: Sendable {
    /// How fast a slider's change comes in, in dB a second, and how often the filters follow it, in frames.
    static let glide = 30.0, stride = 32

    private let rate: Double
    private let channels: Int
    private var target: [Double], start: [Double], end: [Double], working: [Double]
    /// Five numbers a band: b0, b1, b2, a1, a2.
    private var filters: [Double]
    /// Two numbers a band a channel.
    private var memory: [Double]
    private var count = 0

    public init(sampleRate: Double, channels: Int) {
        rate = sampleRate
        self.channels = max(1, channels)
        let bands = soundBands.count
        target = Array(repeating: 0, count: bands)
        start = target; end = target; working = target
        filters = Array(repeating: 0, count: bands * 5)
        memory = Array(repeating: 0, count: bands * 2 * self.channels)
    }

    /// Where the sliders should be, in dB. They glide there.
    public mutating func aim(_ gains: [Double]) { for band in target.indices where band < gains.count { aim(band, gains[band]) } }

    public mutating func aim(_ band: Int, _ gain: Double) {
        // A slider above what the file can hold does nothing.
        target[band] = soundBands[band].hertz < rate * 0.45 ? gain : 0
    }

    /// Starts a block of this many frames.
    public mutating func begin(_ frames: Int) {
        count = frames
        let most = Self.glide * Double(frames) / rate
        for band in target.indices {
            start[band] = end[band]
            end[band] = start[band] + min(most, max(-most, target[band] - start[band]))
        }
    }

    /// Changes one channel of the block.
    public mutating func run(_ samples: UnsafeMutablePointer<Float>, channel: Int) {
        guard channel < channels else { return }
        var moving = false, flat = true
        for band in target.indices {
            working[band] = start[band]
            if start[band] != end[band] { moving = true }
            if start[band] != 0 || end[band] != 0 { flat = false }
        }
        if flat { return }
        if moving { for band in target.indices { shape(band, working[band]) } }
        let step = Self.glide * Double(Self.stride) / rate
        var at = 0
        while at < count {
            let upTo = min(count, at + Self.stride)
            for band in target.indices where working[band] != 0 || end[band] != 0 {
                let f = band * 5, m = (channel * target.count + band) * 2
                let b0 = filters[f], b1 = filters[f + 1], b2 = filters[f + 2], a1 = filters[f + 3], a2 = filters[f + 4]
                var z1 = memory[m], z2 = memory[m + 1]
                for i in at..<upTo {
                    let x = Double(samples[i])
                    let y = b0 * x + z1
                    z1 = b1 * x - a1 * y + z2
                    z2 = b2 * x - a2 * y
                    samples[i] = Float(y)
                }
                memory[m] = z1; memory[m + 1] = z2
            }
            at = upTo
            if moving {
                for band in target.indices where working[band] != end[band] {
                    working[band] += min(step, max(-step, end[band] - working[band]))
                    shape(band, working[band])
                    if working[band] == 0 { memory[(channel * target.count + band) * 2] = 0; memory[(channel * target.count + band) * 2 + 1] = 0 }
                }
            }
        }
    }

    /// Works out one band's filter for a gain in dB.
    private mutating func shape(_ band: Int, _ gain: Double) {
        let a = pow(10, gain / 40), last = soundBands.count - 1
        // The ends are shelves, set a little inside their slider's pitch so that pitch gets nearly all of it.
        let hertz = band == 0 ? soundBands[0].hertz * 1.5 : band == last ? soundBands[last].hertz * 0.75 : soundBands[band].hertz
        let w = 2 * Double.pi * hertz / rate, cosine = cos(w), sine = sin(w)
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0
        if band == 0 || band == last {
            let alpha = sine / 2 * 2.0.squareRoot(), root = 2 * a.squareRoot() * alpha
            let sign = band == 0 ? 1.0 : -1.0
            b0 = a * ((a + 1) - sign * (a - 1) * cosine + root)
            b1 = sign * 2 * a * ((a - 1) - sign * (a + 1) * cosine)
            b2 = a * ((a + 1) - sign * (a - 1) * cosine - root)
            a0 = (a + 1) + sign * (a - 1) * cosine + root
            a1 = -sign * 2 * ((a - 1) + sign * (a + 1) * cosine)
            a2 = (a + 1) + sign * (a - 1) * cosine - root
        } else {
            let alpha = sine / 2
            b0 = 1 + alpha * a; b1 = -2 * cosine; b2 = 1 - alpha * a
            a0 = 1 + alpha / a; a1 = -2 * cosine; a2 = 1 - alpha / a
        }
        let f = band * 5
        filters[f] = b0 / a0; filters[f + 1] = b1 / a0; filters[f + 2] = b2 / a0; filters[f + 3] = a1 / a0; filters[f + 4] = a2 / a0
    }
}
