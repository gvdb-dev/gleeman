import Foundation

/// Evens out the volume of a book while it plays. It follows how loud the reading is and turns quiet stretches
/// up and loud ones down, by a limited amount. It turns down fast and up slowly, leaves silences alone, and
/// never lets the sound go over the ceiling. The file is not touched: this works on the sound on its way out.
///
/// The player hands over sound a block at a time, on a thread that must never wait, so nothing here allocates
/// once the first block has been through. For each block: `begin`, then `look` at every channel, then `settle`,
/// then `apply` to every channel.
public struct Leveller: Sendable {
    /// The loudness it aims for, in dB below full scale.
    public static let target = -20.0
    /// The most it turns up or down, in dB.
    public static let most = 10.0
    /// Anything quieter than this is a silence, and is not followed.
    public static let gate = -50.0
    /// Nothing comes out louder than this, in dB below full scale.
    public static let ceiling = -1.0
    /// The loudness is taken over a few seconds at a time, so the gaps between words do not count against it,
    /// and that is then followed over this many seconds more. Together: about twenty seconds.
    static let phrase = 3.0, slow = 15.0
    /// When the reading has become louder by more than this many dB, the volume comes down quickly: in about
    /// this many seconds, where turning up always takes the slow way.
    static let clearly = 3.0, catchUp = 1.0
    /// How quickly a sudden loud part is noticed, in seconds.
    static let fast = 0.3
    /// A sudden loud part is only acted on when it is this much louder than the reading around it, in dB.
    static let margin = 8.0
    /// How quickly the volume comes down, in seconds, and how quickly it goes up, in dB a second.
    static let fall = 0.1, rise = 2.0
    /// How much "Louder" turns the book up, in dB. The ceiling still holds, so the loudest moments are pressed down.
    public static let louderBy = 6.0
    /// How long a change of the switch takes, in seconds.
    static let switching = 1.0

    /// Whether the switch is on. Changing it takes effect smoothly, within a second.
    public var on = false { didSet { if on != oldValue { hurry = Self.switching } } }
    /// Whether "Louder" is on. It adds to whatever evening out is doing, and works without it.
    public var louder = false { didSet { if louder != oldValue { hurry = Self.switching } } }
    /// Holds the ceiling even with the switch off, for when something before this has made the sound louder.
    public var guards = false
    /// The change being made right now, in dB. Zero is the file as it is.
    public private(set) var gain = 0.0

    /// What it has learned of how loud the reading is, for one that goes on with the same reading.
    public struct Learned: Equatable, Sendable {
        fileprivate var phrasePower = 0.0, slowLevel = 0.0, fastPower = 0.0, gain = 0.0
        /// Seconds of sound it is made from, silences not counted.
        public fileprivate(set) var heard = 0.0

        public init() {}
    }
    public var learned: Learned {
        get {
            var known = Learned()
            (known.phrasePower, known.slowLevel, known.fastPower, known.gain, known.heard) = (phrasePower, slowLevel, fastPower, gain, heard)
            return known
        }
        set { (phrasePower, slowLevel, fastPower, gain, heard) = (newValue.phrasePower, newValue.slowLevel, newValue.fastPower, newValue.gain, newValue.heard) }
    }

    private let rate: Double
    private let chunk: Int
    private var phrasePower = 0.0, slowLevel = 0.0, fastPower = 0.0, heard = 0.0, hurry = 0.0
    private var chunkSum = 0.0, chunkFill = 0, channels = 0
    private var now: Float = 1, aim: Float = 1, step: Float = 0, limit: Float = 1
    private var squares: [Float], peaks: [Float], gains: [Float]
    private var count = 0

    public init(sampleRate: Double, largestBlock: Int = 8192) {
        rate = sampleRate
        chunk = max(1, Int(sampleRate / 50))
        squares = Array(repeating: 0, count: largestBlock)
        peaks = Array(repeating: 0, count: largestBlock)
        gains = Array(repeating: 1, count: largestBlock)
    }

