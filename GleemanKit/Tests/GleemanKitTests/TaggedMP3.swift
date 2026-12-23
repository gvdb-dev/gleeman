import Foundation

/// A second of silence as an MP3, with the tags given: "TIT1", or "TXXX SERIES" for one with a name of its own.
@discardableResult func makeMP3(_ tags: [String: String], in folder: URL, name: String = "01.mp3") throws -> URL {
    var frames = Data()
    for (key, value) in tags.sorted(by: { $0.key < $1.key }) {
        let own = key.dropFirst(5), body = Data([3]) + (own.isEmpty ? Data() : Data(own.utf8) + [0]) + Data(value.utf8)
        frames += Data(key.utf8.prefix(4)) + Data([0, 0, UInt8(body.count >> 7 & 127), UInt8(body.count & 127), 0, 0]) + body
    }
    var file = Data("ID3".utf8) + Data([4, 0, 0, 0, 0, UInt8(frames.count >> 7 & 127), UInt8(frames.count & 127)]) + frames
    for _ in 0..<40 { file += Data([0xFF, 0xFB, 0x90, 0x00]) + Data(count: 413) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appending(path: name)
    try file.write(to: url)
    return url
}
