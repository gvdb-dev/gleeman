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

        let id = await library.claim(forFiles: [print]), folder = library.folder(for: id), files = FileManager.default
        let name = url.lastPathComponent, title = found.title ?? url.deletingPathExtension().lastPathComponent
        var book = Book(id: id, title: title, author: found.author ?? "", narrator: found.narrator ?? "", series: found.series, seriesNumber: found.seriesNumber,
                        files: [BookFile(name: name, duration: found.duration, fingerprint: print)],
                        chapters: tidy(found.chapters, duration: found.duration, bookTitle: title), hasCover: found.cover != nil)
        book.suggested = found.sound
        book.numbers = found.numbers
        do {
            try? files.removeItem(at: folder)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try files.copyItem(at: url, to: folder.appending(path: name))
            try found.cover?.write(to: folder.appending(path: "cover.jpg"), options: .atomic)
            try await library.add(book)
        } catch LibraryError.alreadyHere(let twin) {
            // The same file was being added at the same moment, and got there first.
            try? files.removeItem(at: folder)
            await library.release(id)
            throw ImportError.alreadyHere(twin)
        } catch {
            try? files.removeItem(at: folder)
            await library.release(id)
            throw error
        }
        if move { try? files.removeItem(at: url) }
        return book
    }

    /// A picture beside a book's files. One of more than 50 MB is no cover, and reading it whole could take all the memory there is.
    private static func picture(_ url: URL) -> Data? {
        let url = url.resolvingSymlinksInPath()
        guard let about = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), about.isRegularFile == true, let size = about.fileSize, size <= 50 << 20 else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Adds files, already in order, as one book: each file a chapter. All of them, or none.
    public func add(together urls: [URL], move: Bool) async throws -> Book {
        let prints = try urls.map(fingerprint(of:))
        if let twin = await library.books().first(where: { $0.files.contains { prints.contains($0.fingerprint) } }) { throw ImportError.alreadyHere(twin.id) }
        var founds: [Found] = []
        for url in urls {
            let found = try await reader.read(url)
            if found.isProtected { throw ImportError.protected }
            guard found.duration > 0 else { throw ImportError.notAudio }
            founds.append(found)
        }
        let id = await library.claim(forFiles: prints), folder = library.folder(for: id), files = FileManager.default
        let names = urls.map(\.lastPathComponent), source = urls[0].deletingLastPathComponent()
        let title = founds.compactMap(\.title).first ?? Parts.title(names: names, directory: source.lastPathComponent)
        // The files' own picture, else one beside them.
        let cover = founds.compactMap(\.cover).first ?? ["cover.jpg", "folder.jpg", "cover.png", "folder.png"].lazy.compactMap { Self.picture(source.appending(path: $0)) }.first
        var book = Book(id: id, title: title, author: founds.compactMap(\.author).first ?? "", narrator: founds.compactMap(\.narrator).first ?? "",
                        series: founds.compactMap(\.series).first, seriesNumber: founds.compactMap(\.seriesNumber).first,
                        files: zip(names, zip(founds, prints)).map { BookFile(name: $0, duration: $1.0.duration, fingerprint: $1.1) },
                        chapters: Self.chapters(names: names, founds: founds, title: title), hasCover: cover != nil)
        book.suggested = founds.compactMap(\.sound).first
        book.numbers = BookNumbers.shared(founds.map(\.numbers))
        do {
            try? files.removeItem(at: folder)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            for url in urls { try files.copyItem(at: url, to: folder.appending(path: url.lastPathComponent)) }
            try cover?.write(to: folder.appending(path: "cover.jpg"), options: .atomic)
            try await library.add(book)
        } catch LibraryError.alreadyHere(let twin) {
            try? files.removeItem(at: folder)
            await library.release(id)
            throw ImportError.alreadyHere(twin)
        } catch {
            try? files.removeItem(at: folder)
            await library.release(id)
            throw error
        }
        if move { for url in urls { try? files.removeItem(at: url) } }
        return book
    }

    /// Books that are listed without their audio, as after the phone was restored from a backup, get their files back, each file to its
    /// own book, and stay as they are known. `left` are the files that no book misses, and `failed` those that could not be copied:
    /// both are still there.
    @concurrent public func giveBack(_ urls: [URL], move: Bool) async -> (books: [Book], left: [URL], failed: [(url: URL, why: any Error)]) {
        let files = FileManager.default
        // One in a folder, a cloud or on a server is fetched from there.
        let lacking = await library.books().filter { $0.link == nil && !library.hasAudio($0) }
        guard !lacking.isEmpty else { return ([], urls, []) }
        // The same file can be in a book twice.
        // One that came from a server is known by what was read of its files while they were here.
        let owners = Dictionary(grouping: lacking.flatMap { book in zip(book.files, MapDoor(book, in: library).prints).filter { !$0.0.name.isEmpty }.map { (print: $0.1, book: book, name: $0.0.name) } }, by: \.print)
        // Where that was never read, a book is known by all the files it misses, together in one place, of its names and its lengths. One
        // file of a name like "01" says too little, and so do files that fit two books.
        let prints = Dictionary(urls.map { ($0, try? fingerprint(of: $0)) }, uniquingKeysWith: { a, _ in a })
        let nameless = lacking.filter { MapDoor($0, in: library).prints.contains(where: MapDoor.standsIn) }
        var named: [URL: (print: String, book: Book, name: String)] = [:]
        if !nameless.isEmpty {
            let known = Set(await library.books().flatMap { $0.files.map(\.fingerprint) }).union(owners.keys)
            var fits: [URL: [(print: String, book: Book, name: String)]] = [:]
            for (_, near) in Dictionary(grouping: urls.filter { url in prints[url]??.isEmpty == false && !known.contains(prints[url]!!) }, by: { $0.deletingLastPathComponent() }) {
                let there = Dictionary(near.map { ($0.lastPathComponent, $0) }, uniquingKeysWith: { a, _ in a })
                var lengths: [URL: Double] = [:]
                for book in nameless {
                    let missing = book.files.filter { !$0.name.isEmpty && !files.fileExists(atPath: library.folder(for: book.id).appending(path: $0.name).path) }
                    guard !missing.isEmpty, missing.allSatisfy({ there[$0.name] != nil }) else { continue }
                    var fit = true
                    for file in missing where fit {
                        let url = there[file.name]!
                        if lengths[url] == nil { lengths[url] = (try? await reader.read(url).duration) ?? 0 }
                        fit = lengths[url]! > 0 && abs(lengths[url]! - file.duration) < 0.5
                    }
                    if fit { for file in missing { fits[there[file.name]!, default: []].append((file.fingerprint, book, file.name)) } }
                }
            }
            // All of a book's or none.
            let unsure = Set(fits.values.filter { $0.count > 1 }.joined().map(\.book.id))
            for (url, homes) in fits { if let one = homes.first, homes.count == 1, !unsure.contains(one.book.id) { named[url] = one } }
        }
        var books: [Book] = [], left: [URL] = [], failed: [(url: URL, why: any Error)] = []
        for url in urls {
            guard let print = prints[url] ?? nil else { left.append(url); continue }
            let homes = owners[print] ?? named[url].map { [$0] } ?? []
            guard !homes.isEmpty else { left.append(url); continue }
            var problem: (any Error)?, differs = false
            for (_, book, name) in homes {
                let folder = library.folder(for: book.id), home = folder.appending(path: name)
                // Under another name until it is whole, so half a file is never taken for the book's.
                let half = folder.appending(path: "coming-" + UUID().uuidString)
                do {
                    try files.createDirectory(at: folder, withIntermediateDirectories: true)
                    if !books.contains(book) {
                        for old in try files.contentsOfDirectory(atPath: folder.path) where old.hasPrefix("coming-") { try? files.removeItem(at: folder.appending(path: old)) }
                    }
                    // Another file under its name is not the book's, as this one is.
                    if (try? fingerprint(of: home)) == print {
                        // Only looks like the one that is here. Which of the two is damaged is not known, so both stay.
                        guard !move || sameBytes(home, url) else { differs = true; continue }
                    } else {
                        try files.copyItem(at: url, to: half)
                        try? files.removeItem(at: home)
                        try files.moveItem(at: half, to: home)
                    }
                } catch {
                    try? files.removeItem(at: half)
                    problem = error
                    continue
                }
                let picture = folder.appending(path: "cover.jpg")
                if book.hasCover, !files.fileExists(atPath: picture.path), let cover = try? await reader.read(url).cover { try? cover.write(to: picture, options: .atomic) }
                if !books.contains(book) { books.append(book) }
            }
            if let problem { failed.append((url, problem)) } else if differs { left.append(url) } else if move { try? files.removeItem(at: url) }
        }
        return (books, left, failed)
    }

    /// The files that are in no book of the library.
    @concurrent public func new(_ urls: [URL]) async -> [URL] {
        let known = Set(await library.books().flatMap { $0.files.map(\.fingerprint) })
        return urls.filter { (try? fingerprint(of: $0)).map(known.contains) != true }
    }

    /// Takes away files that are in the library already, each as part of any book. Not when that book's own are missing: then it is no copy.
    /// Every byte is compared first, as one of the two may be damaged. Answers those that only looked the same: they are still there.
    @discardableResult @concurrent public func clearCopies(_ urls: [URL]) async -> [URL] {
        let books = await library.books()
        var different: [URL] = []
        for url in urls {
            guard let print = try? fingerprint(of: url) else { continue }
            // The fingerprint first: whether a book's files are there is asked of the disk, which takes long for a whole library.
            let alike = books.filter { $0.files.contains { $0.fingerprint == print } }.filter(library.hasAudio)
                .flatMap { book in book.files.filter { $0.fingerprint == print }.map { library.folder(for: book.id).appending(path: $0.name) } }
            guard !alike.isEmpty else { continue }
            if alike.contains(where: { sameBytes($0, url) }) { try? FileManager.default.removeItem(at: url) } else { different.append(url) }
        }
        return different
    }

    private static func chapters(names: [String], founds: [Found], title: String) -> [Chapter] {
        Parts.chapters(zip(names, founds).enumerated().map { index, pair in
            (Parts.chapterTitle(fileName: pair.0, title: pair.1.part, album: title, number: index + 1), pair.1.duration, pair.1.chapters)
        })
    }

    /// Reads a linked book's copy, newly fetched, and fills in what its files say. A book Gleeman cannot play is freed again.
    public func fill(_ id: UUID, size: Int64, modified: Date?) async throws -> Book {
        guard let book = await library.book(id), !book.files.isEmpty else { throw ImportError.notAudio }
        let folder = library.folder(for: id)
        // The same file as before keeps the pauses that were found in it.
        if modified == nil || book.link?.size != size || book.link?.modified != modified { PauseCuts.forget(folder) }
        do {
            var founds: [Found] = []
            for file in book.files {
                let found = try await reader.read(folder.appending(path: file.name))
                if found.isProtected { throw ImportError.protected }
                guard found.duration > 0 else { throw ImportError.notAudio }
                founds.append(found)
            }
            let cover = founds.compactMap(\.cover).first, first = founds[0]
            if let cover { try cover.write(to: folder.appending(path: "cover.jpg"), options: .atomic) }
            let title = founds.compactMap(\.title).first ?? book.title, lengths = founds.map(\.duration)
            let chapters = founds.count == 1 ? tidy(first.chapters, duration: first.duration, bookTitle: title) : Self.chapters(names: book.files.map(\.name), founds: founds, title: title)
            let author = founds.compactMap(\.author).first, narrator = founds.compactMap(\.narrator).first
            let series = founds.compactMap(\.series).first, number = founds.compactMap(\.seriesNumber).first
            let suggested = founds.compactMap(\.sound).first
            let numbers = BookNumbers.shared(founds.map(\.numbers))
            try await library.refill(id) {
                $0.suggested = suggested ?? $0.suggested
                $0.numbers = $0.numbers ?? numbers
                $0.title = title
                $0.author = author ?? $0.author
                $0.narrator = narrator ?? $0.narrator
                $0.series = series ?? $0.series
                $0.seriesNumber = number ?? $0.seriesNumber
                for index in $0.files.indices where index < lengths.count { $0.files[index].duration = lengths[index] }
                $0.chapters = chapters
                $0.hasCover = cover != nil || $0.hasCover
                $0.link?.size = size
                $0.link?.modified = modified
            }
            await library.finishMoves(of: [id])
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

/// Whether two files hold the same, read from end to end. No when either cannot be read.
func sameBytes(_ one: URL, _ other: URL) -> Bool {
    guard let a = try? FileHandle(forReadingFrom: one), let b = try? FileHandle(forReadingFrom: other) else { return false }
    defer { try? a.close(); try? b.close() }
    guard let size = try? a.seekToEnd(), (try? b.seekToEnd()) == size, (try? a.seek(toOffset: 0)) != nil, (try? b.seek(toOffset: 0)) != nil else { return false }
    var left = size
    while left > 0 {
        // Each piece is let go of before the next is read.
        let got = autoreleasepool { () -> Int in
            let count = Int(min(left, 1 << 20))
            guard let mine = try? a.read(upToCount: count), let theirs = try? b.read(upToCount: count), mine == theirs else { return 0 }
            return mine.count
        }
        guard got > 0 else { return false }
        left -= UInt64(got)
    }
    return true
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
