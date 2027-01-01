import AVFoundation
import Testing
@testable import GleemanKit

/// The sound handed to the transcriber: read from the book and made into the form it takes, with no copy written.
@Suite struct TranscriberSoundTests {
    private let wanted = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!

    /// Ten seconds in two channels: silence, but for a tone in the right one from 4 to 6 seconds.
    private func file(rate: Double = 44_100) throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "sound-\(UUID().uuidString).wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)), count = Int(rate * 10)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)))
        buffer.frameLength = AVAudioFrameCount(count)
        for i in 0..<count {
            let at = Double(i) / rate
            buffer.floatChannelData![0][i] = 0
            buffer.floatChannelData![1][i] = (4..<6).contains(at) ? Float(sin(at * 440 * 2 * .pi) * 0.5) : 0
        }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return url
    }

    private func samples(_ url: URL, _ from: Double, _ to: Double) throws -> [Int16] {
        var out: [Int16] = []
        try Transcriber.sound(url, from: from, to: to, as: wanted) { buffer in
            #expect(buffer.format == wanted)
            out += UnsafeBufferPointer(start: buffer.int16ChannelData![0], count: Int(buffer.frameLength))
        }
        return out
    }

    @Test(arguments: [44_100.0, 22_050, 16_000]) func aStretchIsWholeAndInItsPlace(rate: Double) throws {
        let url = try file(rate: rate)
        defer { try? FileManager.default.removeItem(at: url) }
        let all = try samples(url, 3, 8)
        #expect(abs(all.count - 80_000) < 100)
        // The tone is in one channel only, and is heard: from 1 to 3 seconds of the stretch.
        let loud = all.indices.filter { abs(Int(all[$0])) > 2000 }
        let first = try #require(loud.first), last = try #require(loud.last)
        #expect(abs(Double(first) / 16_000 - 1) < 0.01 && abs(Double(last) / 16_000 - 3) < 0.01)
    }

    @Test func pastTheEndIsWhatThereIs() throws {
        let url = try file()
        defer { try? FileManager.default.removeItem(at: url) }
        let last = try samples(url, 9, 60), after = try samples(url, 60, 90)
        #expect(abs(last.count - 16_000) < 100 && after.isEmpty)
    }

    @Test func noFileIsAnError() {
        #expect(throws: (any Error).self) { try samples(URL(filePath: "/nowhere.m4a"), 0, 5) }
    }
}
