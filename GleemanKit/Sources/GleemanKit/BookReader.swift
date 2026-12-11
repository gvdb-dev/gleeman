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

    public init(title: String? = nil, author: String? = nil, narrator: String? = nil, series: String? = nil, seriesNumber: Double? = nil,
                chapters: [RawChapter] = [], duration: Double, cover: Data? = nil, isProtected: Bool = false) {
        self.title = title
        self.author = author
        self.narrator = narrator
        self.series = series
        self.seriesNumber = seriesNumber
        self.chapters = chapters
        self.duration = duration
        self.cover = cover
        self.isProtected = isProtected
    }
}

public protocol BookReader: Sendable {
    func read(_ url: URL) async throws -> Found
}

/// Reads a file with AVFoundation. Throws `ImportError.notAudio` for a file it cannot open.
public struct AVBookReader: BookReader {
    public init() {}

    public func read(_ url: URL) async throws -> Found {
        let asset = AVURLAsset(url: url)
        do {
            let (time, protected, common, all) = try await asset.load(.duration, .hasProtectedContent, .commonMetadata, .metadata)
            var found = Found(duration: time.seconds.isFinite ? time.seconds : 0, isProtected: protected)
            // The album is the book. A file's own title is often only the name of one part.
            found.title = try await text(common, .commonIdentifierAlbumName)
            if found.title == nil { found.title = try await text(common, .commonIdentifierTitle) }
            found.author = try await text(common, .commonIdentifierArtist)
            // Audiobook files usually keep the narrator in the composer field.
            found.narrator = try await text(all, .iTunesMetadataComposer)
            if found.narrator == nil { found.narrator = try await text(all, .id3MetadataComposer) }
            var tags: [String: String] = [:]
            for item in all {
                guard let name = Self.shortName(item.identifier?.rawValue), tags[name] == nil, let value = try? await item.load(.stringValue) else { continue }
                tags[name] = value
            }
            (found.series, found.seriesNumber) = seriesTags(tags)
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

    private func text(_ items: [AVMetadataItem], _ identifier: AVMetadataIdentifier) async throws -> String? {
        guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier).first else { return nil }
        let value = try? await item.load(.stringValue)
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
