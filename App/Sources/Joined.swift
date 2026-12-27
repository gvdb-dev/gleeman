import Foundation
import GleemanKit

/// Making one book of several files, and the other way, when the listener says Gleeman's guess was wrong.
extension Model {
    /// What was kept by hand for each of these books, once every change asked for is in. Nil when one of the files cannot be read.
    private func castEdits(of books: [Book]) async -> [CastEdits]? {
        var all: [CastEdits] = []
        for book in books {
            await CastLoad.settled(book.id)
            switch SavedFile.read(CastEdits.self, from: library.map(for: book.id)) {
            case .kept(var edits):
                if edits.dropped > 0 {
                    // Some of it made no sense here: the file is kept as it was beside the new one, or nothing is changed.
                    let url = library.map(for: book.id)
                    let aside = url.deletingLastPathComponent().appending(path: "\(url.lastPathComponent).damaged-\(Int(Date.now.timeIntervalSince1970))")
                    guard (try? FileManager.default.copyItem(at: url, to: aside)) != nil || FileManager.default.fileExists(atPath: aside.path) else { return nil }
                    edits.dropped = 0
                }
                all.append(edits)
            case .missing: all.append(CastEdits())
            case .unreadable: return nil
            }
        }
        return all
    }

    /// What was heard of each of these, and its words, as their files have them.
    private func heardOf(_ books: [Book]) async -> [(listened: Listened, words: HeardWords?)] {
        var all: [(listened: Listened, words: HeardWords?)] = []
        for book in books {
            await WordsFromAudio.shared.letGo(self, book.id)
            // Read by the numbers of the chapters it has now.
            await library.finishMoves(of: [book.id])
            let folder = library.folder(for: book.id), place = await places.place(for: book.id).seconds
            let words = await library.heardWords(book.id)
            all.append(await Task.detached {
                // One from before this was kept: what is before its place was heard.
                var first = Listened()
                first.firstOpen(at: place)
                return (Listened.read(folder.appending(path: Listened.fileName)) ?? first, words)
            }.value)
        }
        return all
    }

    /// Whether the marks of all of these can be read. They could not be moved along if not.
    private func marksRead(of books: [Book]) async -> Bool {
        for book in books where (try? await marks.marks(for: book.id)) == nil { return false }
        return true
    }

    /// Moves the audio and puts the new books in the place of the old, as one step: when either cannot be done, everything is as it was.
    /// Until this is through, nothing else of the old books is touched.
    private func remake(_ old: [Book], as new: [Book], moving: [Moves.Move], leading problem: String) async -> Bool {
        var moved: [Moves.Move] = []
        // The files of a long book take a while to read. One that was removed or changed meanwhile must not be put back as it was.
        for book in old where await library.book(book.id)?.files.map(\.name) != book.files.map(\.name) {
            await log.write("books not remade", ["why": "changed meanwhile"])
            importProblem = (problem, "Something about them changed while they were read. Nothing was changed. Try again.")
            return false
        }
        // Opened by the listener meanwhile: its file cannot be moved from under the player.
        guard !old.contains(where: { player.holds($0.id) }) else {
            await log.write("books not remade", ["why": "opened meanwhile"])
            importProblem = (problem, "One of them was opened while they were read. Nothing was changed. Try again.")
            return false
        }
        do {
            moved = try Moves.all(moving)
            try await library.replace(old.map(\.id), with: new)
            return true
        } catch {
            Moves.undo(moved)
            await log.write("books not remade", ["why": "\(error)"])
            importProblem = (problem, "Their files could not be moved. Nothing was changed.")
            return false
        }
    }

    /// Does one part of a remake that the book can do without, and says in the log when it could not be done.
    private func carry(_ what: String, _ work: () async throws -> Void) async {
        do { try await work() } catch { await log.write("not carried over", ["what": what, "why": "\(error)"]) }
    }

    /// Says so when another is still at work.
    private func beginRemaking() -> Bool {
        guard !remaking else {
            importProblem = ("One at a time", "Gleeman is still joining or splitting a book. Try again when it is done.")
            return false
        }
        remaking = true
        return true
    }

