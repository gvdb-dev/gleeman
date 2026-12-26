import Foundation

public enum LibraryError: Error, Equatable {
    case unreadable
    /// Another book already has this file.
    case alreadyHere(UUID)
}

/// The books on this phone. Kept in one file, written whole each time and swapped in.
public actor Library {
    public nonisolated let root: URL
    private let file: URL
    private var kept: Kept
    /// How many times the file was written, for the tests.
    private(set) var saves = 0

    private struct Kept: Codable {
        var books: [Book] = []
        /// The ID each removed book had, by its file's fingerprint, so its marks join up if it comes back.
        var removed: [String: UUID] = [:]
        /// Missing in a library file from before folders could be linked.
        var folders: [LinkedFolder]?
        /// Linked books the listener removed, by fingerprint, so they are not listed again.
        var hidden: [String]?
        /// Books whose file was asked for its series, so each is read once.
        var askedSeries: Set<UUID>?
        /// The same for all its chapters.
        var askedChapters: Set<UUID>?
        /// Books that got other chapters, with those they had, until what is kept by their numbers is right too (`ChapterNumbers`).
        var chapterMoves: [UUID: [Chapter]]?
    }

    /// Throws `.unreadable` if there is a library file that cannot be read. It is left as it is.
    public init(folder: URL) throws {
        root = folder
        file = folder.appending(path: "library.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var books = folder.appending(path: "Books")
        try FileManager.default.createDirectory(at: books, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? books.setResourceValues(values)
        if FileManager.default.fileExists(atPath: file.path) {
            guard let data = try? Data(contentsOf: file), let kept = try? Self.decoder.decode(Kept.self, from: data) else { throw LibraryError.unreadable }
            self.kept = kept
            // Lengths taken from files before they were looked at.
            for (index, book) in self.kept.books.enumerated() where book.files.contains(where: { AVBookReader.length($0.duration) != $0.duration }) {
                for file in book.files.indices { self.kept.books[index].files[file].duration = AVBookReader.length(book.files[file].duration) }
                self.kept.books[index].chapters = book.chapters.filter { AVBookReader.length($0.start) == $0.start }
            }
            // After the lengths, which can take out every chapter a book had.
            for i in self.kept.books.indices where !self.kept.books[i].isSane { self.kept.books[i] = self.kept.books[i].sane }
        } else {
            kept = Kept()
        }
        // A copy of a removed book that was cut short as it was added again: it would hide what was kept of it.
        let here = Set(kept.books.map(\.id)), maps = folder.appending(path: "Maps")
        for id in ((try? FileManager.default.contentsOfDirectory(atPath: maps.path)) ?? []).compactMap(UUID.init) where !here.contains(id) {
            let half = books.appending(path: id.uuidString)
            let home = maps.appending(path: id.uuidString)
            guard FileManager.default.fileExists(atPath: half.path), FileManager.default.fileExists(atPath: home.appending(path: RemovedBook.fileName).path) else { continue }
            // The audio first, for room. Its words can be here only, when there was none for them as it was removed.
            for name in (try? FileManager.default.contentsOfDirectory(atPath: half.path)) ?? [] where !(RemovedKeep.small + RemovedKeep.plain).contains(name) {
                try? FileManager.default.removeItem(at: half.appending(path: name))
            }
            if RemovedKeep.pack(from: half, to: home) { try? FileManager.default.removeItem(at: half) }
        }
    }

    public func books() -> [Book] { kept.books }

    public func book(_ id: UUID) -> Book? { kept.books.first { $0.id == id } }

    /// The book played most recently, else the one added most recently.
    public func latest() -> Book? {
        kept.books.filter { $0.lastPlayed != nil }.max { $0.lastPlayed! < $1.lastPlayed! } ?? kept.books.max { $0.added < $1.added }
    }

    /// The ID a removed book of this one file had, else a new one.
    public func id(forFingerprint fingerprint: String) -> UUID { id(forFiles: [fingerprint]) }

    /// The ID a removed book of these files had, else a new one. Not one in use again, or being added at this moment: this book would
    /// take its place and delete it. And not that of a book of more files: a part of it would write over what was kept of the whole.
    public func id(forFiles prints: [String]) -> UUID {
        for id in [prints.count > 1 ? kept.removed[Self.together(prints)] : nil, prints.first.flatMap { kept.removed[$0] }].compactMap(\.self) {
            guard book(id) == nil, !claimed.contains(id) else { continue }
            if let old = RemovedKeep.read(maps(for: id)), prints.count < old.book.files.count, !old.isOf(prints) { continue }
            return id
        }
        return UUID()
    }

    /// As above, for files about to be copied into its folder: nobody else is given it until the book is added, or `release`.
    func claim(forFiles prints: [String]) -> UUID {
        let id = id(forFiles: prints)
        claimed.insert(id)
        return id
    }

    func release(_ id: UUID) { claimed.remove(id) }

    private var claimed: Set<UUID> = []

    /// A book of several files is known by all of them: each can be a book of its own too.
    private static func together(_ prints: [String]) -> String { prints.joined(separator: "|") }

    /// Notes what a book that is going is known by, for when it comes back.
    private func remember(_ book: Book, in next: inout Kept) {
        for prints in [book.files.map(\.fingerprint), RemovedKeep.read(maps(for: book.id))?.prints ?? []] {
            for print in prints {
                // One of its files that was a book of its own, removed too, stays known as that: the whole is known by all its files.
                if prints.count > 1, let other = kept.removed[print], other != book.id, RemovedKeep.read(maps(for: other))?.isOf([print]) == true { continue }
                next.removed[print] = book.id
            }
            if prints.count > 1 { next.removed[Self.together(prints)] = book.id }
        }
    }

    /// Adds a book, or replaces the one with the same ID. Refuses a file that another book already has.
    public func add(_ book: Book) throws {
        if let folder = book.link?.folder, gone.contains(folder) { throw CancellationError() }
        let prints = Set(book.files.map(\.fingerprint))
        if let twin = kept.books.first(where: { other in other.id != book.id && other.files.contains { prints.contains($0.fingerprint) } }) {
            throw LibraryError.alreadyHere(twin.id)
        }
        var next = kept
        next.books.removeAll { $0.id == book.id }
        // One that was here before gets back what was heard of it, its words and its map.
        let brought = RemovedKeep.bringBack(book, from: maps(for: book.id), to: folder(for: book.id))
        next.books.append(brought ?? book)
        // Another removed book with one of these files keeps its way back.
        for (print, id) in kept.removed where id == book.id { next.removed[print] = nil }
        try save(next)
        claimed.remove(book.id)
        // Only now that it is in the library for good.
        if brought != nil { RemovedKeep.clear(maps(for: book.id)) }
    }

    /// Adds the books found in a linked folder, one for each group of files. Returns how many were added.
    public func list(_ groups: [[FoundFile]], in folder: LinkedFolder) throws -> Int {
        // No longer linked by the time it had been looked through: its books would have nowhere to be fetched from.
        guard kept.folders?.contains(where: { $0.id == folder.id }) == true else { throw CancellationError() }
        return try add(new: groups.filter { !$0.isEmpty }.map { Linking.book(for: $0, in: folder, id: UUID()) })
    }

    /// Adds many books that are not here yet, with one save. Each gets the ID it had when it was here before, or keeps its own.
    /// One whose file another book has is passed over. Returns how many were added.
    public func add(new books: [Book]) throws -> Int {
        if books.contains(where: { $0.link.map { gone.contains($0.folder) } ?? false }) { throw CancellationError() }
        var next = kept, used = Set(kept.books.map(\.id)).union(claimed), prints = Set(kept.books.flatMap { $0.files.map(\.fingerprint) })
        var added: Set<UUID> = [], brought: [UUID] = []
        for var book in books {
            let mine = book.files.map(\.fingerprint)
            guard prints.isDisjoint(with: mine) else { continue }
            // Two of these can have been parts of one removed book: only one of them can be it.
            if case let before = id(forFiles: mine), !used.contains(before) { book.id = before }
            let back = RemovedKeep.bringBack(book, from: maps(for: book.id), to: folder(for: book.id))
            if back != nil { brought.append(book.id) }
            next.books.append(back ?? book)
            used.insert(book.id)
            added.insert(book.id)
            prints.formUnion(mine)
        }
        guard !added.isEmpty else { return 0 }
        next.removed = next.removed.filter { !added.contains($0.value) }
        try save(next)
        for id in brought { RemovedKeep.clear(maps(for: id)) }
        return added.count
    }

    /// Changes many books in the same way, with one save.
    public func update(_ ids: [UUID], _ change: @Sendable (inout Book) -> Void) throws {
        let ids = Set(ids)
        var next = kept
        guard next.books.contains(where: { ids.contains($0.id) }) else { return }
        for index in next.books.indices where ids.contains(next.books[index].id) { change(&next.books[index]) }
        try save(next)
    }

    public func update(_ id: UUID, _ change: @Sendable (inout Book) -> Void) throws {
        guard let index = kept.books.firstIndex(where: { $0.id == id }) else { return }
        var next = kept
        change(&next.books[index])
        try save(next)
    }

    /// The books with no series whose file was not asked for one.
    func booksToAskForSeries() -> [Book] {
        kept.books.filter { !$0.hasSeries && kept.askedSeries?.contains($0.id) != true }
    }

    /// Notes what the files of many books say of their series, with one save. A series that is there stays. Returns how many books got one.
    func note(series answers: [UUID: SeriesFinder.Answer]) throws -> Int {
        var next = kept, found = 0
        for index in next.books.indices {
            guard !next.books[index].hasSeries, let name = answers[next.books[index].id]?.name else { continue }
            (next.books[index].series, next.books[index].seriesNumber) = (name, answers[next.books[index].id]?.number)
            found += 1
        }
        next.askedSeries = (kept.askedSeries ?? []).union(answers.keys).intersection(next.books.map(\.id))
        try save(next)
        return found
    }

    /// The books whose files were not asked for all their chapters. The sample has the one it was given.
    func booksToAskForChapters() -> [Book] { kept.books.filter { $0.sample != true && kept.askedChapters?.contains($0.id) != true } }

    func asksForChapters(_ id: UUID) -> Bool { kept.askedChapters?.contains(id) != true && book(id)?.sample != true }

    /// Notes the chapters found in the files of many books, with one save. A book whose chapters changed meanwhile, or that was asked by
    /// another, is left as it is. Returns the books that got more: what is kept by the numbers of theirs is still to be moved (`finishMoves`).
    func note(chapters answers: [UUID: ChapterFinder.Answer]) throws -> Set<UUID> {
        var next = kept, asked = kept.askedChapters ?? [], old: [Book] = []
        for index in next.books.indices {
            let book = next.books[index]
            guard let answer = answers[book.id], !asked.contains(book.id), answer.had == book.chapters else { continue }
            asked.insert(book.id)
            guard answer.chapters != book.chapters else { continue }
            old.append(book)
            next.books[index].chapters = answer.chapters
            renumber(book, in: &next)
        }
        asked.formIntersection(next.books.map(\.id))
        guard asked != kept.askedChapters else { return [] }
        next.askedChapters = asked
        try save(next)
        return Set(old.map(\.id))
    }

    /// Notes, with the change itself, that a book's chapters are others than what is kept by their numbers goes by.
    private func renumber(_ was: Book, in next: inout Kept) {
        guard next.chapterMoves?[was.id] == nil, ChapterNumbers.has(in: folder(for: was.id)) else { return }
        next.chapterMoves = (next.chapterMoves ?? [:]).merging([was.id: was.chapters]) { old, _ in old }
    }

    /// The words kept of a book, counted by the chapters it has now, also when their file is not. They note those chapters, so they can be
    /// held and written later, whatever chapters the book gets meanwhile.
    @concurrent public nonisolated func heardWords(_ id: UUID) async -> HeardWords? {
        let url = folder(for: id).appending(path: HeardWords.fileName)
        while true {
            let (old, book) = await numbering(id)
            let read = HeardWords.read(url)
            // Changed or moved while it was read: it is not known which of the two this is.
            let after = await numbering(id)
            guard after.old == old, after.book?.chapters == book?.chapters else { continue }
            guard var words = read, let book else { return read }
            words.renumber(from: old ?? book.chapters, to: book.chapters, duration: book.duration)
            return words
        }
    }

    private func numbering(_ id: UUID) -> (old: [Chapter]?, book: Book?) { (kept.chapterMoves?[id], book(id)) }

    /// Whether opening this book can give it other chapters. What is held of it is let go of first.
    public func chaptersCanChange(_ id: UUID) -> Bool { kept.chapterMoves?[id] != nil || asksForChapters(id) }

    /// The books with numbers still to move.
    func chapterMoves() -> [UUID] { kept.chapterMoves.map { Array($0.keys) } ?? [] }

    func chapterMove(_ id: UUID) -> (old: [Chapter], book: Book)? {
        guard let old = kept.chapterMoves?[id], let book = book(id) else { return nil }
        return (old, book)
    }

    func moved(_ done: [UUID: ChapterMoves.Move]) throws {
        guard let waiting = kept.chapterMoves else { return }
        // One whose chapters changed again meanwhile still waits, for the newer.
        let left = waiting.filter { id, old in done[id].map { $0.old != old || $0.new != book(id)?.chapters } ?? true }
        guard left.count < waiting.count else { return }
        var next = kept
        next.chapterMoves = left.isEmpty ? nil : left
        try save(next)
    }

    /// Changes a book, which may give it other chapters.
    func refill(_ id: UUID, _ change: @Sendable (inout Book) -> Void) throws {
        guard let index = kept.books.firstIndex(where: { $0.id == id }) else { return }
        var next = kept
        change(&next.books[index])
        if next.books[index].chapters.map(\.start) != kept.books[index].chapters.map(\.start) { renumber(kept.books[index], in: &next) }
        try save(next)
    }

    /// Notes the numbers of many books with one save, and none when nothing is new.
    public func note(_ numbers: [UUID: BookNumbers]) throws {
        var next = kept
        for index in next.books.indices { if let found = numbers[next.books[index].id] { next.books[index].numbers = found } }
        if next.books != kept.books { try save(next) }
    }

    /// Notes how long the server says these books are, with one save, and none when nothing is new.
    public func note(lengths: [UUID: Double]) throws {
        var next = kept
        for index in next.books.indices { if let found = lengths[next.books[index].id], found > 0 { next.books[index].link?.seconds = found } }
        if next.books != kept.books { try save(next) }
    }

    /// Keeps what a book going away leaves behind. Throws when not even what was heard could be kept; false without the room for its words.
    private func keep(_ book: Book) throws -> Bool {
        // It is kept with the chapters it has now.
        if let old = kept.chapterMoves?[book.id] {
            guard ChapterNumbers.move(in: folder(for: book.id), from: old, to: book.chapters, duration: book.duration) else { throw CocoaError(.fileWriteUnknown) }
        }
        let place = (try? Data(contentsOf: root.appending(path: "Places").appending(path: "\(book.id.uuidString).json"))).flatMap { try? JSONDecoder().decode(Place.self, from: $0) }
        return try RemovedKeep.keep(book, from: folder(for: book.id), to: maps(for: book.id), place: place?.seconds ?? 0, marks: MarkStore.count(book.id, in: root))
    }

    /// Deletes the folder of a book no longer in the library. What there was no room to keep of it is kept once its audio is gone.
    private func clear(_ book: Book, whole: Bool) -> Bool {
        let folder = folder(for: book.id)
        var whole = whole
        if !whole {
            for file in book.files where !file.name.isEmpty { try? FileManager.default.removeItem(at: folder.appending(path: file.name)) }
            whole = RemovedKeep.pack(from: folder, to: maps(for: book.id))
        }
        try? FileManager.default.removeItem(at: folder)
        return whole
    }

    /// What a removed book was read as, and when its files last changed.
    private struct Seen { var stamps: [Date?], found: RemovedBook? }
    private var seen: [UUID: Seen] = [:]
    /// How many were read, not held.
    private(set) var removedRead = 0

    /// The books no longer here that had marks or a map, the last removed first. Only those whose files changed are read again.
    public func removedBooks() -> [RemovedBook] {
        let here = Set(kept.books.map(\.id))
        let ids = ((try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: "Maps").path)) ?? []).compactMap(UUID.init).filter { !here.contains($0) }
        let all = Set(ids)
        seen = seen.filter { all.contains($0.key) }
        return ids.compactMap { id -> RemovedBook? in
            let stamps = [maps(for: id).appending(path: RemovedBook.fileName), map(for: id), root.appending(path: "Marks").appending(path: "\(id.uuidString).json")]
                .map { (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.modificationDate] as? Date }
            if let there = seen[id], there.stamps == stamps { return there.found }
            removedRead += 1
            var found = RemovedKeep.read(maps(for: id))
            if found != nil {
                let marks = MarkStore.count(id, in: root)
                found!.marks = marks
                // Its edits are read only when they could change the answer: many removed books make a long wait otherwise.
                // One with nothing left is still there to forget: its place, its log and its binned marks are.
                if !found!.hasMap {
                    let edits = CastEdits.read(map(for: id))
                    found!.hasMap = RemovedKeep.holds(edits)
                    if found!.quiet == true, marks == 0, edits.isEmpty { found = nil }
                }
            }
            seen[id] = Seen(stamps: stamps, found: found)
            return found
        }.sorted { $0.removed > $1.removed }
    }

    /// Forgets a removed book for good: its map, its place and its log. Its marks are the mark store's to forget. A book in the
    /// library is left as it is.
    public func forget(_ id: UUID) throws {
        guard book(id) == nil else { return }
        var next = kept
        next.removed = kept.removed.filter { $0.value != id }
        try save(next)
        let name = "\(id.uuidString).json"
        // Its map last: while that is there it is listed, to try again.
        for url in [folder(for: id), root.appending(path: "Places").appending(path: name), root.appending(path: "PlayLogs").appending(path: name), maps(for: id)] {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
    }

    /// Deletes the book's audio and cover. Its marks, its place and its map are kept. Throws, with the book left as it was, when what was
    /// heard cannot be kept. False when its words and the people in it could not be.
    @discardableResult public func remove(_ id: UUID) throws -> Bool {
        guard let book = book(id) else { return true }
        let whole = try keep(book)
        var next = kept
        next.books.removeAll { $0.id == id }
        next.chapterMoves?[id] = nil
        remember(book, in: &next)
        if book.link != nil { next.hidden = (kept.hidden ?? []) + book.files.map(\.fingerprint) }
        try save(next)
        return clear(book, whole: whole)
    }

    public func folders() -> [LinkedFolder] { kept.folders ?? [] }

    public func hidden() -> Set<String> { Set(kept.hidden ?? []) }

    public func link(_ folder: LinkedFolder) throws {
        var next = kept
        next.folders = (kept.folders ?? []).filter { $0.id != folder.id } + [folder]
        // Linking a folder again brings back the books removed from it.
        next.hidden = kept.hidden?.filter { !$0.hasPrefix(Linking.fingerprint(folder: folder.name, path: "")) }
        try save(next)
    }

    /// Another way to find the same folder. Nothing of its books changes.
    public func renew(_ id: UUID, bookmark: Data) throws {
        guard let index = kept.folders?.firstIndex(where: { $0.id == id }) else { return }
        var next = kept
        next.folders?[index].bookmark = bookmark
        try save(next)
    }

    /// Takes a folder's books off the list and frees their copies. Their marks, places and maps are kept, and the folder is not touched.
    @discardableResult public func unlink(_ id: UUID) throws -> Bool {
        var next = kept
        let gone = kept.books.filter { $0.link?.folder == id }
        var whole: [UUID: Bool] = [:]
        for book in gone { whole[book.id] = try keep(book) }
        next.books.removeAll { $0.link?.folder == id }
        for book in gone { remember(book, in: &next); next.chapterMoves?[book.id] = nil }
        next.folders = (kept.folders ?? []).filter { $0.id != id }
        try save(next)
        return gone.map { clear($0, whole: whole[$0.id] ?? true) }.allSatisfy(\.self)
    }

    /// Lets go of a server, in one step: books whose audio is here stay, as books of the phone's own, and the others go, with what was
    /// kept of them put by. One of them being listed at this moment is not added any more.
    public func disconnect(_ id: UUID) throws {
        gone.insert(id)
        var done = false
        defer { if !done { gone.remove(id) } }
        let theirs = kept.books.filter { $0.link?.folder == id }
        guard !theirs.isEmpty else { done = true; return }
        var next = kept, whole: [UUID: Bool] = [:]
        // One that nothing can be kept of now, as on a full phone, stays too.
        for book in theirs where !hasAudio(book) { whole[book.id] = try? keep(book) }
        next.books.removeAll { whole[$0.id] != nil }
        for index in next.books.indices where next.books[index].link?.folder == id {
            next.books[index].link = nil
            next.books[index].keep = nil
        }
        for book in theirs where whole[book.id] != nil { remember(book, in: &next); next.chapterMoves?[book.id] = nil }
        try save(next)
        done = true
        for book in theirs { if let whole = whole[book.id] { _ = clear(book, whole: whole) } }
    }

    /// Servers let go of since the app began. A new connection to the same one has another id.
    private var gone: Set<UUID> = []

    /// Whether the book's audio is on this phone, inside Gleeman: every file of it.
    public nonisolated func hasAudio(_ book: Book) -> Bool {
        // A book listed by a server has one file with no name until it is fetched: that is not a file that is here.
        // Nor is a linked one whose files have landed and were not read: its length and its chapters are not known yet.
        !book.files.isEmpty && !book.isWaiting && book.files.allSatisfy { !$0.name.isEmpty && FileManager.default.fileExists(atPath: folder(for: book.id).appending(path: $0.name).path) }
    }

    /// Deletes what a fetch that was cut short left, as when the app was ended: linked books whose files were not all here, or not read.
    /// Not of one that is to be kept here: it is fetched again, over them.
    public func freeParts() {
        for book in kept.books where book.link != nil && book.keep != true && !hasAudio(book) { free(book) }
    }

    /// Deletes Gleeman's copy of a linked book's audio. The cover and everything known about the book stay.
    public nonisolated func free(_ book: Book) {
        guard book.link != nil else { return }
        for file in book.files where !file.name.isEmpty { try? FileManager.default.removeItem(at: folder(for: book.id).appending(path: file.name)) }
    }

    /// Puts these books in the place of those, in one step: for joining and splitting. No file is touched, and nothing is hidden.
    public func replace(_ old: [UUID], with new: [Book]) throws {
        var next = kept
        for book in kept.books where old.contains(book.id) { for file in book.files { next.removed[file.fingerprint] = book.id } }
        next.books.removeAll { old.contains($0.id) || new.map(\.id).contains($0.id) }
        next.books += new
        // One of several may have files that were never asked.
        next.askedChapters?.subtract(new.map(\.id))
        // What they keep by the numbers of their chapters was made anew with them.
        next.chapterMoves = next.chapterMoves?.filter { !old.contains($0.key) && !new.map(\.id).contains($0.key) }
        try save(next)
    }

    /// What the listener kept for a book's map. Beside the places and marks, not in the book's folder: it stays when the book goes,
    /// and it is in the phone's backup.
    public nonisolated func map(for id: UUID) -> URL { maps(for: id).appending(path: CastEdits.fileName) }

    private nonisolated func maps(for id: UUID) -> URL { root.appending(path: "Maps").appending(path: id.uuidString) }

    /// Where a book's story and words are: its folder, or for a removed book where its map is kept.
    public nonisolated func home(for id: UUID) -> URL {
        let folder = folder(for: id), maps = maps(for: id)
        return !FileManager.default.fileExists(atPath: folder.path) && FileManager.default.fileExists(atPath: maps.appending(path: RemovedBook.fileName).path) ? maps : folder
    }

    /// Where a book's audio and cover are kept.
    public nonisolated func folder(for id: UUID) -> URL { root.appending(path: "Books").appending(path: id.uuidString) }

    private func save(_ next: Kept) throws {
        var next = next
        for i in next.books.indices where !next.books[i].isSane { next.books[i] = next.books[i].sane }
        try Self.encoder.encode(next).write(to: file, options: .atomic)
        saves += 1
        kept = next
    }

    private static let decoder = JSONDecoder()
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()
}
