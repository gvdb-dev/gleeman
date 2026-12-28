import AVFoundation

/// The chapters a file has, in whatever language it says they are.
enum FileChapters {
    /// The files that can have any.
    static func canHave(_ name: String) -> Bool { ["m4b", "m4a", "mp4", "mp3"].contains((name as NSString).pathExtension.lowercased()) }

    /// In a language the listener reads, if there is a choice. Most audiobooks say "unknown", so every other one is tried after it.
    static func read(_ asset: AVURLAsset) async throws -> [RawChapter] {
        if asset.url.pathExtension.lowercased() == "mp3" { return try ID3Chapters.read(asset.url) }
        let locales = try await asset.load(.availableChapterLocales)
        var best = await chapters((try? await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: Locale.preferredLanguages)) ?? [])
        for locale in locales where best.count < 2 {
            let found = await chapters((try? await asset.loadChapterMetadataGroups(withTitleLocale: locale)) ?? [])
            if found.count > best.count { best = found }
        }
        return best
    }

    private static func chapters(_ groups: [AVTimedMetadataGroup]) async -> [RawChapter] {
        var all: [RawChapter] = []
        for group in groups {
            let title = try? await AVMetadataItem.metadataItems(from: group.items, filteredByIdentifier: .commonIdentifierTitle).first?.load(.stringValue)
            all.append(RawChapter(title: title, start: group.timeRange.start.seconds))
        }
        return all
    }
}

/// The chapters in an MP3's tag (ID3 2.3 and 2.4, "CHAP"), which the system does not read. Whatever is wrong with a tag, what came before is kept.
enum ID3Chapters {
    /// A tag holds covers too, but none is as big as this.
    private static let most = 64 << 20

    static func read(_ url: URL) throws -> [RawChapter] {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let head = try file.read(upToCount: 10).map([UInt8].init), head.count == 10, head.starts(with: Array("ID3".utf8)), head[3] == 3 || head[3] == 4 else { return [] }
        let isNew = head[3] == 4, size = min(number(head[6...], bits: 7), most)
        // Mended as a whole in 2.3. In 2.4 each frame says for itself.
        let isMended = head[5] & 0x80 != 0
        guard var tag = try file.read(upToCount: size).map([UInt8].init) else { return [] }
        if isMended, !isNew { tag = plain(tag[...]) }
        var at = 0
        if head[5] & 0x40 != 0, tag.count > 4 { at = isNew ? number(tag[0...], bits: 7) : number(tag[0...], bits: 8) + 4 }
        var found: [(start: Int, title: String?)] = []
        for frame in frames(tag[min(at, tag.count)...], isNew: isNew, isMended: isMended) where frame.kind == "CHAP" {
            guard let name = frame.body.firstIndex(of: 0), frame.body.endIndex - name >= 17 else { continue }
            let start = number(frame.body[(name + 1)...], bits: 8)
            let title = frames(frame.body[(name + 17)...], isNew: isNew, isMended: false).first { $0.kind == "TIT2" }.flatMap { text($0.body) }
            found.append((start, title))
        }
        return found.sorted { $0.start < $1.start }.map { RawChapter(title: $0.title, start: Double($0.start) / 1000) }
    }

    private static func frames(_ bytes: ArraySlice<UInt8>, isNew: Bool, isMended: Bool) -> [(kind: String, body: ArraySlice<UInt8>)] {
        var all: [(String, ArraySlice<UInt8>)] = [], at = bytes.startIndex
        while bytes.endIndex - at > 10, bytes[at] != 0 {
            guard let size = size(bytes, at: at, isNew: isNew) else { break }
            let body = at + 10
            let kind = String(decoding: bytes[at..<at + 4], as: UTF8.self), flags = bytes[at + 9]
            at = body + size
            // Packed or locked frames are left out.
            guard kind == "CHAP" || kind == "TIT2", flags & (isNew ? 0x0C : 0xC0) == 0 else { continue }
            var inside = bytes[body..<body + size]
            if isNew, flags & 0x01 != 0 { inside = inside.dropFirst(4) }
            if isNew, isMended || flags & 0x02 != 0 { inside = plain(inside)[...] }
            all.append((kind, inside))
        }
        return all
    }

    /// How long the frame here is. 2.4 has its own way to write that, but ffmpeg writes chapters the old way: the one after which something sensible comes is right.
    private static func size(_ bytes: ArraySlice<UInt8>, at: Int, isNew: Bool) -> Int? {
        let body = at + 10, old = number(bytes[(at + 4)...], bits: 8), sizes = isNew && old > 127 ? [number(bytes[(at + 4)...], bits: 7), old] : [old]
        let fit = sizes.filter { $0 > 0 && $0 <= bytes.endIndex - body }
        return fit.first { size in
            let next = bytes[(body + size)...].prefix(4)
            return next.allSatisfy { $0 == 0 } || next.count == 4 && next.allSatisfy { (65...90).contains($0) || (48...57).contains($0) }
        } ?? fit.first
    }

    private static func number(_ bytes: ArraySlice<UInt8>, bits: Int) -> Int { bytes.prefix(4).reduce(0) { $0 << bits | Int($1) & (1 << bits - 1) } }

    /// Without the noughts that were put in after each 255.
    private static func plain(_ bytes: ArraySlice<UInt8>) -> [UInt8] {
        var out: [UInt8] = [], last: UInt8 = 0
        out.reserveCapacity(bytes.count)
        for byte in bytes {
            if last != 255 || byte != 0 { out.append(byte) }
            last = byte
        }
        return out
    }

    private static func text(_ body: ArraySlice<UInt8>) -> String? {
        guard let kind = body.first else { return nil }
        let bytes = Data(body.dropFirst())
        let text: String? = switch kind {
        case 0: String(data: bytes, encoding: .isoLatin1)
        case 1: String(data: bytes, encoding: .utf16)
        case 2: String(data: bytes, encoding: .utf16BigEndian)
        default: String(data: bytes, encoding: .utf8)
        }
        return text?.split(separator: "\0").first.map(String.init)
    }
}