    private func endRemaking() {
        remaking = false
        // The open one could not be opened again: nothing is left for its panel to tell of.
        if player.isFree { Task { await activity.opened(nil) } }
    }

    /// Joins a one-file book with the other files that are parts of the same book. Places and marks come along.
    func join(_ book: Book) async {
        // A second press while the files are still being read.
        guard beginRemaking() else { return }
        defer { endRemaking() }
        let time = BackgroundTime("join")
        defer { time.end() }
        guard let book = await library.book(book.id) else { return }
        let found = ([book] + Parts.mates(of: book, in: await library.books()))
            .sorted { $0.files[0].name.compare($1.files[0].name, options: [.numeric, .caseInsensitive]) == .orderedAscending }
        guard found.count > 1 else { return }
        guard Set(found.map { $0.files[0].name.lowercased() }).count == found.count else {
            importProblem = ("These files could not be joined", "Two of them have the same file name.")
            return
        }
        var wasOpen = false
        for part in found where await player.close(part.id) { wasOpen = true }
        // Files played end to end need their exact lengths.
        var parts: [Book] = []
        for var part in found {
            let file = library.folder(for: part.id).appending(path: part.files[0].name)
            if library.hasAudio(part), let read = try? await AVBookReader(precise: true).read(file), read.duration > 0 { part.files[0].duration = read.duration }
            parts.append(part)
        }
        // Read last, so a change made while the files were looked at is in it.
        guard let edits = await castEdits(of: found) else {
            importProblem = ("These files could not be joined", "The book map of one of them could not be read. Nothing was changed.")
            if wasOpen, player.isFree, let open = found.first(where: library.hasAudio) { await player.open(open) }
            return
        }
        guard await marksRead(of: found) else {
            importProblem = ("These files could not be joined", "The marks of one of them could not be read. Nothing was changed.")
            if wasOpen, player.isFree, let open = found.first(where: library.hasAudio) { await player.open(open) }
            return
        }
        let listening = await heardOf(parts)
        let id = parts[0].id, joined = Joining.join(parts, id: id), offsets = Joining.offsets(parts), files = FileManager.default, home = library.folder(for: id)
        // Names, places and ideas kept by hand come first: nothing else is changed until they are safe in the whole.
        let kept = CastEdits.joined(zip(parts, edits).map { ($1, offsets[$0.id] ?? 0) })
        if !kept.isEmpty {
            do {
                try kept.write(to: library.map(for: id))
            } catch {
                await log.write("cast edit failed", ["why": "joining: \(error)"])
                importProblem = ("These files could not be joined", "Their book map could not be saved. Nothing was changed.")
                if wasOpen, player.isFree, let open = found.first(where: library.hasAudio) { await player.open(open) }
                return
            }
        }
        let moving = parts.filter { $0.id != id }.flatMap { part in
            part.files.map { (from: library.folder(for: part.id).appending(path: $0.name), to: home.appending(path: $0.name)) }
        }
        guard await remake(parts, as: [joined], moving: moving, leading: "These files could not be joined") else {
            // The first part has its own map again.
            if !kept.isEmpty { try? edits[0].write(to: library.map(for: id)) }
            if wasOpen, player.isFree, let open = found.first(where: library.hasAudio) { await player.open(open) }
            return
        }
        // Marks first: if the app is ended before the rest is done, they are in the whole.
        for part in parts where part.id != id {
            let offset = offsets[part.id] ?? 0
            await carry("marks") { try await marks.transfer(from: part.id) { Joining.moved($0, into: id, by: offset) } }
        }
        var heard: [ClosedRange<Double>] = [], latest: (saved: Date, seconds: Double)?
        for part in parts {
            let place = await places.place(for: part.id), offset = offsets[part.id] ?? 0
            heard += place.heard.map { ($0.lowerBound + offset)...($0.upperBound + offset) }
            // The place is where the listener last was, in whichever part that was.
            if place.seconds > 0, place.saved > (latest?.saved ?? .distantPast) { latest = (place.saved, place.seconds + offset) }
        }
        let place = Place(seconds: latest?.seconds ?? 0, heard: heard.sorted { $0.lowerBound < $1.lowerBound }, saved: latest?.saved ?? .now)
        await carry("place") { try await places.save(place, for: id) }
        // Where each part was played goes with it, moved on by where the part starts in the whole.
        var logs: [(log: PlayLog, offset: Double)] = []
        for part in parts { logs.append((await playLogs.log(for: part.id), offsets[part.id] ?? 0)) }
        let played = PlayLog.joined(logs)
        await carry("play log") { try await playLogs.save(played, for: id) }
        for part in parts where part.id != id { await playLogs.remove(for: part.id) }
        try? files.createDirectory(at: home, withIntermediateDirectories: true)
        // What was heard, and its words, moved on by where each part starts: safe in the whole before the parts' own go.
        // The people are found again in the whole.
        let heardAll = Listened.joined(zip(parts, listening).map { ($1.listened, offsets[$0.id] ?? 0) })
        let words = HeardWords.joined(zip(parts, listening).map { ($1.words, $0.chapters, $0.duration) }, chapters: joined.chapters, duration: joined.duration)
        func writeHeard() throws {
            try heardAll.write(to: home.appending(path: Listened.fileName))
            try words?.write(to: home.appending(path: HeardWords.fileName))
        }
        let written = (try? writeHeard()) != nil
        for part in parts where part.id != id {
            let from = library.folder(for: part.id)
            if !files.fileExists(atPath: home.appending(path: "cover.jpg").path) { try? files.moveItem(at: from.appending(path: "cover.jpg"), to: home.appending(path: "cover.jpg")) }
            try? files.removeItem(at: from)
        }
        // With the parts gone there may be room.
        if !written { await carry("listened and words") { try writeHeard() } }
        try? files.removeItem(at: home.appending(path: Story.fileName))
        // Who had been seen on its map was of the book it was.
        try? files.removeItem(at: home.appending(path: MapPlaces.seenName))
        for told in extensions.onRemade { await told(self, parts.map(\.id), [joined]) }
        for part in parts { forgetCover(part.id) }
        // The parts' own maps are in the whole's now. One put aside for making no sense is kept with it.
        let maps = library.map(for: id).deletingLastPathComponent()
        for part in parts where part.id != id {
            let from = library.map(for: part.id).deletingLastPathComponent()
            for name in (try? files.contentsOfDirectory(atPath: from.path)) ?? [] where name.hasPrefix(CastEdits.fileName + ".damaged") {
                try? files.createDirectory(at: maps, withIntermediateDirectories: true)
                try? files.moveItem(at: from.appending(path: name), to: maps.appending(path: name))
            }
            try? files.removeItem(at: from)
        }
        if words != nil { StoryService.shared.ask(self, joined, .ended) }
        await log.write("books joined", ["files": String(joined.files.count)])
        await refresh()
        if wasOpen, player.isFree, library.hasAudio(joined) { await player.open(joined) }
        await refreshMarks()
    }

