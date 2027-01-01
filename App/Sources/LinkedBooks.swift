import Foundation
import GleemanKit
import Network
import os
import UIKit

/// Reaching into a linked folder: finding it again, listing it, copying one file out. Nothing in the folder is ever changed.
enum FolderAccess {
    /// Call while the picker's access to the folder is open.
    static func remember(_ url: URL) -> LinkedFolder? {
        guard let bookmark = try? url.bookmarkData() else { return nil }
        var folder = LinkedFolder(name: url.lastPathComponent, bookmark: bookmark)
        folder.inCloud = url.path.contains("/Mobile Documents/")
        return folder
    }

    /// Runs the work with the folder open. Nil if the folder cannot be found.
    nonisolated static func with<T>(_ folder: LinkedFolder, _ work: (URL) -> T) -> T? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: folder.bookmark, bookmarkDataIsStale: &stale) else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return work(url)
    }

    /// A new way to find the folder again, when the one kept is out of date: it goes on working for now, and one day it does not.
    nonisolated static func renewed(_ folder: LinkedFolder) -> Data? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: folder.bookmark, bookmarkDataIsStale: &stale), stale else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try? url.bookmarkData()
    }

    /// The audiobook files in the folder and the folders inside it. Nil if the folder cannot be read.
    nonisolated static func list(_ root: URL) -> [FoundFile]? {
        guard (try? root.checkResourceIsReachable()) == true else { return nil }
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants], errorHandler: { _, _ in true }) else { return nil }
        let base = root.resolvingSymlinksInPath().path
        var found: [FoundFile] = []
        while let url = walker.nextObject() as? URL {
            let listed = url.lastPathComponent, name = Linking.realName(listed)
            guard Linking.isBook(name), let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let whole = url.deletingLastPathComponent().resolvingSymlinksInPath().appending(path: name).path
            guard whole.hasPrefix(base + "/") else { continue }
            // A file listed under a stand-in name has not been fetched, and its size is not the book's.
            found.append(FoundFile(path: String(whole.dropFirst(base.count + 1)), size: name == listed ? Int64(values.fileSize ?? 0) : -1, modified: values.contentModificationDate))
        }
        return found.sorted { $0.path < $1.path }
    }

    /// False for a file that is still only in iCloud.
    nonisolated static func isHere(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]) else { return false }
        return values.isUbiquitousItem != true || values.ubiquitousItemDownloadingStatus == .current
    }

    /// Copies a file out of the folder, fetching it from iCloud first if it has to. The copy appears whole or not at all.
    nonisolated static func copy(_ source: URL, to destination: URL) throws -> (size: Int64, modified: Date?) {
        let files = FileManager.default, part = destination.appendingPathExtension("part")
        var failure: NSError?
        var result: Result<(size: Int64, modified: Date?), Error> = .failure(CocoaError(.fileReadUnknown))
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &failure) { url in
            do {
                try? files.removeItem(at: part)
                try files.copyItem(at: url, to: part)
                let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                try? files.removeItem(at: destination)
                try files.moveItem(at: part, to: destination)
                result = .success((Int64(values.fileSize ?? 0), values.contentModificationDate))
            } catch {
                try? files.removeItem(at: part)
                result = .failure(error)
            }
        }
        if let failure { throw failure }
        return try result.get()
    }

    static func online() async -> Bool {
        await withCheckedContinuation { answer in
            let monitor = NWPathMonitor(), answered = OSAllocatedUnfairLock(initialState: false)
            monitor.pathUpdateHandler = { path in
                let first = answered.withLock { was in defer { was = true }; return !was }
                guard first else { return }
                monitor.cancel()
                answer.resume(returning: path.status == .satisfied)
            }
            monitor.start(queue: .global())
        }
    }
}

/// Time to finish something after the app is left. Given back when the system says it is up, or it would end the app.
@MainActor final class BackgroundTime {
    private var task = UIBackgroundTaskIdentifier.invalid

    /// `isUp`: told when the system takes the time back, just before the app is put to sleep.
    init(_ name: String, isUp: @escaping @MainActor () -> Void = {}) {
        task = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated {
                isUp()
                self?.end()
            }
        }
    }

    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}

private enum FetchError: Error { case offline, noFolder }

