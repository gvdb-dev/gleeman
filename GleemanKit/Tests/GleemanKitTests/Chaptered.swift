import AVFoundation
import Foundation
import Testing

/// A book in one file with a chapter every two seconds, named in a language, as an M4B has them.
func makeChaptered(_ names: [String], language: String?, in folder: URL, name: String = "Emma.m4b") async throws -> URL {
    let raw = try makeTone(seconds: Double(names.count) * 2, in: emptyFolder()), url = folder.appending(path: name)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let asset = AVURLAsset(url: raw), track = try await asset.loadTracks(withMediaType: .audio)[0], reader = try AVAssetReader(asset: asset)
    let out = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    reader.add(out)
    // What QuickTime wants to know of text: no colours, no font, all nought.
    var about = Data([0, 0, 0, 59]) + Data("text".utf8) + Data(count: 6) + Data([0, 1]) + Data(count: 43)
    about[23] = 1
    var kind: CMTextFormatDescription?
    let made = about.withUnsafeBytes {
        CMTextFormatDescriptionCreateFromBigEndianTextDescriptionData(allocator: nil, bigEndianTextDescriptionData: $0.bindMemory(to: UInt8.self).baseAddress!, size: about.count,
                                                                      flavor: nil, mediaType: kCMMediaType_Text, formatDescriptionOut: &kind)
    }
    try #require(made == noErr)
    let writer = try AVAssetWriter(url: url, fileType: .mov)
    let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: try await track.load(.formatDescriptions)[0])
    let text = AVAssetWriterInput(mediaType: .text, outputSettings: nil, sourceFormatHint: kind)
    text.languageCode = language
    text.marksOutputTrackAsEnabled = false
    sound.addTrackAssociation(withTrackOf: text, type: AVAssetTrack.AssociationType.chapterList.rawValue)
    try #require(writer.canAdd(sound) && writer.canAdd(text))
    writer.add(sound)
    writer.add(text)
    try #require(writer.startWriting() && reader.startReading())
    writer.startSession(atSourceTime: .zero)
    var titles = try names.enumerated().map { index, name in
        let bytes = Data([UInt8(name.utf8.count >> 8), UInt8(name.utf8.count & 255)]) + Data(name.utf8), block = try CMBlockBuffer(length: bytes.count)
        try bytes.withUnsafeBytes { try block.replaceDataBytes(with: $0) }
        let at = CMSampleTimingInfo(duration: CMTime(value: 2, timescale: 1), presentationTimeStamp: CMTime(value: Int64(index) * 2, timescale: 1), decodeTimeStamp: .invalid)
        return try CMSampleBuffer(dataBuffer: block, formatDescription: kind, numSamples: 1, sampleTimings: [at], sampleSizes: [bytes.count])
    }[...]
    var next = out.copyNextSampleBuffer()
    for _ in 0..<5_000 where next != nil || !titles.isEmpty {
        if text.isReadyForMoreMediaData, let title = titles.popFirst() {
            text.append(title)
            if titles.isEmpty { text.markAsFinished() }
        }
        if sound.isReadyForMoreMediaData, let sample = next {
            sound.append(sample)
            next = out.copyNextSampleBuffer()
            if next == nil { sound.markAsFinished() }
        }
        if !sound.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) }
    }
    await writer.finishWriting()
    try #require(writer.status == .completed, "\(String(describing: writer.error))")
    return url
}

/// An MP3 of about eight seconds with these chapters in its tag. `likeFFmpeg` writes the sizes of chapters as 2.3 does, also in a 2.4 tag.
/// `encoding` is ID3's: 0 Latin, 1 UTF-16 with a mark, 3 UTF-8.
@discardableResult func makeChapteredMP3(_ names: [String], version: UInt8 = 4, encoding: UInt8 = 3, cover: Int = 0, broken: Bool = false, every: Int = 2000, likeFFmpeg: Bool = false,
                                         in folder: URL, name: String = "Emma.mp3") throws -> URL {
    func four(_ n: Int, safe: Bool) -> Data {
        let bits = safe ? 7 : 8
        return Data([3, 2, 1, 0].map { place in UInt8((n >> (place * bits)) & (safe ? 127 : 255)) })
    }
    func frame(_ kind: String, _ body: Data) -> Data {
        var all = Data(kind.utf8)
        all.append(four(body.count, safe: version == 4 && !(likeFFmpeg && kind.hasPrefix("C"))))
        all.append(contentsOf: [0, 0])
        all.append(body)
        return all
    }
    func text(_ text: String) -> Data {
        let bytes = switch encoding { case 0: text.data(using: .isoLatin1)!; case 1: text.data(using: .utf16)!; default: Data(text.utf8) }
        return Data([encoding]) + bytes
    }
    var tag = frame("TIT2", text("Emma"))
    if cover > 0 { tag.append(frame("PRIV", Data(repeating: 65, count: cover))) }
    if likeFFmpeg {
        var list = Data("toc\0".utf8)
        list.append(contentsOf: [3, UInt8(names.count)])
        for index in names.indices { list.append(Data("ch\(index)\0".utf8)) }
        tag.append(frame("CTOC", list))
    }
    // Out of order, as nothing says they come in order.
    for (index, name) in names.enumerated().reversed() {
        var body = Data("ch\(index)\0".utf8)
        body.append(four(index * every, safe: false))
        body.append(four((index + 1) * every, safe: false))
        body.append(Data(repeating: 255, count: 8))
        body.append(frame("TIT2", text(name)))
        tag.append(frame("CHAP", body))
    }
    if broken { tag += Data("CHAP".utf8) + Data(repeating: 127, count: 40) }
    tag += Data(count: 100)
    var all = Data("ID3".utf8)
    all.append(contentsOf: [version, 0, 0])
    all.append(four(tag.count, safe: true))
    all.append(tag)
    for _ in 0..<310 { all += Data([0xFF, 0xFB, 0x90, 0x00]) + Data(count: 413) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appending(path: name)
    try all.write(to: url)
    return url
}
