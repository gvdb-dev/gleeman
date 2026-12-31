import Foundation

/// What an app gives and takes.
public protocol CloudShelf: Sendable {
    /// Every book, or nil when the library cannot be read now: an empty list would say they were all removed.
    func books() async -> [Book]?
    func prints(of book: Book) async -> [String]
    func placeStamps() async -> [UUID: Date]
    /// Nil when it cannot be read now.
    func place(of book: UUID) async -> Place?
    func markStamps() async -> [UUID: Date]
    func marks(of book: UUID) async throws -> (marks: [Mark], deleted: [UUID: Date])
    func receive(_ news: [MarkNews], in book: UUID) async throws -> Set<UUID>
    /// For a book never begun here.
    func begin(_ book: UUID, at place: RemotePlace) async
    func finish(_ book: UUID, _ finished: Bool, at: Date) async
}

/// Keeps this device's places and marks in step with the listener's other devices.
public actor CloudRound {
    public enum State: Equatable, Sendable {
        case off
        /// On, and nothing from another device yet.
        case waiting
        case inStep(Date, books: Int, doubtful: [String])
        case trouble(CloudTrouble, last: Date?)
        /// Off by itself, until it is turned on again.
        case removed, otherAccount, damaged
    }

    public struct Outcome: Equatable, Sendable {
        public var state: State, offer: RemotePlace? = nil
        /// For the log: how many marks came and went, wait for their book, and could not be used.
        public var taken = 0, sent = 0, waiting = 0, passed = 0, refused = 0
    }

    private struct Stopped: Error {}
    private struct Seen { var book: Book, stamp: Date?, record: CloudBook, isPlaceKnown: Bool }

    private let store: any CloudStore, shelf: any CloudShelf
    private let device: String, app: String, deviceName: String, now: @Sendable () -> Date

    private var files: CloudFiles
    private var on: CloudFiles.On?
    private var memory = CloudMemory(), written: CloudMemory?
    public private(set) var state = State.off
    /// Moves when it is turned on or off, so a round that was under way stops.
    private var turn = 0
    private var notBefore: Date?
    private var seen: [UUID: Seen] = [:]
    private var matched: (mine: [CloudBook], theirs: [CloudBook], twins: CloudTwins)?
    private var isBusy = false, queue: [CheckedContinuation<Void, Never>] = []

    public init(store: any CloudStore, shelf: any CloudShelf, folder: URL, device: String, app: String, deviceName: String, now: @escaping @Sendable () -> Date = { .now }) {
        (self.store, self.shelf, self.device, self.app, self.deviceName, self.now) = (store, shelf, device, app, deviceName, now)
        files = CloudFiles(folder: folder)
    }

    // MARK: On and off

    public func turnOn(_ choice: CloudChoice) {
        guard load() else { return }
        var new = on ?? .init()
        let wasOn = new.active && new.why == nil
        if new.why != nil {
            // Forgotten here is forgotten, whoever sends it again.
            let forgotten = memory.forgotten
            (memory, new.last, new.read) = (CloudMemory(), nil, nil)
            memory.forgotten = forgotten
        }
        (new.active, new.choice, new.why) = (true, choice, nil)
        // Before the switch itself: with no memory beside it, a switch that is on means the memory was lost.
        guard files.write(memory) else { return }
        written = memory
        // One that was on already has only a switch changed: what it said still holds.
        set(new, wasOn ? state : .waiting)
    }

    /// What is remembered stays, so what changes until it is turned on again is still seen as a change.
    public func turnOff() {
        guard load(), var new = on else { return }
        new.active = false
        set(new, .off)
    }

    /// Takes it all out of iCloud, for every device. They turn themselves off when they find it gone.
    public func removeFromCloud() async throws(CloudTrouble) {
        await take()
        defer { give() }
        guard load() else { throw .away }
        // In somebody else's iCloud there may be another person's.
        let account = try await store.account()
        if let known = memory.account, known != account { throw .otherAccount }
        try await store.remove()
        end(.removed)
    }

    private func end(_ why: CloudFiles.Why) {
        var new = on ?? .init()
        (new.active, new.why) = (false, why)
        set(new, Self.state(why))
    }

    private func set(_ new: CloudFiles.On, _ state: State) {
        turn += 1
        notBefore = nil
        on = new
        self.state = state
        files.write(new)
    }

    private static func state(_ why: CloudFiles.Why?) -> State {
        switch why {
        case .removed: .removed
        case .otherAccount: .otherAccount
        case .damaged: .damaged
        case nil: .off
        }
    }

    /// False when the files are there and cannot be read now, as on a phone that was not unlocked since it started.
    private func load() -> Bool {
        guard on == nil else { return true }
        switch files.readOn() {
        case .unreadable: return false
        case .missing: on = .init()
        case .damaged: on = .init(why: .damaged)
        case .kept(let kept):
            switch files.readMemory() {
            case .unreadable: return false
            case .kept(let there): (memory, written) = (there, there)
            // Without it, a place that was removed cannot be told from one that never was.
            case .missing, .damaged: if kept.active { end(.damaged); return true }
            }
            on = kept
        }
        state = on?.active == true ? .waiting : Self.state(on?.why)
        return true
    }

    private func keep() {
        guard memory != written, files.write(memory) else { return }
        written = memory
    }

    // MARK: One at a time

    private func take() async {
        if isBusy { await withCheckedContinuation { queue.append($0) } } else { isBusy = true }
    }
    private func give() {
        if queue.isEmpty { isBusy = false } else { queue.removeFirst().resume() }
    }

    // MARK: What the app says

    /// What is kept in step, as last chosen.
    public var choice: CloudChoice { load() ? on?.choice ?? CloudChoice() : CloudChoice() }

    /// The names of the listener's devices with the other app, the one listened on last first.
    public var others: [String] {
        guard load() else { return [] }
        var names: [String] = []
        for book in memory.books.values.filter({ $0.app != app && $0.removed == nil }).sorted(by: { $0.saved > $1.saved }) where !names.contains(book.deviceName) { names.append(book.deviceName) }
        return names
    }

    /// Whether it was ever turned on here.
    public static func isUsed(in folder: URL) -> Bool { CloudFiles.isUsed(in: folder) }

    /// Whether the bin may be emptied by itself: a mark changed elsewhere should have had its chance.
    public var readToday: Bool {
        guard load() else { return false }
        guard let on, on.active else { return true }
        return on.read.map { Calendar.current.isDate($0, inSameDayAs: now()) } ?? false
    }

    public func answered(_ book: UUID, _ place: RemotePlace, stay: Bool) {
        guard load() else { return }
        memory.offers.answered(book, place, stay: stay, now: now())
        keep()
    }

    /// Play was pressed, after this long a rest.
    public func played(_ book: UUID, after rest: TimeInterval) {
        guard load() else { return }
        memory.offers.played(book, after: rest)
        keep()
    }

    /// The marks of a book the listener had forgotten. They stay in iCloud and on the other devices, and out of this one.
    public func forget(_ marks: [UUID]) {
        guard load() else { return }
        // Also those that may only just be on their way.
        for id in marks {
            memory.forgotten[id] = now()
            if let held = memory.pending.removeValue(forKey: id) { memory.marks[id] = .init(base: CloudBase(held.mark)) }
        }
        keep()
    }

    /// How many of these are in iCloud and would come back with their book.
    public func inCloud(_ marks: [UUID]) -> Int {
        guard load(), let on, on.active, on.choice.marks else { return 0 }
        return marks.count { id in memory.marks[id].map { $0.tag != nil && $0.base?.isGone == false } ?? false }
    }

    /// Where the listener is in one book, now.
    public func say(_ book: UUID) async {
        await take()
        defer { give() }
        guard load(), let on, on.active, on.choice.places, memory.zone != nil, notBefore.map({ now() >= $0 }) ?? true else { return }
        let turn = turn
        do {
            guard let own = await shelf.books()?.first(where: { $0.id == book }), let record = await record(own, await shelf.placeStamps()[book]), seen[book]?.isPlaceKnown == true,
                  memory.books[record.id] != record else { return }
            guard try await store.account() == memory.account else { return }
            try still(turn)
            // First whether the place is still the one this device knows.
            var out = Outcome(state: state)
            guard try await read(turn, &out) else { return }
            if try await store.save([record], []).books.contains(record.id) { memory.books[record.id] = record }
        } catch { failed(error, turn) }
    }

    // MARK: A round

    /// Reads what others left, settles it with what is here, and leaves word of it. `open` is the book whose place may be asked about.
    @discardableResult public func round(open: UUID? = nil) async -> Outcome {
        await take()
        defer { give() }
        guard load(), let on, on.active, notBefore.map({ now() >= $0 }) ?? true else { return Outcome(state: state) }
        let turn = turn
        var out = Outcome(state: state)
        do {
            try await go(on.choice, open: open, turn, &out)
        } catch { failed(error, turn) }
        out.state = state
        if self.on?.active != true { out.offer = nil }
        keep()
        return out
    }

    private func still(_ turn: Int) throws { if turn != self.turn { throw Stopped() } }

    private func failed(_ error: any Error, _ turn: Int) {
        guard turn == self.turn, let trouble = error as? CloudTrouble else { return }
        if trouble == .removed { return end(.removed) }
        if case .wait(let seconds) = trouble { notBefore = now().addingTimeInterval(seconds) }
        state = .trouble(trouble, last: on?.last)
    }

    private func go(_ choice: CloudChoice, open: UUID?, _ turn: Int, _ out: inout Outcome) async throws {
        guard let library = await shelf.books() else { throw Stopped() }
        try still(turn)

        // Whose iCloud is this?
        let account = try await store.account()
        try still(turn)
        if let known = memory.account, known != account { return end(.otherAccount) }
        memory.account = account
        if memory.zone == nil {
            let zone = try await store.make(nil)
            try still(turn)
            memory.zone = zone
            keep()
        }

        let before = on?.read
        guard try await read(turn, &out) else { return }
        on?.read = now()

        // My books, as they are now.
        let stamps = await shelf.placeStamps()
        var mine: [UUID: CloudBook] = [:]
        for book in library { if let record = await record(book, stamps[book.id]) { mine[book.id] = record } }
        try still(turn)
        let time = now(), theirs = memory.books.values.filter { $0.soundness(time) == .sound }
        let twins = await match(Array(mine.values), theirs)
        try still(turn)

        if choice.marks, isBack(library, twins) {
            // Their words are not here any more: all of it is read again.
            memory.token = nil
            guard try await read(turn, &out) else { return }
        }
        if choice.places { await takePlaces(&mine, twins, library, open: open) }
        try still(turn)
        var isFull = try await sayBooks(mine, turn)
        // Reading needs no room.
        if choice.marks { isFull = try await bringMarks(mine, library, twins, isFull, turn, &out) }

        if choice.places {
            for (id, found) in twins.found where seen[id]?.isPlaceKnown == true {
                guard let own = mine[id] else { continue }
                let offer = memory.offers.read(id, mine: Place(seconds: own.seconds, saved: own.saved), theirs: records(found), lastRead: before)
                if id == open { out.offer = offer }
            }
            memory.offers.forget(besides: Set(library.map(\.id)))
        }

        out.waiting = memory.pending.count
        if isFull { throw CloudTrouble.full }
        on?.last = now()
        if let on { files.write(on) }
        // A second Mac, or a second iPhone, is not the other app.
        state = theirs.contains { $0.app != app } ? .inStep(now(), books: twins.found.values.count { records($0).contains { $0.app != app } }, doubtful: twins.doubtful) : .waiting
    }

    /// Everything new goes into the memory, with how far was read, before any of it is used. False when it turned itself off.
    private func read(_ turn: Int, _ out: inout Outcome) async throws -> Bool {
        if let unread = memory.unread, now() >= unread.addingTimeInterval(86_400) { memory.token = nil }
        var news: CloudNews?, isWhole = memory.token == nil
        for _ in 0..<3 where news == nil {
            let since = memory.token
            isWhole = since == nil
            do throws(CloudTrouble) { news = try await store.news(since: since) } catch {
                if error == .oldToken, since != nil { memory.token = nil; continue }
                guard error == .reset else { throw error }
                try still(turn)
                // Nobody can read what is there. It is made again from the devices, as the same place, so none of them turns itself off.
                try await store.remove()
                memory.zone = try await store.make(memory.zone)
                memory.token = nil
            }
            try still(turn)
        }
        guard let news else { throw CloudTrouble.other(-2) }
        if let zone = news.zone, zone != memory.zone { end(.removed); return false }

        if isWhole {
            // What is not there has to be sent again.
            let there = Set(news.marks.map(\.mark.id))
            memory.books = [:]
            memory.stamps = [:]
            for id in memory.marks.keys where !there.contains(id) { memory.marks[id]?.tag = nil }
            // What was refused is tried again with it.
            for id in memory.marks.keys where memory.marks[id]?.never != nil { memory.marks[id]?.never = nil }
        }
        let time = now()
        out.passed = news.passed
        if news.passed > 0 { memory.unread = time } else if isWhole { memory.unread = nil }
        for book in news.books {
            if book.soundness(time) == .bad { out.passed += 1 } else { memory.books[book.id] = book }
        }
        for held in news.marks {
            let id = held.mark.id
            if held.mark.soundness(time) == .bad { out.passed += 1 }
            else if memory.forgotten[id] != nil {
                // Only which book it is of, for when that is added again.
                if held.mark.emptied != nil { (memory.forgotten[id], memory.marks[id]) = (nil, nil) } else { memory.marks[id] = .init(base: CloudBase(held.mark)) }
                memory.pending[id] = nil
            } else if let base = memory.marks[id]?.base, base.whole == CloudBase(held.mark).whole {
                // Nothing moved there: this device's own word coming back.
                memory.marks[id]?.tag = held.tag
                memory.pending[id] = nil
            } else { memory.pending[id] = held }
        }
        memory.token = news.token
        keep()
        return true
    }

    // MARK: Books and places

    /// What this device says of a book. Its place is only read again when it was written since.
    private func record(_ book: Book, _ stamp: Date?) async -> CloudBook? {
        guard book.sample != true else { return nil }
        if seen[book.id]?.book != book || seen[book.id]?.stamp != stamp || seen[book.id]?.isPlaceKnown == false {
            let place = await shelf.place(of: book.id)
            guard let record = CloudBook(book, prints: await shelf.prints(of: book), place: place ?? Place(saved: .distantPast), device: device, app: app, deviceName: deviceName) else { return nil }
            seen[book.id] = Seen(book: book, stamp: stamp, record: record, isPlaceKnown: place != nil)
        }
        guard var record = seen[book.id]?.record else { return nil }
        if on?.choice.places == false {
            (record.seconds, record.saved, record.finished, record.finishedAt) = (0, CloudLimit.first, false, nil)
        }
        return record
    }

    private func records(_ twins: [CloudTwins.Twin]) -> [CloudBook] { twins.flatMap(\.records).compactMap { memory.books[$0] } }

    /// Matched again only when a book came, went or changed its name or files. A place that moves is no reason.
    private func match(_ mine: [CloudBook], _ theirs: [CloudBook]) async -> CloudTwins {
        func still(_ books: [CloudBook]) -> [CloudBook] {
            books.map { book in
                var book = book
                (book.seconds, book.saved, book.finished, book.finishedAt) = (0, CloudLimit.first, false, nil)
                if book.removed != nil { book.removed = CloudLimit.first }
                return book
            }.sorted { $0.id < $1.id }
        }
        let here = still(mine), there = still(theirs)
        if let matched, matched.mine == here, matched.theirs == there { return matched.twins }
        let twins = await CloudTwins.find(here, among: there, device: device)
        matched = (here, there, twins)
        return twins
    }

    private func takePlaces(_ mine: inout [UUID: CloudBook], _ twins: CloudTwins, _ library: [Book], open: UUID?) async {
        for (id, found) in twins.found {
            guard var own = mine[id] else { continue }
            let theirs = records(found)
            if let last = theirs.filter({ $0.finishedAt != nil }).max(by: { $0.finishedAt! < $1.finishedAt! }), let at = last.finishedAt, at > own.finishedAt ?? .distantPast, last.finished != own.finished,
               // Heard here since it was finished there: it was begun again.
               !last.finished || at >= own.saved {
                await shelf.finish(id, last.finished, at: at)
                (own.finished, own.finishedAt) = (last.finished, at)
                mine[id] = own
            }
            // One that is open is asked about, not moved.
            if seen[id]?.isPlaceKnown == true, own.saved <= CloudLimit.first, own.seconds == 0, !own.finished, let place = CloudOffers.start(theirs) {
                memory.offers.notBegun(id)
                guard id != open else { continue }
                await shelf.begin(id, at: place)
                // Refused when it was opened meanwhile.
                if let begun = await shelf.place(of: id), begun.seconds == place.seconds {
                    (own.seconds, own.saved) = (begun.seconds, CloudLimit.kept(begun.saved))
                    mine[id] = own
                }
            }
        }
    }

    /// True when iCloud is full.
    private func sayBooks(_ mine: [UUID: CloudBook], _ turn: Int) async throws -> Bool {
        var word = mine.values.filter { memory.books[$0.id] != $0 && seen[$0.book ?? UUID()]?.isPlaceKnown == true }
        // One whose place cannot be read now is only said when nothing is known of it yet.
        word += mine.values.filter { memory.books[$0.id] == nil && seen[$0.book ?? UUID()]?.isPlaceKnown == false }
        for old in memory.books.values where old.device == device && old.removed == nil {
            guard let id = old.book, mine[id] == nil else { continue }
            var gone = old
            gone.removed = CloudLimit.kept(now())
            word.append(gone)
        }
        guard !word.isEmpty else { return false }
        let time = now(), sound = word.filter { $0.soundness(time) == .sound }
        for (count, piece) in Self.pieces(sound).enumerated() {
            let saved = try await store.save(piece, [])
            try still(turn)
            for book in piece where saved.books.contains(book.id) || saved.never.contains(book.id) { memory.books[book.id] = book }
            if count % 5 == 4 { keep() }
            if let wait = saved.wait { throw CloudTrouble.wait(wait) }
            if saved.full { return true }
        }
        return false
    }

    /// A hundred records take iCloud some seconds, at times twenty. What went is remembered, and written down every five hundred: in a large library that is megabytes.
    private static func pieces<One>(_ all: [One]) -> [[One]] { stride(from: 0, to: all.count, by: 100).map { Array(all[$0..<min($0 + 100, all.count)]) } }

    // MARK: Marks

    /// Which book here a mark from iCloud goes into, and whose clock is right. Nil when it has to wait.
    private func home(of mark: CloudMark, _ mine: [UUID: CloudBook], _ twins: CloudTwins) -> (book: UUID, clock: CloudSettle.Clock)? {
        for id in [memory.marks[mark.id]?.book, twins.homes[mark.home]] {
            guard let id, let own = mine[id] else { continue }
            if mark.emptied != nil || fits(mark.home, mark.homeLength, own, twins) { return (id, .same) }
            // Made in a book of this device that was joined or split since.
            if isMine(mark.home) { return (id, .mine) }
        }
        return nil
    }

    private func isMine(_ home: String) -> Bool { home.hasPrefix("book-\(device)-") }

    /// Whether times in the clock of `home`, as long as it was then, are right in this book as it is now.
    private func fits(_ home: String, _ length: Double, _ own: CloudBook, _ twins: CloudTwins) -> Bool {
        guard twins.homes[home] == own.book else { return false }
        if CloudTwins.sameClock(length, own.duration) { return true }
        // The same files can be measured a little differently by two apps.
        guard home != own.id, let there = memory.books[home], !own.prints.isEmpty, there.prints == own.prints else { return false }
        return CloudTwins.sameClock(length, there.duration)
    }

    /// True when iCloud is full.
    private func bringMarks(_ mine: [UUID: CloudBook], _ library: [Book], _ twins: CloudTwins, _ wasFull: Bool, _ turn: Int, _ out: inout Outcome) async throws -> Bool {
        let stamps = await shelf.markStamps(), added = Dictionary(library.map { ($0.id, $0.added) }) { first, _ in first }
        try still(turn)
        var books = Set(mine.keys.filter { stamps[$0] != memory.stamps[$0] })
        var isFull = wasFull, again = true, passes = 0
        while again, passes < 4 {
            passes += 1
            again = false
            let time = now()
            var waiting: [UUID: [(held: CloudHeld, clock: CloudSettle.Clock)]] = [:]
            for held in memory.pending.values where memory.forgotten[held.mark.id] == nil && held.mark.soundness(time) == .sound {
                if let home = home(of: held.mark, mine, twins) { waiting[home.book, default: []].append((held, home.clock)) }
            }
            books.formUnion(waiting.keys)

            var sends: [CloudSend] = [], from: [UUID: UUID] = [:], done: Set<UUID> = [], moved: Set<UUID> = []
            for id in books {
                guard let own = mine[id] else { continue }
                let settled = await settle(id, own, added[id], waiting[id] ?? [], twins, &out)
                try still(turn)
                guard let settled else { continue }
                for send in settled.sends { from[send.mark.id] = id }
                sends += settled.sends
                if settled.isDone { done.insert(id) }
                if settled.isMoved { moved.insert(id) }
            }
            // The book was forgotten while its marks were being read.
            sends.removeAll { memory.forgotten[$0.mark.id] != nil }

            books = moved
            again = !moved.isEmpty
            if isFull {
                done.subtract(sends.compactMap { from[$0.mark.id] })
            } else if !sends.isEmpty {
                for send in sends {
                    let base = CloudBase(send.mark)
                    var known = memory.marks[send.mark.id] ?? .init(book: from[send.mark.id])
                    if known.tried.last != base { known.tried = (known.tried + [base]).suffix(4) }
                    memory.marks[send.mark.id] = known
                }
                keep()
                var open = Set(sends.map(\.mark.id)), trouble: CloudTrouble?
                for (count, piece) in Self.pieces(sends).enumerated() {
                    let saved: CloudSaved
                    do throws(CloudTrouble) { saved = try await store.save([], piece) } catch { trouble = error; break }
                    try still(turn)
                    isFull = saved.full
                    for held in saved.marks {
                        let id = held.mark.id
                        memory.marks[id] = .init(base: CloudBase(held.mark), tag: held.tag, book: from[id] ?? memory.marks[id]?.book)
                        open.remove(id)
                        out.sent += 1
                    }
                    for send in piece where saved.never.contains(send.mark.record) {
                        memory.marks[send.mark.id]?.never = CloudBase(send.mark).whole
                        // It can have been a passing fault, so all is gone through again a day later.
                        memory.unread = time
                        out.refused += 1
                        open.remove(send.mark.id)
                    }
                    for held in saved.refused {
                        let id = held.mark.id
                        // Another device was first. One that cannot be right is never written over.
                        if held.mark.soundness(time) == .bad {
                            if let send = piece.first(where: { $0.mark.id == id }) { memory.marks[id]?.never = CloudBase(send.mark).whole }
                            open.remove(id)
                        } else if memory.forgotten[id] == nil { memory.pending[id] = held; again = true }
                    }
                    for id in saved.gone {
                        memory.marks[id]?.tag = nil
                        if memory.forgotten[id] != nil { memory.forgotten[id] = nil; memory.marks[id] = nil } else { again = true }
                    }
                    if count % 5 == 4 { keep() }
                    if let wait = saved.wait { trouble = .wait(wait) }
                    if isFull || trouble != nil { break }
                }
                let left = Set(open.compactMap { from[$0] })
                done.subtract(left)
                books.formUnion(left)
                if isFull { again = false }
                if let trouble { for id in done { memory.stamps[id] = stamps[id] }; throw trouble }
            }
            for id in done { memory.stamps[id] = stamps[id] }
        }
        return isFull
    }

    /// Whether a forgotten book was added again since. Its marks are asked for once more. What is forgotten is remembered for good: another device
    /// can send it again at any time.
    private func isBack(_ library: [Book], _ twins: CloudTwins) -> Bool {
        guard !memory.forgotten.isEmpty else { return false }
        let added = Dictionary(library.map { ($0.id, $0.added) }) { first, _ in first }
        var isBack = false
        for (id, at) in memory.forgotten {
            guard let base = memory.marks[id]?.base ?? memory.marks[id]?.tried.last, let book = twins.homes[base.home], let since = added[book], since > at else { continue }
            (memory.forgotten[id], memory.marks[id]) = (nil, nil)
            isBack = true
        }
        return isBack
    }

    /// Puts what came for one book into it, and gives what has to go out. Nil when its marks cannot be read or written now.
    private func settle(_ book: UUID, _ own: CloudBook, _ added: Date?, _ waiting: [(held: CloudHeld, clock: CloudSettle.Clock)], _ twins: CloudTwins, _ out: inout Outcome) async -> (sends: [CloudSend], isDone: Bool, isMoved: Bool)? {
        guard let there = try? await shelf.marks(of: book) else { return nil }
        var here = Dictionary(there.marks.map { ($0.id, $0) }) { first, _ in first }, deleted = there.deleted
        // Joined or split since: its marks are in this book now, and what waited for them can come in.
        var isMoved = false
        for id in here.keys {
            guard let known = memory.marks[id], known.book != book else { continue }
            memory.marks[id]?.book = book
            if memory.pending[id] != nil { isMoved = true }
        }
        // Forgotten, but it could not be deleted, and its book was added again since: it is a mark like any other.
        if let added, !memory.forgotten.isEmpty { for id in here.keys { if let at = memory.forgotten[id], added > at { memory.forgotten[id] = nil } } }

        /// A mark here as iCloud would have it. Nil when its times are in the clock of a book that no longer runs as this one.
        func form(_ mark: Mark, theirs: CloudMark?) -> CloudMark? {
            if let theirs, fits(theirs.home, theirs.homeLength, own, twins) { return CloudMark(mark, home: theirs.home, homeLength: theirs.homeLength) }
            guard let base = memory.marks[mark.id]?.base ?? theirs.map(CloudBase.init) else { return CloudMark(mark, home: own.id, homeLength: own.duration) }
            if fits(base.home, base.homeLength, own, twins) { return CloudMark(mark, home: base.home, homeLength: base.homeLength) }
            return isMine(base.home) ? CloudMark(mark, home: own.id, homeLength: own.duration) : nil
        }
        /// Emptied here. When it went into the bin is not always known: it stays there for thirty days.
        func gone(_ id: UUID, _ base: CloudBase, _ at: Date) -> CloudMark {
            var base = base
            if base.binned == nil { base.binned = at.addingTimeInterval(-30 * 86_400) }
            return CloudMark(gone: id, was: base, at: at)
        }

        // In.
        var settled: [UUID: (mark: CloudMark, held: CloudHeld)] = [:], news: [MarkNews] = []
        for (held, clock) in waiting {
            let theirs = held.mark, id = theirs.id, known = memory.marks[id]
            let mark = here[id]
            let my: CloudMark? = if let mark { form(mark, theirs: theirs) } else { deleted[id].map { gone(id, known?.base ?? CloudBase(theirs), $0) } }
            guard let my else {
                // Not here at all, or here with times that can't be compared.
                guard mark == nil, clock == .same || theirs.emptied != nil else { continue }
                settled[id] = (theirs, held)
                if theirs.emptied == nil { news.append(MarkNews(id: id, was: nil, now: theirs.mark(in: book), at: now())) }
                continue
            }
            let arrived = CloudBase(theirs).whole, tried = known?.tried.first { $0.whole == arrived }
            let result = CloudSettle.settle(base: known?.base, tried: tried, mine: my, theirs: theirs, clock: clock)
            settled[id] = (result, held)
            if let emptied = result.emptied {
                if let mark { news.append(MarkNews(id: id, was: mark, now: nil, at: emptied)) }
            } else if mark.map({ CloudMark($0, home: result.home, homeLength: result.homeLength) }) != result {
                news.append(MarkNews(id: id, was: mark, now: result.mark(in: book, over: mark), at: now()))
            }
        }
        if !news.isEmpty {
            guard let taken = try? await shelf.receive(news, in: book) else { return nil }
            out.taken += taken.count
            // Changed here in the meantime: looked at again with the next round.
            for one in news where !taken.contains(one.id) { settled[one.id] = nil }
        }
        for (id, one) in settled {
            memory.marks[id] = .init(base: CloudBase(one.held.mark), tag: one.held.tag, book: book)
            memory.pending[id] = nil
            if let emptied = one.mark.emptied { (here[id], deleted[id]) = (nil, emptied) } else { (here[id], deleted[id]) = (one.mark.mark(in: book, over: here[id]), nil) }
        }

        // Out.
        var outgoing: [CloudMark] = []
        for mark in here.values where memory.pending[mark.id] == nil && memory.forgotten[mark.id] == nil {
            if let mark = settled[mark.id]?.mark ?? form(mark, theirs: nil) { outgoing.append(mark) }
        }
        for (id, at) in deleted where memory.pending[id] == nil && memory.forgotten[id] == nil {
            guard let known = memory.marks[id], let base = known.base, !base.isGone || known.tag == nil else { continue }
            outgoing.append(settled[id]?.mark ?? gone(id, base, at))
        }
        let time = now()
        outgoing = outgoing.filter { mark in
            let known = memory.marks[mark.id], whole = CloudBase(mark).whole
            return (known?.base?.whole != whole || known?.tag == nil) && known?.never != whole
        }
        // One dated far ahead, by a clock that was wrong, is looked at again until its time comes.
        let isDone = !outgoing.contains { $0.soundness(time) == .early }
        return (outgoing.filter { $0.soundness(time) == .sound }.map { CloudSend(mark: $0, tag: memory.marks[$0.id]?.tag) }, isDone, isMoved)
    }
}
