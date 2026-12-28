import AVFoundation

/// A chapter as a file gives it, before it is tidied.
public struct RawChapter: Equatable, Sendable {
    public var title: String?
    public var start: Double

    public init(title: String?, start: Double) {
        self.title = title
        self.start = start
    }
}

/// What a file says about itself.
public struct Found: Equatable, Sendable {
    public var title: String?
    public var author: String?
    public var narrator: String?
    public var series: String?
    public var seriesNumber: Double?
    public var chapters: [RawChapter]
    public var duration: Double
    public var cover: Data?
    public var isProtected: Bool
    /// The file's own title, when it is one part of a book.
    public var part: String?
    public var track: Int?
    /// A sound suggested for the book, from a tag VoxCarrel wrote.
    public var sound: Sound?
    public var numbers: BookNumbers?

    public init(title: String? = nil, author: String? = nil, narrator: String? = nil, series: String? = nil, seriesNumber: Double? = nil,
                chapters: [RawChapter] = [], duration: Double, cover: Data? = nil, isProtected: Bool = false, part: String? = nil, track: Int? = nil) {
        self.title = title
        self.author = author
        self.narrator = narrator
        self.series = series
        self.seriesNumber = seriesNumber
        self.chapters = chapters
        self.duration = duration
        self.cover = cover
        self.isProtected = isProtected
        self.part = part
        self.track = track
    }
}

public protocol BookReader: Sendable {
    func read(_ url: URL) async throws -> Found
}

/// Reads a file with AVFoundation. Throws `ImportError.notAudio` for a file it cannot open.
public struct AVBookReader: BookReader {
    /// Measures a file's length exactly, which is slower. Needed when files are played end to end.
    private let precise: Bool

    public init(precise: Bool = false) { self.precise = precise }

    /// How long a file says it is. None for more than 10,000 hours: no book is, and what is worked out from it would have no end.
    static func length(_ said: Double) -> Double { said > 0 && said <= 36_000_000 ? said : 0 }

