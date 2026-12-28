import Foundation

/// Where the listener is in a book, and which stretches of it have been played.
public struct Place: Codable, Equatable, Sendable {
    public var seconds: Double
    public var heard: [ClosedRange<Double>]
    public var saved: Date

    public init(seconds: Double = 0, heard: [ClosedRange<Double>] = [], saved: Date = .now) {
        self.seconds = seconds
        self.heard = heard
        self.saved = saved
    }
}

/// One small file a book, written whole and swapped in. It outlives the book's audio.
public actor PlaceStore {
    private let folder: URL
    /// Books opened while their place file was there but could not be read. The player began them at the start, so their
    /// place is not saved until the book is opened again with its place read, even if the file can be read meanwhile.
    private var unreadable: Set<UUID> = []

    public init(folder: URL) {
        self.folder = folder.appending(path: "Places")
    }

    public func place(for book: UUID) -> Place {
        if case .kept(let place) = SavedFile.read(Place.self, from: file(book)) { return place }
        return Place(saved: .distantPast)
    }

    /// How far into each of these books the listener is. For the whole library at once: a file is read only when it has changed.
    public func seconds(for books: [UUID]) -> [UUID: Double] {
        var changed: [UUID: Date] = [:]
        for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { continue }
            changed[id] = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        }
        var all: [UUID: Double] = [:]
        for id in books {
            guard let date = changed[id] else { all[id] = 0; continue }
            if let known = known[id], known.changed == date { all[id] = known.seconds; continue }
            let seconds = place(for: id).seconds
            known[id] = (date, seconds)
            all[id] = seconds
        }
        return all
    }
    private var known: [UUID: (changed: Date, seconds: Double)] = [:]

    /// The place to open a book at, for the player. One that cannot be read is begun at the start and not saved over.
    public func placeToOpen(for book: UUID) -> Place {
        switch SavedFile.read(Place.self, from: file(book)) {
        case .kept(let place): unreadable.remove(book); return place
        case .missing: unreadable.remove(book); return Place(saved: .distantPast)
        case .unreadable: unreadable.insert(book); return Place(saved: .distantPast)
        }
    }

    public func save(_ place: Place, for book: UUID) throws {
        guard !unreadable.contains(book) else { throw SavedFileUnreadable(file(book)) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(place).write(to: file(book), options: .atomic)
    }

    private func file(_ book: UUID) -> URL { folder.appending(path: "\(book.uuidString).json") }
}

/// Notes that the book has played to `place`. A jump, forward or back, starts a new stretch.
public func hear(_ place: Double, in heard: inout [ClosedRange<Double>]) {
    if let last = heard.last, place >= last.upperBound, place - last.upperBound < 10 {
        heard[heard.count - 1] = last.lowerBound...place
    } else {
        heard.append(place...place)
    }
}