    /// Starts a block of this many frames.
    public mutating func begin(_ frames: Int) {
        if frames > squares.count {
            squares = Array(repeating: 0, count: frames)
            peaks = Array(repeating: 0, count: frames)
            gains = Array(repeating: 1, count: frames)
        }
        count = frames
        channels = 0
        for i in 0..<frames { squares[i] = 0; peaks[i] = 0 }
    }

    /// Listens to one channel of the block.
    public mutating func look(_ samples: UnsafePointer<Float>) {
        channels += 1
        let count = count
        squares.withUnsafeMutableBufferPointer { squares in
            peaks.withUnsafeMutableBufferPointer { peaks in
                for i in 0..<count {
                    let sample = samples[i]
                    squares[i] += sample * sample
                    peaks[i] = max(peaks[i], abs(sample))
                }
            }
        }
    }

    /// Works out the change for every frame of the block, once every channel has been looked at.
    public mutating func settle() {
        guard channels > 0 else { return }
        let top = Float(pow(10, Self.ceiling / 20))
        let release = Float(1 - exp(-1 / (0.1 * rate)))
        for i in 0..<count {
            chunkSum += Double(squares[i])
            chunkFill += 1
            if chunkFill == chunk { endChunk() }
            now += step
            var out = now
            if on || guards || now != 1 || limit != 1 {
                let peak = peaks[i] * now
                let needed = peak > top ? top / peak : 1
                limit = min(needed, limit + (1 - limit) * release)
                if limit > 0.99999 { limit = 1 }
                out = now * limit
            }
            gains[i] = out
        }
    }

    /// Makes the change to one channel of the block.
    public func apply(_ samples: UnsafeMutablePointer<Float>) {
        gains.withUnsafeBufferPointer { gains in
            for i in 0..<count { samples[i] *= gains[i] }
        }
    }

    /// A whole block at once, for sound held in arrays.
    public mutating func process(_ block: inout [[Float]]) {
        guard let frames = block.first?.count else { return }
        begin(frames)
        for channel in block { channel.withUnsafeBufferPointer { look($0.baseAddress!) } }
        settle()
        for index in block.indices { block[index].withUnsafeMutableBufferPointer { apply($0.baseAddress!) } }
    }

    /// Every fiftieth of a second: take in how loud that was, and decide where the volume should be heading.
    private mutating func endChunk() {
        let length = Double(chunk) / rate
        let power = chunkSum / Double(chunk * channels)
        chunkSum = 0
        chunkFill = 0
        if power > pow(10, Self.gate / 10) {
            let first = heard == 0
            heard += length
            // At the start of a book the loudness is the plain average of what there has been so far.
            phrasePower += (power - phrasePower) * max(length / heard, 1 - exp(-length / Self.phrase))
            let level = 10 * log10(phrasePower)
            slowLevel += (level - slowLevel) * max(length / heard, 1 - exp(-length / Self.slow))
            // Down fast: when it has become clearly louder, catch up within a second or so instead of waiting.
            if level - Self.clearly > slowLevel { slowLevel += (level - Self.clearly - slowLevel) * (1 - exp(-length / Self.catchUp)) }
            fastPower = first ? power : fastPower + (power - fastPower) * (1 - exp(-length / Self.fast))
        }
        var wanted = 0.0
        if on, heard > 0 {
            let loudness = max(slowLevel, 10 * log10(fastPower) - Self.margin)
            wanted = min(Self.most, max(-Self.most, Self.target - loudness))
        }
        if louder { wanted += Self.louderBy }
        if hurry > 0 {
            hurry -= length
            gain += (wanted - gain) * (1 - exp(-length / 0.2))
        } else if wanted < gain {
            gain += (wanted - gain) * (1 - exp(-length / Self.fall))
        } else {
            gain = min(wanted, gain + Self.rise * length)
        }
        if !on, !louder, abs(gain) < 0.01 { gain = 0 }
        // The volume moves in a straight line over the next fiftieth of a second, so there is never a step.
        now = aim
        aim = Float(pow(10, gain / 20))
        step = (aim - now) / Float(chunk)
    }
}
