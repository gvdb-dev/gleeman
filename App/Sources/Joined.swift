import Foundation
import GleemanKit

/// Making one book of several files, and the other way, when the listener says Gleeman's guess was wrong.
extension Model {
    /// What was kept by hand for each of these books, once every change asked for is in. Nil when one of the files cannot be read.
    private func castEdits(of books: [Book]) async -> [CastEdits]? {
        var all: [CastEdits] = []
        for book in books {
            await CastLoad.settled(book.id)
            switch SavedFile.read(CastEdits.self, from: library.folder(for: book.id).appending(path: CastEdits.fileName)) {
            case .kept(let edits): all.append(edits)
            case .missing: all.append(CastEdits())
            case .unreadable: return nil
            }
        }
        return all
    }

    /// Joins a one-file book with the other files that are parts of the same book. Places and marks come along.
    func join(_ book: Book) async {
        guard let book = await library.book(book.id) else { return }
        let found = ([book] + Parts.mates(of: book, in: await library.books()))
            .sorted { $0.files[0].name.compare($1.files[0].name, options: [.numeric, .caseInsensitive]) == .orderedAscending }
        guard found.count > 1 else { return }
        guard Set(found.map { $0.files[0].name.lowercased() }).count == found.count else {
            importProblem = ("These files could not be joined", "Two of them have the same file name.")
            return
        }
        guard let edits = await castEdits(of: found) else {
            importProblem = ("These files could not be joined", "The book map of one of them could not be read. Nothing was changed.")
            return
        }
        let wasOpen = player.book.map { open in found.contains { $0.id == open.id } } ?? false
        if wasOpen { await player.close() }
        // Files played end to end need their exact lengths.
        var parts: [Book] = []
        for var part in found {
            let file = library.folder(for: part.id).appending(path: part.files[0].name)
            if library.hasAudio(part), let read = try? await AVBookReader(precise: true).read(file), read.duration > 0 { part.files[0].duration = read.duration }
            parts.append(part)
        }
        let id = parts[0].id, joined = Joining.join(parts, id: id), offsets = Joining.offsets(parts), files = FileManager.default, home = library.folder(for: id)
        // Names, places and ideas kept by hand come first: nothing else is changed until they are safe in the whole.
        let kept = CastEdits.joined(zip(parts, edits).map { ($1, offsets[$0.id] ?? 0) })
        if kept != CastEdits() {
            do {
                try files.createDirectory(at: home, withIntermediateDirectories: true)
                try kept.write(to: home.appending(path: CastEdits.fileName))
            } catch {
                await log.write("cast edit failed", ["why": "joining: \(error)"])
                importProblem = ("These files could not be joined", "Their book map could not be saved. Nothing was changed.")
                if wasOpen, let open = found.first(where: library.hasAudio) { await player.open(open) }
                return
            }
        }
        var heard: [ClosedRange<Double>] = [], latest: (saved: Date, seconds: Double)?
        for part in parts {
            let place = await places.place(for: part.id), offset = offsets[part.id] ?? 0
            heard += place.heard.map { ($0.lowerBound + offset)...($0.upperBound + offset) }
            // The place is where the listener last was, in whichever part that was.
            if place.seconds > 0, place.saved > (latest?.saved ?? .distantPast) { latest = (place.saved, place.seconds + offset) }
        }
        try? await places.save(Place(seconds: latest?.seconds ?? 0, heard: heard.sorted { $0.lowerBound < $1.lowerBound }, saved: latest?.saved ?? .now), for: id)
        // Where each part was played goes with it, moved on by where the part starts in the whole.
        var logs: [(log: PlayLog, offset: Double)] = []
        for part in parts { logs.append((await playLogs.log(for: part.id), offsets[part.id] ?? 0)) }
        try? await playLogs.save(PlayLog.joined(logs), for: id)
        for part in parts where part.id != id { await playLogs.remove(for: part.id) }
        try? files.createDirectory(at: home, withIntermediateDirectories: true)
        for part in parts where part.id != id {
            let offset = offsets[part.id] ?? 0, from = library.folder(for: part.id)
            try? await marks.transfer(from: part.id) { Joining.moved($0, into: id, by: offset) }
            for file in part.files { try? files.moveItem(at: from.appending(path: file.name), to: home.appending(path: file.name)) }
            if !files.fileExists(atPath: home.appending(path: "cover.jpg").path) { try? files.moveItem(at: from.appending(path: "cover.jpg"), to: home.appending(path: "cover.jpg")) }
            // A map that did not make sense once was put aside: it is kept.
            for name in (try? files.contentsOfDirectory(atPath: from.path)) ?? [] where name.hasPrefix(CastEdits.fileName + ".damaged") {
                try? files.moveItem(at: from.appending(path: name), to: home.appending(path: name))
            }
            try? files.removeItem(at: from)
        }
        for told in extensions.onRemade { await told(self, parts.map(\.id), [joined]) }
        try? await library.replace(parts.map(\.id), with: [joined])
        for part in parts { forgetCover(part.id) }
        await log.write("books joined", ["files": String(joined.files.count)])
        await refresh()
        if wasOpen, library.hasAudio(joined) { await player.open(joined) }
        await refreshMarks()
    }