extension Model {
    /// Links a folder the listener picked, and lists its books.
    func link(_ url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        let folder = FolderAccess.remember(url)
        // While it may be looked at, as the other one's is: its path can read differently from outside.
        let here = url.resolvingSymlinksInPath().path
        if scoped { url.stopAccessingSecurityScopedResource() }
        guard let folder else {
            importProblem = ("This folder could not be linked", "Gleeman was not given a way to find \u{201C}\(url.lastPathComponent)\u{201D} again.")
            return
        }
        var linked = folder
        if let same = await library.folders().first(where: { $0.name == folder.name }) {
            // Books are known by the name of their folder, so a second one of that name would take the place of the first.
            if let there = FolderAccess.with(same, { (try? $0.checkResourceIsReachable()) == true ? $0.resolvingSymlinksInPath().path : nil }) ?? nil, there != here {
                importProblem = ("This folder could not be linked", "Another folder called \u{201C}\(folder.name)\u{201D} is linked already. If this is the same folder in a new place, choose Stop linking for the other one in Settings, then link this one: your places and marks are kept. If they are two different folders, rename this one first.")
                return
            }
            linked = LinkedFolder(id: same.id, name: same.name, bookmark: folder.bookmark, added: same.added)
            linked.inCloud = folder.inCloud
        }
        do { try await library.link(linked) } catch {
            importProblem = ("This folder could not be linked", plainReason(error))
            await log.write("link failed", ["why": "\(error)"])
            return
        }
        await log.write("folder linked", ["cloud": folder.inCloud == true ? "yes" : "no"])
        await syncFolders()
    }

    /// Stops listing a folder's books. The folder is not touched; marks and places are kept.
    func unlink(_ folder: LinkedFolder) async {
        for book in books where book.link?.folder == folder.id { await player.close(book.id) }
        // Their newest words are kept with their maps.
        for book in books where book.link?.folder == folder.id { await WordsFromAudio.shared.letGo(self, book.id) }
        do {
            let whole = try await library.unlink(folder.id)
            await log.write("folder unlinked", ["kept whole": String(whole)])
            if !whole { importProblem = Self.notAllKept }
        } catch {
            importProblem = ("The folder was not unlinked", "What you kept of its books could not be saved first. Check there is a little room on the iPhone, then try again.")
            await log.write("unlink failed", ["why": "\(error)"])
        }
        await refresh()
        await refreshMarks()
    }

    /// Looks in each linked folder: lists new books, and copies again any kept book whose file has changed.
    func syncFolders() async {
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        let folders = await library.folders()
        guard !folders.isEmpty else { return }
        var stale: [Book] = [], added = 0
        for folder in folders {
            let (read, fresh) = await Task.detached { (FolderAccess.with(folder) { FolderAccess.list($0) } ?? nil, FolderAccess.renewed(folder)) }.value
            if let fresh { try? await library.renew(folder.id, bookmark: fresh) }
            guard let found = read else { await log.write("folder not read"); continue }
            let books = await library.books(), hidden = await library.hidden()
            // Numbered parts in one folder are one book.
            let groups = await Task.detached { Linking.groups(Linking.new(found, in: folder, books: books, hidden: hidden)) }.value
            do { added += try await library.list(groups, in: folder) } catch { await log.write("linked books not listed", ["why": "\(error)"]) }
            // A file can be listed twice, under its own name and its stand-in's.
            let byPath = Dictionary(found.map { ($0.path, $0) }) { first, _ in first }
            for book in await library.books() where book.link?.folder == folder.id {
                let mine = Linking.paths(book).compactMap { byPath[$0] }
                // A file listed under a stand-in name says nothing about its size.
                guard mine.count == book.files.count, mine.allSatisfy({ $0.size >= 0 }) else { continue }
                sizes[book.id] = mine.reduce(0) { $0 + $1.size }
                // The open book is left alone while it is open: its files are in use.
                if Linking.changed(book, files: mine), library.hasAudio(book), !player.holds(book.id), !unplayable.contains(book.id) { stale.append(book) }
            }
        }
        if added > 0 { await log.write("linked books listed", ["new": String(added)]) }
        await refresh()
        for book in stale { await fetch(book, quiet: true) }
        // Books kept by hand that are not here join the ones being fetched, and do not hold up the rest.
        enqueue(books.filter { $0.keep == true && $0.link != nil && away.contains($0.id) }.map(\.id))
    }

    /// The book, with its file on this phone: fetched first if it is a linked book that is not here.
    func ready(_ book: Book) async -> Book? {
        // While it is fetched its files land before they are read: it is ready when both are done.
        // One that is here and is copied again plays from the files it has.
        if library.hasAudio(book), !fetching.contains(book.id) || refetching.contains(book.id) { return book }
        guard book.link != nil else {
            // The sample's is in the app.
            if book.sample == true, let audio = Bundle.main.url(forResource: "Walden sample", withExtension: "m4a"),
               !(await Importer(library: library, reader: AVBookReader()).giveBack([audio], move: false).books.isEmpty) { return book }
            // As after the phone was restored from a backup, which leaves the audio out.
            importProblem = ("The audio of this book is not on this iPhone", "Add the file of \u{201C}\(book.title)\u{201D} again. Your place and your marks are still here.")
            await log.write("book without audio")
            return nil
        }
        return await fetch(book)
    }

