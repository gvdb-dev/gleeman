import GleemanKit
import UIKit

/// Opening a map someone sent.
extension Model {
    /// Finds the book it is for and asks. Nothing of it is kept until the listener says so.
    func openMap(_ url: URL) async {
        let (read, why, isHere) = await Task.detached { () -> (SentMap?, String, Bool) in
            let open = url.startAccessingSecurityScopedResource()
            defer { if open { url.stopAccessingSecurityScopedResource() } }
            // One still in iCloud is fetched first.
            var failure: NSError?, data: Data?, why = "could not be read"
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { url in
                if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > SentMap.largest { why = "too big"; return }
                do { data = try Data(contentsOf: url) } catch { why = "\((error as NSError).domain) \((error as NSError).code)" }
            }
            guard let data else { return (nil, why, why == "too big") }
            return (SentMap(data), "not a map, or from a newer version", true)
        }.value
        // The system's own copy, where it made one.
        if url.path.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) }
        await clearScreen()
        guard let read else {
            importProblem = ("This map could not be opened", "\u{201C}\(url.lastPathComponent)\u{201D} \(isHere ? "is not a book map this version of Gleeman can read." : "could not be read. If it is in iCloud, check you are online, then open it again.")")
            await log.write("map refused", ["why": why])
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
        // People were off for this book: asking for this map is asking to see them.
        if book.showCast == false, door.isSent { try? await library.update(book.id) { $0.showCast = nil }; await refresh() }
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
        root.dismiss(animated: true)
        // Looked at rather than waited for: with two maps opened at once, one of them is never told.
        for _ in 0..<40 where root.presentedViewController != nil { try? await Task.sleep(for: .milliseconds(50)) }
    }
}
