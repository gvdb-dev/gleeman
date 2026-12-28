import Foundation

/// What became of a place that was to be said to an Audiobookshelf server.
public enum Saying: Equatable, Sendable {
    /// It is there, or there is nothing left to say.
    case arrived
    /// The listener went on elsewhere since the two were last in step. Nothing was said; they are asked which place counts.
    case apart(RemotePlace)
    /// The server could not be asked. It goes on waiting.
    case waits
}

/// Audiobookshelf takes any place it is given, also one older than the place it has, so what it has is looked at first.
/// VoxCarrel leaves an older place alone by itself.
extension Step {
    /// The server's place, when somebody else put it there and it is too far from mine to pass over.
    /// Compared with what both had when last in step, not by the time, so a clock that is wrong changes nothing.
    public static func apart(_ theirs: RemotePlace?, mine: Double, shared: [Double]) -> RemotePlace? {
        // The very beginning is no place worth asking about.
        guard let theirs, theirs.seconds >= 1, abs(theirs.seconds - mine) > 30 else { return nil }
        return shared.contains { abs($0 - theirs.seconds) < 2 } ? nil : theirs
    }

    /// Says a place that waits, unless the listener has been elsewhere in the book since. `before` is what an earlier Gleeman said last.
    public static func say(_ place: WaitingPlace, duration: Double, shared: SharedPlaces, before: Double? = nil, isolation: isolated (any Actor)? = #isolation,
                           ask: (_ method: String, _ body: Data?) async throws -> (data: Data, status: Int)) async -> Saying {
        guard let held = try? await ask("GET", nil), held.status == 200 || held.status == 404 else { return .waits }
        var theirs: RemotePlace?
        if held.status == 200 {
            guard let place = try? Shelf.place(inProgress: held.data) else { return .waits }
            theirs = place
        }
        guard let known = await shared.places(of: place.book, before: before) else { return .waits }
        if let theirs = apart(theirs, mine: place.seconds, shared: known) { return .apart(theirs) }
        let isFinished = theirs?.finished == true
        // Finished there after this was heard here: an older place would only take that back.
        if isFinished, !place.finished, let at = theirs?.at, at > place.at { return .arrived }
        // "Not finished" said of a finished book puts it back to the start there, so it is left unsaid: the place says it.
        guard let body = try? body(seconds: place.seconds, duration: duration, finished: isFinished && !place.finished ? nil : place.finished, at: place.at) else { return .waits }
        return await send(body, place.book, at: place.seconds, over: theirs, shared: shared, ask: ask) ? .arrived : .waits
    }

    /// Says that a book was finished here. The place goes with it only when the server's own is not from elsewhere.
    public static func sayFinished(_ book: UUID, seconds: Double, duration: Double, at: Date, theirs: RemotePlace?, shared: SharedPlaces, before: Double? = nil,
                                   isolation: isolated (any Actor)? = #isolation, ask: (_ method: String, _ body: Data?) async throws -> (data: Data, status: Int)) async {
        if apart(theirs, mine: seconds, shared: await shared.places(of: book, before: before) ?? []) != nil {
            _ = try? await ask("PATCH", Data(#"{"isFinished":true}"#.utf8))
        } else if let body = try? body(seconds: seconds, duration: duration, finished: true, at: at) {
            _ = await send(body, book, at: seconds, over: theirs, shared: shared, ask: ask)
        }
    }

    private static func send(_ body: Data, _ book: UUID, at seconds: Double, over theirs: RemotePlace?, shared: SharedPlaces, isolation: isolated (any Actor)? = #isolation,
                             ask: (_ method: String, _ body: Data?) async throws -> (data: Data, status: Int)) async -> Bool {
        // Noted first, with the place it goes over: it may arrive though its answer never does, or not arrive at all.
        try? await shared.saying(book, at: seconds, over: theirs?.seconds)
        guard let answer = try? await ask("PATCH", body), answer.status == 200 else { return false }
        try? await shared.settle(book, at: seconds)
        return true
    }
}

/// The place each book had on both sides when they were last in step, kept on disk.
public actor SharedPlaces {
    private let file: URL
    /// The place shared last, then one said since whose answer has not come.
    private var shared: [UUID: [Double]]
    /// The file was there but could not be read: it is not written over until it can be.
    private var unreadable: Bool

    public init(folder: URL) {
        file = folder.appending(path: "shared-places.json")
        switch SavedFile.read([UUID: [Double]].self, from: file) {
        case .kept(let kept): shared = kept; unreadable = false
        case .missing: shared = [:]; unreadable = false
        case .unreadable: shared = [:]; unreadable = true
        }
    }

    /// What the server may have of this phone's. `before` counts while nothing is noted here. Nil while the file cannot be read, as before the first unlock.
    func places(of book: UUID, before: Double?) -> [Double]? {
        takeUp()
        if unreadable, shared[book] == nil { return nil }
        return shared[book] ?? before.map { [$0] } ?? []
    }
    /// `theirs` is what the server had just now, by then known to be no news. Older tries are settled by it.
    func saying(_ book: UUID, at seconds: Double, over theirs: Double?) throws {
        takeUp()
        let new = [theirs, seconds].compactMap { $0 }
        guard shared[book] != new else { return }
        shared[book] = new
        try save()
    }
    /// Both sides are in step here: it arrived, or the listener has said what to do about it.
    public func settle(_ book: UUID, at seconds: Double) throws {
        takeUp()
        shared[book] = [seconds]
        try save()
    }

    private func takeUp() {
        guard unreadable else { return }
        switch SavedFile.read([UUID: [Double]].self, from: file) {
        case .kept(let kept): shared = kept.merging(shared) { $1 }; unreadable = false
        case .missing: unreadable = false
        case .unreadable: break
        }
    }
    private func save() throws {
        guard !unreadable else { throw SavedFileUnreadable(file) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(shared).write(to: file, options: .atomic)
    }
}