    /// Makes a book for each file of a book of several. Places and marks go to the file they were in.
    func split(_ book: Book) async {
        guard beginRemaking() else { return }
        defer { endRemaking() }
        let time = BackgroundTime("split")
        defer { time.end() }
        guard let book = await library.book(book.id), book.files.count > 1 else { return }
        let wasOpen = await player.close(book.id)
        guard let kept = await castEdits(of: [book])?.first else {
            importProblem = ("This book could not be taken apart", "Its book map could not be read. Nothing was changed.")
            if wasOpen, player.isFree, library.hasAudio(book) { await player.open(book) }
            return
        }
        guard await marksRead(of: [book]) else {
            importProblem = ("This book could not be taken apart", "Its marks could not be read. Nothing was changed.")
            if wasOpen, player.isFree, library.hasAudio(book) { await player.open(book) }
            return
        }
        let listening = await heardOf([book])[0]
        var ids = [book.id]
        for file in book.files.dropFirst() {
            // A file that was a book of its own before gets its old identity back.
            var id = await library.id(forFingerprint: file.fingerprint)
            if ids.contains(id) { id = UUID() } else if await library.book(id) != nil { id = UUID() }
            ids.append(id)
        }
        var parts = Joining.split(book, ids: ids)
        let place = await places.place(for: book.id), at = book.locate(place.seconds), files = FileManager.default, home = library.folder(for: book.id)
        if place.seconds > 0 { parts[at.file].lastPlayed = book.lastPlayed }
        // No book has these, so what is in their folders was left behind.
        for id in ids.dropFirst() { try? files.removeItem(at: library.folder(for: id)) }
        let moving = book.files.enumerated().dropFirst().map { index, file in
            (from: home.appending(path: file.name), to: library.folder(for: ids[index]).appending(path: file.name))
        }
        guard await remake([book], as: parts, moving: moving, leading: "This book could not be taken apart") else {
            if wasOpen, player.isFree, library.hasAudio(book) { await player.open(book) }
            return
        }
        let whole = book, all = ids
        await carry("marks") { try await marks.transfer(from: book.id) { Joining.moved($0, outOf: whole, to: all) } }
        for index in parts.indices {
            let start = book.offset(ofFile: index), end = start + parts[index].duration
            let heard = place.heard.compactMap { range -> ClosedRange<Double>? in
                let low = max(range.lowerBound, start), high = min(range.upperBound, end)
                return low < high ? (low - start)...(high - start) : nil
            }
            let here = index == at.file && place.seconds > 0
            // A part heard already stands where it was heard to, so its map is not empty.
            let reached = listening.listened.part(start..<end).stretches.last?.upperBound ?? 0
            // A moment older than the part being listened to, so joined again the place is in that one.
            let mine = Place(seconds: here ? at.seconds : reached, heard: heard, saved: here ? place.saved : place.saved.addingTimeInterval(-1)), id = ids[index]
            await carry("place") { try await places.save(mine, for: id) }
        }
        // The whole book's log is in whole-book seconds, which mean nothing in a part: each part starts afresh.
        for part in ids { await playLogs.remove(for: part) }
        for id in ids.dropFirst() {
            let to = library.folder(for: id)
            try? files.createDirectory(at: to, withIntermediateDirectories: true)
            try? files.copyItem(at: home.appending(path: "cover.jpg"), to: to.appending(path: "cover.jpg"))
        }
        if !kept.isEmpty {
            // Each part gets what was kept in it. The first last: until the others have theirs, it keeps the whole.
            do {
                for index in parts.indices.reversed() {
                    let start = book.offset(ofFile: index)
                    var mine = kept.part(start..<(index == parts.count - 1 ? .infinity : start + parts[index].duration))
                    // A map kept from when the file was a book of its own stays.
                    let url = library.map(for: ids[index])
                    if index > 0, case .kept(let there) = SavedFile.read(CastEdits.self, from: url) { mine = CastEdits.joined([(there, 0), (mine, 0)]) }
                    try mine.write(to: url)
                }
            } catch { await log.write("cast edit failed", ["why": "taking apart: \(error)"]) }
        }
        // The first last: until the others have theirs, it keeps the whole.
        for index in parts.indices.reversed() {
            let start = book.offset(ofFile: index), range = start..<(start + parts[index].duration), folder = library.folder(for: ids[index])
            await carry("listened") { try listening.listened.part(range).write(to: folder.appending(path: Listened.fileName)) }
            let url = folder.appending(path: HeardWords.fileName), mine = listening.words?.part(range, of: book.chapters, duration: book.duration, chapters: parts[index].chapters)
            await carry("words") { if let mine { try mine.write(to: url) } else if files.fileExists(atPath: url.path) { try files.removeItem(at: url) } }
        }
        try? files.removeItem(at: home.appending(path: Story.fileName))
        // Who had been seen on its map was of the book it was.
        try? files.removeItem(at: home.appending(path: MapPlaces.seenName))
        for told in extensions.onRemade { await told(self, [book.id], parts) }
        forgetCover(book.id)
        await log.write("book split", ["files": String(parts.count)])
        // One after another: each is a while's work on a long part.
        if listening.words != nil { Task { for part in parts { await StoryService.shared.rebuild(self, part, .ended) } } }
        await refresh()
        if wasOpen, player.isFree, library.hasAudio(parts[at.file]) { await player.open(parts[at.file]) }
        await refreshMarks()
    }
}
