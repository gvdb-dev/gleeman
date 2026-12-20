import GleemanKit
import UIKit

/// Opening a map someone sent.
extension Model {
    /// Finds the book it is for and asks. Nothing of it is kept until the listener says so.
    func openMap(_ url: URL) async {
        let read = await Task.detached { () -> SentMap? in
            let open = url.startAccessingSecurityScopedResource()
            defer { if open { url.stopAccessingSecurityScopedResource() } }
            // The largest map of a long book is a few MB.
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 64_000_000, let data = try? Data(contentsOf: url) else { return nil }
            return SentMap(data)
        }.value
        // The system's own copy, where it made one.
        if url.path.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) }
        await clearScreen()
        guard let read else {
            importProblem = ("This map could not be opened", "\u{201C}\(url.lastPathComponent)\u{201D} is not a book map this version of Gleeman can read.")
            await log.write("map refused", ["why": "not a map"])
            return
        }
        let library = library, all = await library.books()
        let book = await Task.detached { all.first { MapDoor($0, in: library).matches(read) } }.value
        await log.write("map opened", ["book here": String(book != nil)])
        if let book {
            if !books.contains(where: { $0.id == book.id }) { await refresh() }
            showPage(book)
            openedMap = .here(book, read)
        } else {
            stats.path = []
            openedMap = OpenedMap.none(read)
        }
    }

    /// Keeps the map with the book. It shows as far as the book was heard.
    func use(_ map: SentMap, for book: Book) async {
        let door = MapDoor(book, in: library)
        let (why, kind) = await Task.detached { () -> (String?, CastShown?) in
            do { try door.use(map); return (nil, door.kind) } catch { return ("\(error)", nil) }
        }.value
        if let why {
            importProblem = CastLoad.notKept
            await log.write("map not kept", ["why": why])
            return
        }
        await log.write("map used")
        if let kind { storyMade(book.id, kind: kind) }
        mapsUsed += 1
        if let open = player.book, open.id == book.id { await comeback.prepare(self, open, again: true) }
    }

    /// Closes whatever is over the library, so a sheet can open there.
    private func clearScreen() async {
        showingCover = false
        openedMap = nil
        let root = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
        guard let root, root.presentedViewController != nil else { return }
        await withCheckedContinuation { done in root.dismiss(animated: true) { done.resume() } }
    }
}
