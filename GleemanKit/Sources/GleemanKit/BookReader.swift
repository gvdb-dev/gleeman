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

    public func read(_ url: URL) async throws -> Found {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: precise])
        do {
            let (time, protected, common, all) = try await asset.load(.duration, .hasProtectedContent, .commonMetadata, .metadata)
            var found = Found(duration: time.seconds.isFinite ? time.seconds : 0, isProtected: protected)
            // The album is the book. A file's own title is often only the name of one part.
            found.title = try await text(common, .commonIdentifierAlbumName)
            found.part = try await text(common, .commonIdentifierTitle)
            if found.title == nil { found.title = found.part }
            found.track = await Self.track(all)
            found.author = try await text(common, .commonIdentifierArtist)
            // Audiobook files usually keep the narrator in the composer field.
            found.narrator = try await text(all, .iTunesMetadataComposer)
            if found.narrator == nil { found.narrator = try await text(all, .id3MetadataComposer) }
            var tags: [String: String] = [:]
            var own: [String: String] = [:]
            for item in all {
                // An MP3 keeps all tags of this kind under one name, and says which it is beside the value.
                if item.identifier?.rawValue.hasSuffix("/TXXX") == true, let extra = try? await item.load(.extraAttributes), let name = extra[.info] as? String {
                    own[name.uppercased()] = try? await item.load(.stringValue)
                }
                guard let name = Self.shortName(item.identifier?.rawValue), tags[name] == nil, let value = try? await item.load(.stringValue) else { continue }
                tags[name] = value
            }
            (found.series, found.seriesNumber) = seriesTags(tags)
            // "com.gleeman.eq" is read by its last part, as the other tags of this kind are.
            found.sound = tags["eq"].flatMap(Sound.suggestion(fromTag:))
            found.numbers = BookNumbers(isbn: tags["ISBN"] ?? own["ISBN"], asin: tags["ASIN"] ?? own["ASIN"])
            if let art = AVMetadataItem.metadataItems(from: common, filteredByIdentifier: .commonIdentifierArtwork).first {
                found.cover = try? await art.load(.dataValue)
            }
            for group in (try? await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: Locale.preferredLanguages)) ?? [] {
                found.chapters.append(RawChapter(title: try await text(group.items, .commonIdentifierTitle), start: group.timeRange.start.seconds))
            }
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
