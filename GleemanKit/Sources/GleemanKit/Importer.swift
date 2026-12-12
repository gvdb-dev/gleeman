import CryptoKit
import Foundation

public enum ImportError: Error, Equatable {
    /// The file has copy protection.
    case protected
    case notAudio
    /// The same file is already a book in the library.
    case alreadyHere(UUID)
}

/// Turns a file into a book in the library, with the file inside the app.
public struct Importer: Sendable {
    private let library: Library
    private let reader: any BookReader

    public init(library: Library, reader: any BookReader) {
        self.library = library
        self.reader = reader
    }

    /// Copies the file in, or moves it. If anything fails, no book is added and nothing is left behind.
    public func add(_ url: URL, move: Bool) async throws -> Book {
        let print = try fingerprint(of: url)
        if let twin = await library.books().first(where: { $0.files.contains { $0.fingerprint == print } }) { throw ImportError.alreadyHere(twin.id) }
        let found = try await reader.read(url)
        if found.isProtected { throw ImportError.protected }
        guard found.duration > 0 else { throw ImportError.notAudio }

        let id = await library.id(forFingerprint: print), folder = library.folder(for: id), files = FileManager.default
        let name = url.lastPathComponent, title = found.title ?? url.deletingPathExtension().lastPathComponent
        let book = Book(id: id, title: title, author: found.author ?? "", narrator: found.narrator ?? "", series: found.series, seriesNumber: found.seriesNumber,
                        files: [BookFile(name: name, duration: found.duration, fingerprint: print)],
                        chapters: tidy(found.chapters, duration: found.duration, bookTitle: title), hasCover: found.cover != nil)
        do {
            try? files.removeItem(at: folder)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try files.copyItem(at: url, to: folder.appending(path: name))
            try found.cover?.write(to: folder.appending(path: "cover.jpg"), options: .atomic)
            try await library.add(book)
        } catch LibraryError.alreadyHere(let twin) {
            // The same file was being added at the same moment, and got there first.
            try? files.removeItem(at: folder)
            throw ImportError.alreadyHere(twin)
        } catch {
            try? files.removeItem(at: folder)
            throw error
        }
        if move { try? files.removeItem(at: url) }
        return book
    }

    /// Reads a linked book's copy, newly fetched, and fills in what the file says. A file Gleeman cannot play is freed again.
    public func fill(_ id: UUID, size: Int64, modified: Date?) async throws -> Book {
        guard let book = await library.book(id), let file = book.files.first else { throw ImportError.notAudio }
        let folder = library.folder(for: id)
        do {
            let found = try await reader.read(folder.appending(path: file.name))
            if found.isProtected { throw ImportError.protected }
            guard found.duration > 0 else { throw ImportError.notAudio }
            if let cover = found.cover { try cover.write(to: folder.appending(path: "cover.jpg"), options: .atomic) }
            let title = found.title ?? book.title
            try await library.update(id) {
                $0.title = title
                $0.author = found.author ?? $0.author
                $0.narrator = found.narrator ?? $0.narrator
                $0.series = found.series ?? $0.series
                $0.seriesNumber = found.seriesNumber ?? $0.seriesNumber
                $0.files[0].duration = found.duration
                $0.chapters = tidy(found.chapters, duration: found.duration, bookTitle: title)
                $0.hasCover = found.cover != nil || $0.hasCover
                $0.link?.size = size
                $0.link?.modified = modified
            }
        } catch {
            library.free(book)
            throw error
        }
        return await library.book(id) ?? book
    }
}

/// The file's size, and a digest of its first and last mebibyte: the same for the same file wherever it comes from.
public func fingerprint(of url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url), piece = 1 << 20
    defer { try? handle.close() }
    let size = try handle.seekToEnd()
    var hash = SHA256()
    try handle.seek(toOffset: 0)
    hash.update(data: try handle.read(upToCount: piece) ?? Data())
    if size > UInt64(piece) {
        try handle.seek(toOffset: size - UInt64(piece))
        hash.update(data: try handle.read(upToCount: piece) ?? Data())
    }
    return "\(size)-" + hash.finalize().map { String(format: "%02x", $0) }.joined()
}

/// Chapters in order, the first starting at zero, each with a title. Never empty.
public func tidy(_ raw: [RawChapter], duration: Double, bookTitle: String) -> [Chapter] {
    let kept = raw.filter { $0.start.isFinite && $0.start < duration }.sorted { $0.start < $1.start }
    guard !kept.isEmpty else { return [Chapter(title: bookTitle, start: 0)] }
    return kept.enumerated().map { index, chapter in
        let title = chapter.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Chapter(title: title.isEmpty ? "Chapter \(index + 1)" : title, start: index == 0 ? 0 : max(0, chapter.start))
    }
}
