import AVFoundation

/// A short sine wave as an AAC file, so tests need no real book.
func makeTone(seconds: Double, in folder: URL, name: String = "tone.m4a") throws -> URL {
    let url = folder.appending(path: name), rate = 44100.0
    let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1])
    let frames = AVAudioFrameCount(seconds * rate)
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames)!
    buffer.frameLength = frames
    let samples = buffer.floatChannelData![0]
    for i in 0..<Int(frames) { samples[i] = Float(sin(2 * Double.pi * 440 * Double(i) / rate)) * 0.2 }
    try file.write(from: buffer)
    return url
}
