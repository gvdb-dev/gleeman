import AVFoundation
import Foundation
import Testing
@testable import GleemanKit

@Suite struct PausesTests {
    private let rate = 16000.0

    private func tone(_ seconds: Double, level: Float = 0.2) -> [Float] {
        (0..<Int(seconds * rate)).map { Float(sin(2 * Double.pi * 440 * Double($0) / rate)) * level }
    }
    private func silence(_ seconds: Double) -> [Float] { [Float](repeating: 0, count: Int(seconds * rate)) }
    /// A bed 20 dB under the voice, constant.
    private func bed(_ seconds: Double) -> [Float] {
        (0..<Int(seconds * rate)).map { Float(sin(2 * Double.pi * 110 * Double($0) / rate)) * 0.02 }
    }

    @Test func findsAPause() {
        let r = Pauses.find(in: tone(2) + silence(0.4) + tone(2), rate: rate, offset: 0)
        #expect(r.pauses.count == 1)
        #expect(abs(r.pauses[0].lowerBound - 2.0) <= 0.02)
        #expect(abs(r.pauses[0].upperBound - 2.4) <= 0.02)
    }

    @Test func ignoresAShortGap() {
        let r = Pauses.find(in: tone(2) + silence(0.1) + tone(2), rate: rate, offset: 0)
        #expect(r.pauses.isEmpty)
    }

    @Test func offsetMakesBookSeconds() {
        let r = Pauses.find(in: tone(2) + silence(0.4) + tone(2), rate: rate, offset: 100)
        #expect(abs(r.pauses[0].lowerBound - 102.0) <= 0.02)
    }

    @Test func noQuietFramesGivesNoPausesButALoudness() {
        let r = Pauses.find(in: tone(3), rate: rate, offset: 0)
        #expect(r.pauses.isEmpty)
        #expect(abs(r.loudness.floor - r.loudness.speech) < 3)
    }

    @Test func musicBedIsFound() {
        let voice = tone(2), under = bed(2)
        let withBed = (0..<voice.count).map { voice[$0] + under[$0] }
        let a = Pauses.find(in: withBed + bed(0.5) + withBed, rate: rate, offset: 0)
        #expect(Pauses.musicBed(a.loudness))
        let b = Pauses.find(in: tone(2) + silence(0.5) + tone(2), rate: rate, offset: 0)
        #expect(!Pauses.musicBed(b.loudness))
    }

    @Test func readsSamplesBetweenTwoTimes() throws {
        let folder = try emptyFolder()
        let url = try makeTone(seconds: 3, in: folder)
        let r = try readSamples(url, from: 1, to: 2)
        #expect(r.rate == 44100)
        #expect(abs(r.samples.count - 44100) < 2000)
        #expect((r.samples.map { abs($0) }.max() ?? 0) > 0.1)
    }

    @Test func aNoisyGapIsStillAPause() {
        // A very quiet stretch sets a low floor; the later gap is 40 dB under the voice but well over that floor.
        func hiss(_ seconds: Double, _ level: Float) -> [Float] {
            (0..<Int(seconds * rate)).map { Float(sin(2 * Double.pi * 330 * Double($0) / rate)) * level }
        }
        let r = Pauses.find(in: tone(2) + hiss(1, 0.0001) + tone(2) + hiss(0.4, 0.002) + tone(2), rate: rate, offset: 0)
        #expect(r.pauses.count == 2)
        #expect(abs(r.pauses[1].lowerBound - 5.0) <= 0.02)
        #expect(abs(r.pauses[1].upperBound - 5.4) <= 0.02)
    }

    @Test func mixesStereoDownAndClampsTheRange() throws {
        let folder = try emptyFolder()
        let url = folder.appending(path: "stereo.caf"), rate = 8000.0
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: false)!
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let frames = AVAudioFrameCount(2.5 * rate)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
            buffer.frameLength = frames
            for i in 0..<Int(frames) { buffer.floatChannelData![0][i] = 0.6; buffer.floatChannelData![1][i] = 0.2 }
            try file.write(from: buffer)
        }
        let r = try readSamples(url, from: 1, to: 100)
        #expect(r.rate == rate)
        #expect(r.samples.count == Int(1.5 * rate))
        #expect(r.samples.allSatisfy { abs($0 - 0.4) < 0.0001 })
    }
}