    /// Makes a book for each file of a book of several. Places and marks go to the file they were in.
    func split(_ book: Book) async {
        guard let book = await library.book(book.id), book.files.count > 1 else { return }
        guard let kept = await castEdits(of: [book])?.first else {
            importProblem = ("This book could not be taken apart", "Its book map could not be read. Nothing was changed.")
            return
        }
        let wasOpen = player.book?.id == book.id
        if wasOpen { await player.close() }
        var ids = [book.id]
        for file in book.files.dropFirst() {
            // A file that was a book of its own before gets its old identity back.
            var id = await library.id(forFingerprint: file.fingerprint)
            if ids.contains(id) { id = UUID() } else if await library.book(id) != nil { id = UUID() }
            ids.append(id)
        }
        var parts = Joining.split(book, ids: ids)
        let place = await places.place(for: book.id), at = book.locate(place.seconds), files = FileManager.default, home = library.folder(for: book.id)
        for index in parts.indices {
            let start = book.offset(ofFile: index), end = start + parts[index].duration
            let heard = place.heard.compactMap { range -> ClosedRange<Double>? in
                let low = max(range.lowerBound, start), high = min(range.upperBound, end)
                return low < high ? (low - start)...(high - start) : nil
            }
            let here = index == at.file && place.seconds > 0
            try? await places.save(Place(seconds: here ? at.seconds : 0, heard: heard, saved: place.saved), for: ids[index])
            if here { parts[index].lastPlayed = book.lastPlayed }
        }
        // The whole book's log is in whole-book seconds, which mean nothing in a part: each part starts afresh.
        for part in ids { await playLogs.remove(for: part) }
        await playLogs.remove(for: book.id)
        let whole = book, all = ids
        try? await marks.transfer(from: book.id) { Joining.moved($0, outOf: whole, to: all) }
        for (index, file) in book.files.enumerated() where index > 0 {
            let to = library.folder(for: ids[index])
            try? files.removeItem(at: to)
            try? files.createDirectory(at: to, withIntermediateDirectories: true)
            try? files.moveItem(at: home.appending(path: file.name), to: to.appending(path: file.name))
            try? files.copyItem(at: home.appending(path: "cover.jpg"), to: to.appending(path: "cover.jpg"))
        }
        if kept != CastEdits() {
            // Each part gets what was kept in it. The first last: until the others have theirs, it keeps the whole.
            do {
                for index in parts.indices.reversed() {
                    let start = book.offset(ofFile: index)
                    try kept.part(start..<(index == parts.count - 1 ? .infinity : start + parts[index].duration)).write(to: library.folder(for: ids[index]).appending(path: CastEdits.fileName))
                }
            } catch { await log.write("cast edit failed", ["why": "taking apart: \(error)"]) }
        }
        for told in extensions.onRemade { await told(self, [book.id], parts) }
        try? await library.replace([book.id], with: parts)
        forgetCover(book.id)
        await log.write("book split", ["files": String(parts.count)])
        await refresh()
        if wasOpen, library.hasAudio(parts[at.file]) { await player.open(parts[at.file]) }
        await refreshMarks()
    }
}