    /// Copies a linked book into Gleeman and reads what its file says. Nil if that failed; says why unless quiet.
    /// With `waits`, a book that only cannot be reached just now is noted to be tried again, and nothing is said.
    @discardableResult func fetch(_ book: Book, quiet: Bool = false, waits: Bool = false) async -> Book? {
        guard let link = book.link, !book.files.isEmpty else { return book }
        if fetching.contains(book.id) {
            while fetching.contains(book.id) {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return nil }
            }
            guard let now = await library.book(book.id) else { return nil }
            if library.hasAudio(now) { return now }
            // The other was stopped, and this one was not.
            if stoppedFetches.contains(book.id) { return await fetch(now, quiet: quiet, waits: waits) }
            if !quiet, !waits, importProblem == nil { importProblem = ("This book could not be fetched", "\u{201C}\(book.title)\u{201D} did not arrive. Your place and your marks are safe.") }
            return nil
        }
        fetching.insert(book.id)
        stoppedFetches.remove(book.id)
        let time = BackgroundTime("fetch book")
        defer {
            fetching.remove(book.id)
            refetching.remove(book.id)
            arrived[book.id] = nil
            time.end()
        }
        let began = Date.now, home = library.folder(for: book.id), paths = Linking.paths(book)
        // A book that is here is copied beside itself, so it can be played meanwhile, and is not lost when the new files are no good.
        let isHere = library.hasAudio(book), beside = home.appending(path: "next")
        if isHere { refetching.insert(book.id) }
        try? FileManager.default.removeItem(at: beside)
        let pairs = zip(paths, book.files).map { (path: $0, to: (isHere ? beside : home).appending(path: $1.name)) }
        let folder = await library.folders().first { $0.id == link.folder }, online = await FolderAccess.online()
        do {
            // A book that is in no linked folder may be one an addition knows how to fetch.
            var elsewhere: (size: Int64, modified: Date?)?
            if folder == nil {
                for fetcher in extensions.fetchers where elsewhere == nil { elsewhere = try await fetcher(self, book, home) }
            }
            let copied: Result<(size: Int64, modified: Date?), Error>? = if let elsewhere { .success(elsewhere) } else { try await { () async throws -> Result<(size: Int64, modified: Date?), Error>? in
            guard let folder, pairs.count == book.files.count else { throw FetchError.noFolder }
            // Work of its own is not stopped with this one unless it is told.
            let work = Task.detached { () -> Result<(size: Int64, modified: Date?), Error>? in
                FolderAccess.with(folder) { root -> Result<(size: Int64, modified: Date?), Error> in
                    if !online, pairs.contains(where: { !FolderAccess.isHere(root.appending(path: $0.path)) }) { return .failure(FetchError.offline) }
                    return Result {
                        try FileManager.default.createDirectory(at: isHere ? beside : home, withIntermediateDirectories: true)
                        // A book of several files is copied whole.
                        var size: Int64 = 0, modified: Date?
                        for pair in pairs {
                            try Task.checkCancellation()
                            let one = try FolderAccess.copy(root.appending(path: pair.path), to: pair.to)
                            size += one.size
                            if let date = one.modified { modified = max(modified ?? date, date) }
                        }
                        return (size, modified)
                    }
                }
            }
            return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            }() }
            guard let copied else { throw FetchError.noFolder }
            let (size, modified) = try copied.get()
            try Task.checkCancellation()
            if isHere, elsewhere == nil {
                for pair in pairs {
                    let found = try await AVBookReader().read(pair.to)
                    if found.isProtected { throw ImportError.protected }
                    guard found.duration > 0 else { throw ImportError.notAudio }
                }
                // Opened meanwhile, its files are in use: they are copied again another time.
                guard !player.holds(book.id) else {
                    try? FileManager.default.removeItem(at: beside)
                    await log.write("fetched again while open")
                    return book
                }
                // From here Play waits, until the new files are read.
                refetching.remove(book.id)
                PauseCuts.forget(home)
                for (pair, file) in zip(pairs, book.files) { _ = try FileManager.default.replaceItemAt(home.appending(path: file.name), withItemAt: pair.to) }
                try? FileManager.default.removeItem(at: beside)
            }
            // Its files may say other chapters than the words held are counted by.
            await WordsFromAudio.shared.letGo(self, book.id)
            let filled = try await Importer(library: library, reader: AVBookReader(precise: book.files.count > 1)).fill(book.id, size: size, modified: modified)
            // Which recording it is, read while the files are here: a map can be for it after they are freed.
            await Task.detached { [library] in MapDoor(filled, in: library).know() }.value
            unplayable.remove(book.id)
            forgetCover(book.id)
            await log.write("book fetched", ["megabytes": String(size >> 20), "seconds": String(Int(Date.now.timeIntervalSince(began)))])
            await refresh()
            return filled
        } catch {
            let name = "\u{201C}\(book.title)\u{201D}", place = "\u{201C}\(folder?.name ?? "its folder")\u{201D}"
            let (why, title, message): (String, String, String) = switch error {
            case let problem as FetchProblem: (problem.why, problem.title, problem.message)
            case FetchError.offline: ("offline", "This book is not on this iPhone", "\(name) is still in iCloud and there is no connection to fetch it. Your place and your marks are safe.")
            case FetchError.noFolder: ("no folder", "The folder could not be opened", "Gleeman can no longer reach \(place). Link the folder again in Settings.")
            case ImportError.protected: ("protected", "This file is protected", "\(name) has copy protection, so Gleeman cannot play it.")
            case ImportError.notAudio: ("not audio", "This book could not be played", "\(name) is not an audio file Gleeman can play.")
            case let error as CocoaError where [.fileReadNoSuchFile, .fileNoSuchFile].contains(error.code):
                ("missing", "This book is no longer in its folder", "\(name) was moved or deleted from \(place). Your place and your marks are kept.")
            default: ("\(error)", "This book could not be fetched", "\(name): \(plainReason(error))")
            }
            if Task.isCancelled || error is CancellationError { stoppedFetches.insert(book.id) }
            if Task.isCancelled || error is CancellationError { await log.write("fetch stopped") } else { await log.write("fetch failed", ["why": why]) }
            try? FileManager.default.removeItem(at: beside)
            // Taken out, or its server let go of, meanwhile: what still arrived of it goes, and nothing is said.
            let now = await library.book(book.id)
            // Files taken away while they were read say nothing of the book.
            if ["protected", "not audio"].contains(why), now != nil, !Task.isCancelled { unplayable.insert(book.id) }
            if now == nil { try? FileManager.default.removeItem(at: home) }
            // Part of a book is no use: what was copied of it is freed. By the names it has now: it may have had none before.
            if let now, !library.hasAudio(now) { library.free(now) }
            let wait: String? = if let problem = error as? FetchProblem { problem.wait } else if case FetchError.offline = error { "Waiting for a connection" } else { nil }
            // A fetch that was stopped says nothing.
            let stopped = now == nil || Task.isCancelled || error is CancellationError
            if waits, let wait, !stopped {
                // 20 seconds, then a minute, two, and five, so a phone away from the Mac is not knocking all the time.
                let tries = (fetchTries[book.id] ?? 0) + 1
                fetchTries[book.id] = tries
                fetchWaits[book.id] = (wait, Date.now.addingTimeInterval([20, 60, 120, 300][min(tries, 4) - 1]))
            } else if !quiet, !stopped { importProblem = (title, message) }
            await refresh()
            return nil
        }
    }

    /// The listener's own choice for one linked book.
    func setKeep(_ book: Book, _ keep: Bool) async {
        try? await library.update(book.id) { $0.keep = keep }
        await log.write("keep", ["on": keep ? "yes" : "no"])
        await refresh()
        if keep, !library.hasAudio(book) { await fetchAhead([book]) } else if !keep { stopFetching(book.id, untick: false) }
        await tidyCopies()
    }

    /// Frees the copy of every linked book that should no longer be on this phone.
    func tidyCopies() async {
        await refresh()
        let keeps = Settings.keepStarted, frees = Settings.freeFinished
        let ahead = extensions.ahead.reduce(into: Set([playingOn.copied].compactMap { $0 })) { $0.formUnion($1(self)) }
        var freed = 0
        for book in books where book.link != nil && !fetching.contains(book.id) && library.hasAudio(book) {
            if Keeping.wants(book, started: (progress[book.id] ?? 0) > 0, open: player.holds(book.id), keepsStarted: keeps, freesFinished: frees, ahead: ahead.contains(book.id)) { continue }
            library.free(book)
            freed += 1
        }
        if freed > 0 {
            await log.write("copies freed", ["books": String(freed)])
            await refresh()
        }
    }

    /// "412 MB. Plays without a connection."
    func keepNote(_ book: Book) -> String {
        let size = sizes[book.id] ?? book.link?.size, files = book.files.count > 1 ? "\(book.files.count) files, " : ""
        return [size.map { files + ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }, "Plays without a connection."].compactMap { $0 }.joined(separator: ". ")
    }
}
