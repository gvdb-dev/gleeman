import Foundation

/// Brings quiet words up quickly, for a car or a noisy room: a line spoken well under the normal level is
/// raised by half the difference, within a fraction of a second. Normal and loud reading are left alone, and
/// so are silences. Unlike the leveller this follows single lines, so it flattens a performance on purpose.
///
/// For each block: `begin`, then `look` at every channel, then `settle`, then `apply` to every channel.
public struct Lift: Sendable {
    /// Reading at or above this is left alone, in dB below full scale.
    public static let normal = -20.0
    /// The most a line is raised, in dB, and the share of its shortfall that is made up.
    public static let most = 12.0, share = 0.5
    /// Anything quieter than this is a silence.
    public static let gate = -55.0
    /// How quickly loudness is followed, and how quickly the lift moves, in seconds.
    static let follow = 0.12, move = 0.08

    public var on = false
    public private(set) var gain = 0.0

    private let rate: Double
    private let chunk: Int
    private var power = 0.0, sum = 0.0, fill = 0, channels = 0, count = 0
    private var now: Float = 1, aim: Float = 1, step: Float = 0
    private var squares: [Float], gains: [Float]

    public init(sampleRate: Double, largestBlock: Int = 8192) {
        rate = sampleRate
        chunk = max(1, Int(sampleRate / 100))
        squares = Array(repeating: 0, count: largestBlock)
        gains = Array(repeating: 1, count: largestBlock)
    }

    public mutating func begin(_ frames: Int) {
        if frames > squares.count {
            squares = Array(repeating: 0, count: frames)
            gains = Array(repeating: 1, count: frames)
        }
        count = frames
        channels = 0
        for i in 0..<frames { squares[i] = 0 }
    }

    public mutating func look(_ samples: UnsafePointer<Float>) {
        channels += 1
        let count = count
        squares.withUnsafeMutableBufferPointer { squares in
            for i in 0..<count { squares[i] += samples[i] * samples[i] }
        }
    }

    public mutating func settle() {
        guard channels > 0 else { return }
        for i in 0..<count {
            sum += Double(squares[i])
            fill += 1
            if fill == chunk { endChunk() }
            now += step
            gains[i] = now
        }
    }

    public func apply(_ samples: UnsafeMutablePointer<Float>) {
        gains.withUnsafeBufferPointer { gains in
            for i in 0..<count { samples[i] *= gains[i] }
        }
    }

    public mutating func process(_ block: inout [[Float]]) {
        guard let frames = block.first?.count else { return }
        begin(frames)
        for channel in block { channel.withUnsafeBufferPointer { look($0.baseAddress!) } }
        settle()
        for index in block.indices { block[index].withUnsafeMutableBufferPointer { apply($0.baseAddress!) } }
    }

    private mutating func endChunk() {
        let length = Double(chunk) / rate
        let heard = sum / Double(chunk * channels)
        sum = 0
        fill = 0
        power += (heard - power) * (1 - exp(-length / Self.follow))
        let loudness = 10 * log10(max(power, 1e-12))
        let wanted = on && loudness > Self.gate ? min(Self.most, max(0, (Self.normal - loudness) * Self.share)) : 0
        gain += (wanted - gain) * (1 - exp(-length / Self.move))
        if abs(gain) < 0.01, wanted == 0 { gain = 0 }
        now = aim
        aim = Float(pow(10, gain / 20))
        step = (aim - now) / Float(chunk)
    }
}