    public func read(_ url: URL) async throws -> Found {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: precise])
        do {
            let (time, protected, common, all) = try await asset.load(.duration, .hasProtectedContent, .commonMetadata, .metadata)
            var found = Found(duration: Self.length(time.seconds), isProtected: protected)
            // The album is the book. A file's own title is often only the name of one part.
            found.title = try await text(common, .commonIdentifierAlbumName)
            found.part = try await text(common, .commonIdentifierTitle)
            if found.title == nil { found.title = found.part }
            found.track = await Self.track(all)
            found.author = try await text(common, .commonIdentifierArtist)
            // Audiobook files usually keep the narrator in the composer field.
            found.narrator = try await text(all, .iTunesMetadataComposer)
            if found.narrator == nil { found.narrator = try await text(all, .id3MetadataComposer) }
            let (tags, own) = await Self.tags(all)
            (found.series, found.seriesNumber) = Self.series(tags, own)
            // "com.gleeman.eq" is read by its last part, as the other tags of this kind are.
            found.sound = tags["eq"].flatMap(Sound.suggestion(fromTag:))
            found.numbers = BookNumbers(isbn: tags["ISBN"] ?? own["ISBN"], asin: tags["ASIN"] ?? own["ASIN"])
            if let art = AVMetadataItem.metadataItems(from: common, filteredByIdentifier: .commonIdentifierArtwork).first {
                found.cover = try? await art.load(.dataValue)
            }
            found.chapters = (try? await FileChapters.read(asset)) ?? []
            return found
        } catch {
            throw ImportError.notAudio
        }
    }

    /// "itlk/com.apple.iTunes.SERIES-PART" is SERIES-PART, "itsk/%A9mvn" is ©mvn, and MP3's names are given their M4B ones.
    static func shortName(_ identifier: String?) -> String? {
        guard let identifier, let slash = identifier.firstIndex(of: "/") else { return nil }
        // The copyright sign in these names is written as one Latin-1 byte, which is not valid UTF-8.
        let raw = identifier[identifier.index(after: slash)...].replacingOccurrences(of: "%A9", with: "©")
        var name = raw.removingPercentEncoding ?? raw
        if name.hasPrefix("com."), let dot = name.lastIndex(of: ".") { name = String(name[name.index(after: dot)...]) }
        return ["MVNM": "©mvn", "MVIN": "©mvi", "TIT1": "©grp", "GRP1": "©grp", "grup": "©grp"][name] ?? (name.isEmpty ? nil : name)
    }

    /// Only the series a file names, which is quicker than reading all of it.
    public func series(of url: URL) async throws -> (name: String?, number: Double?) {
        let (tags, own) = await Self.tags(try await AVURLAsset(url: url).load(.metadata))
        return Self.series(tags, own)
    }

    /// Only the chapters a file has, none when it has none. Throws for one that cannot be read.
    public func chapters(of url: URL) async throws -> [RawChapter] {
        try await FileChapters.read(AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: precise]))
    }

    /// What the tags say, by their short names, and by name what an MP3 says in tags of its own.
    private static func tags(_ items: [AVMetadataItem]) async -> (tags: [String: String], own: [String: String]) {
        var tags: [String: String] = [:], own: [String: String] = [:]
        for item in items {
            let identifier = item.identifier?.rawValue ?? ""
            // An MP3 keeps all tags of this kind under one name, and says which it is beside the value.
            if identifier.hasSuffix("/TXXX"), let extra = try? await item.load(.extraAttributes), let name = extra[.info] as? String {
                own[name.uppercased()] = try? await item.load(.stringValue)
            }
            guard let name = shortName(identifier) else { continue }
            // Of two groupings, the one with a number is the series.
            if let known = tags[name], name != "©grp" || known.contains("#") { continue }
            var value = try? await item.load(.stringValue)
            // The system gives these as they are in the file.
            if value == nil, ["id3/MVNM", "id3/MVIN", "id3/GRP1"].contains(identifier) { value = (try? await item.load(.dataValue)).flatMap(frameText) }
            // "3/9" is the third of nine.
            if identifier == "id3/MVIN" { value = value?.split(separator: "/").first.map(String.init) }
            guard let value, tags[name] == nil || value.contains("#") else { continue }
            tags[name] = value
        }
        return (tags, own)
    }

    private static func series(_ tags: [String: String], _ own: [String: String]) -> (name: String?, number: Double?) {
        seriesTags(tags.merging(own.filter { ["SERIES", "SERIES-PART", "PART"].contains($0.key) }) { first, _ in first })
    }

    /// The text of an MP3's frame: a byte for how it is written, then the letters, up to a nought.
    static func frameText(_ frame: Data) -> String? {
        guard let kind = frame.first else { return nil }
        let letters = frame.dropFirst()
        let text: String? = switch kind {
        case 0: String(data: letters, encoding: .isoLatin1)
        case 1: letters.count < 4 ? nil : String(data: letters, encoding: .utf16)
        case 2: String(data: letters, encoding: .utf16BigEndian)
        case 3: String(data: letters, encoding: .utf8)
        default: nil
        }
        return text?.split(separator: "\0", omittingEmptySubsequences: false).first.flatMap { $0.isEmpty ? nil : String($0) }
    }

    /// The track number: "3/24" in an MP3, eight bytes in an M4A.
    static func track(_ items: [AVMetadataItem]) async -> Int? {
        for item in items {
            guard let name = item.identifier?.rawValue else { continue }
            if name.hasSuffix("/TRCK") || name.hasSuffix("/TRK"), let value = try? await item.load(.stringValue) {
                return Int(value.split(separator: "/").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? "")
            }
            if name.hasSuffix("/trkn"), let data = try? await item.load(.dataValue), data.count >= 4 { return Int(data[data.startIndex + 2]) << 8 | Int(data[data.startIndex + 3]) }
        }
        return nil
    }

    private func text(_ items: [AVMetadataItem], _ identifier: AVMetadataIdentifier) async throws -> String? {
        guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier).first else { return nil }
        let value = try? await item.load(.stringValue)
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
