import GleemanKit
import SwiftUI

/// Fetching books to this phone ahead of listening: a few at a time, in the order asked, with a way to stop.
extension Model {
    /// The size of a book's files where they are, when that is known.
    func size(of book: Book) -> Int64? { sizes[book.id] ?? book.link?.size }

    /// Whether this phone has room for these books, with some to spare.
    func hasRoom(for books: [Book]) -> Bool {
        let needed = books.reduce(Int64(0)) { $0 + (size(of: $1) ?? 0) }
        let free = (try? library.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? .max
        return Fetching.hasRoom(needed: needed, free: free)
    }

    /// Fetches books the listener asked for, without playing them. They are kept from then on.
    func fetchAhead(_ asked: [Book]) async {
        let waiting = Set(queue), wanted = asked.filter { $0.link != nil && away.contains($0.id) && !waiting.contains($0.id) }
        guard !wanted.isEmpty else { return }
        guard hasRoom(for: wanted) else {
            let bytes = wanted.compactMap { self.size(of: $0) }.reduce(0, +)
            importProblem = ("Not enough room on this iPhone", "\(wanted.count == 1 ? "\u{201C}\(wanted[0].title)\u{201D} needs" : "These \(wanted.count) books need") \(Fetching.size(bytes)). Nothing was fetched.")
            return
        }
        do { try await library.update(wanted.filter { $0.keep != true }.map(\.id)) { $0.keep = true } } catch {
            await log.write("keep not saved", ["why": "\(error)"])
        }
        await log.write("fetch asked", ["books": String(wanted.count)])
        await refresh()
        enqueue(wanted.map(\.id), byHand: true)
    }

    /// Adds books to those being fetched. Ones fetched by themselves are quiet if they fail.
    func enqueue(_ ids: [UUID], byHand: Bool = false) {
        let waiting = Set(queue), new = ids.filter { !waiting.contains($0) && away.contains($0) && (byHand || !unplayable.contains($0)) }
        guard !new.isEmpty else { return }
        queue += new
        batch.total += new.count
        // One asked for by hand says so when it fails, also when it was fetched by itself before.
        if byHand { quietFetches.subtract(new) } else { quietFetches.formUnion(new) }
        pump()
    }

    /// Starts on the next books, as many as are fetched at once.
    func pump() {
        // A book that arrived some other way, such as by being played, is done.
        for id in queue where !away.contains(id) && fetchTasks[id] == nil && !fetching.contains(id) { finished(id, arrived: true) }
        var why: String?
        let known = byID
        let free = queue.filter { id in
            guard fetchTasks[id] == nil, let book = known[id] else { return false }
            if let wait = fetchWaits[id], wait.until > .now { why = why ?? wait.why; return false }
            if let hold = extensions.holdFetch.lazy.compactMap({ $0(self, book) }).first { why = why ?? hold; return false }
            return true
        }
        for id in Fetching.next(queue: free, running: Set(fetchTasks.keys)) {
            guard let book = known[id] else { continue }
            fetchWaits[id] = nil
            fetchTasks[id] = Task {
                let got = await fetch(book, quiet: quietFetches.contains(id), waits: true)
                // One that was stopped has been let go of already, and another may have been begun in its place.
                if Task.isCancelled { return }
                fetchTasks[id] = nil
                // One that only could not be reached stays asked for, and is tried again.
                if got != nil { fetchTries[id] = nil }
                if got != nil || fetchWaits[id] == nil { finished(id, arrived: got != nil) }
                pump()
            }
        }
        held = fetchTasks.isEmpty && !queue.isEmpty ? why : nil
        if queue.isEmpty {
            batch = (0, 0)
            quietFetches = []
            retrying?.cancel()
            retrying = nil
        } else if retrying == nil {
            retrying = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(10))
                    self?.pump()
                }
            }
        }
    }

    private func finished(_ id: UUID, arrived: Bool) {
        queue.removeAll { $0 == id }
        fetchWaits[id] = nil
        quietFetches.remove(id)
        if arrived { batch.done += 1 } else { batch.total = max(batch.done, batch.total - 1) }
    }

    /// Stops fetching one book. Unticking it too means it is no longer kept by hand.
    func stopFetching(_ id: UUID, untick: Bool = true) {
        guard queue.contains(id) || fetchTasks[id] != nil else { return }
        fetchTasks[id]?.cancel()
        fetchTasks[id] = nil
        finished(id, arrived: false)
        if untick { Task { try? await library.update(id) { if $0.keep == true { $0.keep = nil } }; await refresh() } }
        pump()
    }

    /// Stops all fetching. What has arrived whole is kept.
    func stopAllFetching() {
        // All at once: one after another, each made room for the next to begin, and the library was saved for every one.
        let ids = queue
        for task in fetchTasks.values { task.cancel() }
        fetchTasks = [:]
        fetchWaits = [:]
        queue = []
        pump()
        Task {
            do { try await library.update(ids) { if $0.keep == true { $0.keep = nil } } } catch { await log.write("keep not saved", ["why": "\(error)"]) }
            await refresh()
            await log.write("fetching stopped")
        }
    }

    /// The books by their IDs: looked up one by one, thousands of books asked for would be millions of steps.
    private var byID: [UUID: Book] { Dictionary(books.map { ($0.id, $0) }) { first, _ in first } }

    /// How much is still to arrive, where sizes are known.
    var bytesLeft: Int64? {
        guard !queue.isEmpty else { return nil }
        let known = byID
        let sizes = queue.compactMap { id in known[id].flatMap { book in size(of: book).map { Int64(Double($0) * (1 - (arrived[id] ?? 0))) } } }
        return sizes.isEmpty ? nil : sizes.reduce(0, +)
    }

    /// Where a book that is not on this phone is: "On your Mac", "In Audiobooks".
    func place(of book: Book) -> String {
        extensions.whereabouts.lazy.compactMap { $0(self, book) }.first ?? folders.first { $0.id == book.link?.folder }.map { "In \($0.name)" } ?? "Not on this iPhone"
    }

    /// The line shown while books are being fetched.
    var fetchingLine: Fetching.Line {
        let known = byID, places = Set(queue.compactMap { known[$0].map(place) })
        return Fetching.line(total: max(batch.total, queue.count), done: batch.done, bytesLeft: bytesLeft, held: held, from: places.count == 1 ? places.first.flatMap { $0 == "Not on this iPhone" ? nil : $0 } : nil)
    }

    /// Under a book's title in the library when it is not on this phone: where it is, or how its fetching is going.
    func whereLine(_ book: Book) -> String? {
        if fetching.contains(book.id) { return Fetching.progress(fraction: arrived[book.id], size: size(of: book)) }
        if queue.contains(book.id) { return Fetching.waiting(size: size(of: book)) }
        guard away.contains(book.id) else { return nil }
        return Fetching.whereabouts(place: place(of: book), size: size(of: book))
    }
}
