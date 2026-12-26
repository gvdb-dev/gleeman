import GleemanKit
import Observation
import UIKit

/// Lines a book's text up with its audio, a chapter at a time, and says which sentence is being read.
/// Everything happens on this phone. The log says what was done and how long it took, never any words.
@MainActor @Observable final class ReadAlong {
    /// What became of a file the listener chose as a book's text.
    enum State: Equatable {
        case checking, same, different, otherLanguage
        case problem(String)
    }

    /// The name the text has in the book's folder.
    static let fileName = "text.epub"

    private(set) var state: [UUID: State] = [:]
    /// The text of the open book, and the map between it and the voice so far.
    private(set) var text: BookText?
    private(set) var map: TextMap?
    /// The chapters of the open book that have been lined up, and those that could not be.
    private(set) var done: Set<Int> = []
    private(set) var failed: Set<Int> = []
    /// The chapter being lined up now.
    private(set) var working: Int?
    /// Why nothing is being lined up, when something is waiting to be.
    private(set) var held: String?
    /// Why no more words are coming for now, when nothing is being worked on: "Paused".
    private(set) var resting: String?
    /// Goes up each time the open book's text is another one, so a page showing it knows to set it again.
    private(set) var textStamp = 0
    /// True when the open book's words were made from its audio. Those are not lined up: they come with their moments.
    @ObservationIgnored private var made = false

    @ObservationIgnored private unowned let model: Model
    @ObservationIgnored private let store: ReadAlongStore
    @ObservationIgnored private let transcriber = Transcriber()
    @ObservationIgnored private var open: UUID?
    @ObservationIgnored private var lining: Task<Void, Never>?
    @ObservationIgnored private var turn = 0
    /// How many seconds of a book this iPhone hears in a second, from the last piece it heard. It sets how long a piece is waited for.
    @ObservationIgnored private var pace: Double? = UserDefaults.standard.object(forKey: "readAlong.pace") as? Double
    /// What has been heard of chapters that were left part way, so going back to one does not start it again.
    @ObservationIgnored private var begun: [Int: [ClosedRange<Double>: [TimedWord]]] = [:]

    /// The simulator cannot turn speech into words. There, for looking at the screens, the words can come from a file.
    @ObservationIgnored private var standIn: [TimedWord]?
    var canListen: Bool { model.canTranscribe || standIn != nil }

    init(model: Model) {
        self.model = model
        #if DEBUG && targetEnvironment(simulator)
        struct Heard: Decodable { var text: String, start: Double, end: Double }
        if let path = ProcessInfo.processInfo.environment["GLEEMAN_HEARD"], let data = FileManager.default.contents(atPath: path), let words = try? JSONDecoder().decode([Heard].self, from: data) {
            standIn = words.map { TimedWord(text: $0.text, start: $0.start, end: $0.end) }
        }
        #endif
        let library = model.library
        store = ReadAlongStore { library.folder(for: $0) }
        UIDevice.current.isBatteryMonitoringEnabled = true
    }

    // MARK: - Adding and removing a text

    /// Checks a file is this book's text, and keeps a copy of it if it is. The listener's own file is only read.
    func add(_ epub: URL, to book: Book) async {
        state[book.id] = .checking
        let copy = URL.temporaryDirectory.appending(path: "text-\(UUID().uuidString).epub")
        defer { try? FileManager.default.removeItem(at: copy) }
        let scoped = epub.startAccessingSecurityScopedResource()
        let copied = (try? FileManager.default.copyItem(at: epub, to: copy)) != nil
        if scoped { epub.stopAccessingSecurityScopedResource() }
        guard copied else { return await stop(book, "The file could not be opened.", why: "not opened") }
        let read = await Task.detached { () -> Result<BookText, BookTextFailure> in
            do { return .success(try BookText(epub: copy)) } catch let failure as BookTextFailure { return .failure(failure) } catch { return .failure(BookTextFailure("This file is not an EPUB Gleeman can read.")) }
        }.value
        guard case let .success(text) = read else {
            if case let .failure(failure) = read { await stop(book, failure.description, why: failure.description.contains("locked") ? "locked" : "not read") }
            return
        }
        guard canListen else { return await stop(book, "This phone cannot turn speech into words, so Gleeman cannot follow the text.", why: "no transcriber") }
        guard model.library.hasAudio(book) else { return await stop(book, "This book is not on this phone yet. Fetch it, then add its text.", why: "no audio") }
        let began = Date.now
        do {
            if standIn == nil { _ = try await transcriber.prepare() }
            var heard: [[TimedWord]] = []
            for stretch in EditionCheck.stretches(duration: book.duration) { heard.append(try await words(in: book, stretch)) }
            let stretches = heard
            let verdict = await Task.detached { EditionCheck.verdict(heard: stretches, text: text) }.value
            let shorter = verdict == .same ? await Task.detached { EditionCheck.leavesOut(heard: stretches, text: text) }.value : false
            await model.log.write("edition", ["is": verdict.rawValue, "shorter": String(shorter), "took": String(format: "%.1f", Date.now.timeIntervalSince(began)), "text words": String(text.words.count), "heard": String(heard.joined().count)])
            switch verdict {
            case .same: try await keep(copy, text, from: epub.lastPathComponent, shorter: shorter, for: book)
            case .different: state[book.id] = .different
            case .otherLanguage: state[book.id] = .otherLanguage
            }
        } catch {
            await stop(book, "Gleeman could not listen to the book to check the text. Try again.", why: "\(error)")
        }
    }

    private func stop(_ book: Book, _ message: String, why: String) async {
        state[book.id] = .problem(message)
        await model.log.write("text refused", ["why": why])
    }

    private func keep(_ file: URL, _ text: BookText, from: String, shorter: Bool = false, for book: Book) async throws {
        let kept = model.library.folder(for: book.id).appending(path: Self.fileName), named = BookTextFile(name: Self.fileName, from: from, shorter: shorter ? true : nil)
        try? FileManager.default.removeItem(at: kept)
        try FileManager.default.copyItem(at: file, to: kept)
        try await store.forget(book.id)
        if model.player.book?.id == book.id {
            model.player.setText(named, readsAlong: book.readsAlong)
        } else {
            try await model.library.update(book.id) { $0.text = named }
        }
        await model.log.write("text added", ["words": String(text.words.count), "chapters": String(text.chapters.count)])
        state[book.id] = .same
        await model.refresh()
        // The words made from the audio stay beside it, for the book map and the marks.
        if open == book.id {
            // The old text's lining up must not go on: it would keep a map of words this text does not have.
            lining?.cancel()
            lining = nil
            turn += 1
            begun = [:]
            working = nil
            made = false
            resting = nil
            self.text = text
            textStamp += 1
            map = nil
            done = []
            failed = []
            lineUp()
        }
    }

    /// Lets go of a book's text and what was worked out from it. The book and its marks are untouched.
    func remove(from book: Book) async {
        if open == book.id {
            lining?.cancel()
            lining = nil
            turn += 1
            begun = [:]
            made = false
            resting = nil
            text = nil
            textStamp += 1
            map = nil
            done = []
            failed = []
            working = nil
        }
        try? FileManager.default.removeItem(at: model.library.folder(for: book.id).appending(path: book.text?.name ?? Self.fileName))
        try? await store.forget(book.id)
        if model.player.book?.id == book.id {
            model.player.setText(nil, readsAlong: nil)
        } else {
            try? await model.library.update(book.id) { $0.text = nil; $0.readsAlong = nil }
        }
        state[book.id] = nil
        await model.log.write("text removed")
        // The words made from the audio are still beside it: without them being the book's text again there is no way back to them.
        if FileManager.default.fileExists(atPath: model.library.folder(for: book.id).appending(path: HeardWords.fileName).path) {
            var book = book
            book.text = nil
            book.readsAlong = nil
            try? await useHeard(for: book)
            // On the page too: with every word made, no next piece would show them.
            if open == book.id {
                let url = model.library.folder(for: book.id).appending(path: HeardWords.fileName)
                await WordsFromAudio.shared.flush(model, book.id)
                if let heard = await Task.detached(operation: { HeardWords.read(url) }).value { await show(heard, of: book) }
            }
        }
        await model.refresh()
    }

    /// Opens a book on the playing screen with its words showing.
    func read(_ book: Book) async {
        guard let book = await model.library.book(book.id), let file = book.text else { return }
        if model.player.book?.id == book.id {
            model.player.setText(file, readsAlong: true, why: "text sheet")
            WordsFromAudio.shared.wordsOpened(model)
            model.showingCover = true
        } else {
            try? await model.library.update(book.id) { $0.readsAlong = true }
            guard let fresh = await model.library.book(book.id) else { return }
            await model.open(fresh)
        }
    }

    /// The listener is done with what the check said.
    func forget(_ book: UUID) { if state[book] != .checking { state[book] = nil } }

    // MARK: - The open book

    /// A book was opened, or the open one was let go of.
    func opened(_ book: Book?) async {
        guard book?.id != open || book == nil else { return }
        lining?.cancel()
        lining = nil
        turn += 1
        begun = [:]
        open = book?.id
        text = nil
        map = nil
        done = []
        failed = []
        working = nil
        held = nil
        resting = nil
        made = false
        textStamp += 1
        for told in model.extensions.onOpen { told(model, book) }
        guard let book, let file = book.text else { return }
        if file.made {
            made = true
            let url = model.library.folder(for: book.id).appending(path: file.name)
            await WordsFromAudio.shared.flush(model, book.id)
            if let heard = await Task.detached(operation: { HeardWords.read(url) }).value { await show(heard, of: book) }
            return
        }
        let url = model.library.folder(for: book.id).appending(path: file.name), mine = turn
        let read = await Task.detached { try? BookText(epub: url) }.value
        guard open == book.id, turn == mine, let read else { return }
        text = read
        textStamp += 1
        await store.reread(book.id)
        let kept = await store.map(book.id), lined = await store.chaptersDone(book.id)
        // Another book may have been opened during the waits: this one's map is not for it.
        guard open == book.id, turn == mine else { return }
        map = kept
        done = lined
        lineUp()
    }

    /// The listener moved to another chapter: that one is wanted first.
    func chapterChanged(to index: Int) {
        guard !made, text != nil, let working, working != index, !done.contains(index), !failed.contains(index) else { return }
        lining?.cancel()
        lining = nil
        self.working = nil
        lineUp()
    }

    /// The sentence being read at a place in the open book. Nil where the voice is not reading the text, or is not known to be yet.
    func sentence(at place: Double) -> Int? {
        guard let text, let word = map?.word(atTime: place) else { return nil }
        return text.sentence(atWord: word)
    }

    /// The sentence nearest the voice at a place in the open book: the one being read, else the last one known before it,
    /// as when the words made so far have not reached the voice. Nil when no words are known.
    func nearestSentence(at place: Double) -> Int? {
        guard let text, let word = map?.nearestWord(atTime: place) else { return nil }
        return text.sentence(atWord: word)
    }

    /// The word being spoken at a place in the open book. Nil where the voice is not reading the text.
    func word(at place: Double) -> Int? {
        guard let text, let word = map?.word(atTime: place), text.ranges.indices.contains(word) else { return nil }
        return word
    }

    /// Where in the book a sentence is read. Nil for one that has not been lined up, or is never read.
    func place(ofSentence index: Int) -> Double? {
        guard let text, let map, text.sentences.indices.contains(index) else { return nil }
        return text.sentences[index].lazy.compactMap { map.time(atWord: $0) }.first
    }

    /// The sentences read between two places in the open book, as whole paragraphs. Nil when none are known.
    func sentences(from start: Double, to end: Double) -> ClosedRange<Int>? {
        guard let text, let map else { return nil }
        let inside = map.anchors.filter { $0.time >= start && $0.time < end }
        guard let first = inside.first.flatMap({ text.sentence(atWord: $0.word) }), let last = inside.last.flatMap({ text.sentence(atWord: $0.word) }), first <= last else { return nil }
        return text.wholeParagraphs(around: first...last)
    }

    /// The sentences inside the open book's marks.
    func marked(_ marks: [Mark]) -> Set<Int> {
        guard let text, let map else { return [] }
        return text.sentences(markedBy: marks.map { $0.start...max($0.start, $0.end) }, map: map)
    }

    /// A book's map between its voice and its EPUB as far as it is kept, whether or not the book is open. Nil for one with nothing lined up.
    func savedMap(_ book: UUID) async -> TextMap? { await store.map(book) }

    // MARK: - Words made from the audio

    /// Says a book's words are the ones heard in its audio, kept beside it. Making them is not done here.
    func useHeard(for book: Book) async throws {
        let file = BookTextFile(name: HeardWords.fileName, made: true)
        try? FileManager.default.removeItem(at: model.library.folder(for: book.id).appending(path: Self.fileName))
        try await store.forget(book.id)
        state[book.id] = nil
        if model.player.book?.id == book.id {
            lining?.cancel()
            lining = nil
            turn += 1
            begun = [:]
            model.player.setText(file, readsAlong: book.readsAlong)
            made = true
            text = nil
            textStamp += 1
            map = nil
            done = []
            failed = []
            working = nil
        } else {
            try await model.library.update(book.id) { $0.text = file }
        }
        await model.refresh()
    }

    /// Shows what has been heard of the open book so far: its words, each at its own moment.
    func show(_ heard: HeardWords, of book: Book, working chapter: Int? = nil, held: String? = nil, resting: String? = nil) async {
        guard open == book.id, made else { return }
        let words = heard.words, chapters = book.chapters.map { (title: $0.title, start: $0.start) }
        let (text, map) = await Task.detached { (BookText(heard: words, chapters: chapters), TextMap(exact: words)) }.value
        guard open == book.id, made else { return }
        self.text = words.isEmpty ? nil : text
        self.map = words.isEmpty ? nil : map
        textStamp += 1
        done = heard.done
        working = chapter
        self.held = held
        self.resting = resting
    }

    /// Says which chapters of the open book could not be heard, so the page says so and does not wait for them.
    func say(failed chapters: Set<Int>, for book: UUID) {
        guard open == book, made else { return }
        failed = chapters
    }

    /// Says why the making of the open book's words is waiting, or resting, without anything new having been heard.
    func say(held: String?, resting: String?, for book: UUID) {
        guard open == book, made else { return }
        self.held = held
        self.resting = resting
    }

    // MARK: - Lining up

    /// Why lining up should wait. The words a listener is looking at are worth some battery; a whole book at 5% is not.
    /// The phone is asked each time whether it is on its charger, so a later unplugging is noticed.
    /// `listening` is false for what is made of words already here, which a phone that cannot turn speech into words can do too.
    func waiting(for book: Book, listening: Bool = true) -> String? {
        if listening, !canListen { return "Waiting for the phone to be ready" }
        if !model.library.hasAudio(book) { return "Waiting for the book" }
        let device = UIDevice.current
        if device.batteryState == .unplugged, device.batteryLevel >= 0, device.batteryLevel < 0.2 { return "Waiting for more battery" }
        if ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue { return "Waiting for the phone to cool" }
        return nil
    }

    private func lineUp() {
        guard !made, lining == nil, let id = open, let text else { return }
        turn += 1
        let mine = turn
        lining = Task {
            while !Task.isCancelled, open == id, let book = model.player.book, book.id == id,
                  let next = ReadAlongOrder.next(chapters: book.chapters.count, done: done.union(failed), playing: model.player.chapter) {
                if let why = waiting(for: book) {
                    held = why
                    try? await Task.sleep(for: .seconds(5))
                    continue
                }
                held = nil
                working = next
                await lineUp(chapter: next, of: book, text: text, turn: mine)
                if turn == mine { working = nil }
            }
            if turn == mine {
                lining = nil
                held = nil
            }
        }
    }

    private func lineUp(chapter: Int, of book: Book, text: BookText, turn mine: Int) async {
        // True while this is still the book, the text and the turn the work was begun for.
        let wanted = { [unowned self] in self.open == book.id && self.turn == mine && !Task.isCancelled }
        let start = book.chapters[chapter].start, end = max(start, chapter + 1 < book.chapters.count ? book.chapters[chapter + 1].start : book.duration)
        let began = Date.now, kept = map ?? TextMap()
        // Only the text between what the chapters on either side were found to read is searched.
        let low = kept.anchors.last { $0.time < start }?.word ?? 0, high = kept.anchors.first { $0.time > end }?.word ?? text.words.count
        let within = low < high ? low..<high : 0..<text.words.count
        do {
            // The piece being listened to comes first, so its words are on the page in seconds.
            var pieces = ReadAlongOrder.pieces(of: start...end)
            if let playing = pieces.firstIndex(where: { $0.contains(model.player.place) }) { pieces = Array(pieces[playing...] + pieces[..<playing]) }
            var heard: [TimedWord] = [], made = TextMap(), slowest = 0.0
            for piece in pieces {
                let from = Date.now
                if let had = begun[chapter]?[piece] {
                    heard += had
                } else {
                    let new = try await words(in: book, piece)
                    // What was heard belongs to the audio, whatever text it is lined up with.
                    if open == book.id { begun[chapter, default: [:]][piece] = new }
                    heard += new
                }
                slowest = max(slowest, Date.now.timeIntervalSince(from))
                try Task.checkCancellation()
                let all = heard.sorted { $0.start < $1.start }
                made = await Task.detached { TextMap.make(heard: all, text: text, within: within) }.value
                guard wanted() else { return }
                map = kept.merged(with: made)
            }
            guard wanted() else { return }
            try await store.keep(made, chapter: chapter, of: book.id)
            guard wanted() else { return }
            map = await store.map(book.id)
            done.insert(chapter)
            begun[chapter] = nil
            await model.log.write("lined up", ["chapter": String(chapter), "seconds": String(Int(end - start)), "took": String(format: "%.1f", Date.now.timeIntervalSince(began)), "coverage": String(format: "%.2f", made.coverage), "anchors": String(made.anchors.count), "pieces": String(pieces.count), "slowest piece": String(format: "%.1f", slowest)])
        } catch is CancellationError {
            if open == book.id, turn == mine { map = kept }
        } catch {
            guard wanted() else { return }
            map = kept
            failed.insert(chapter)
            await model.log.write("lining up failed", ["chapter": String(chapter), "why": "\(error)"])
        }
    }

    /// The words spoken in a stretch of the book, timed from the start of the book.
    func words(in book: Book, _ range: ClosedRange<Double>) async throws -> [TimedWord] {
        if let standIn { return standIn.filter { range.contains($0.start) } }
        // Fetches what the phone needs to turn speech into words, the first time.
        _ = try await transcriber.prepare()
        var found: [TimedWord] = []
        for stretch in book.stretches(of: range) {
            let url = model.library.folder(for: book.id).appending(path: book.files[stretch.file].name), offset = book.offset(ofFile: stretch.file)
            let log = model.log, at = String(Int(stretch.from + offset)), length = stretch.to - stretch.from
            let wait = ReadAlongOrder.patience(piece: length, pace: pace), from = Date.now
            let words = try await transcriber.words(in: url, from: stretch.from, to: stretch.to, giveUpAfter: wait) {
                Task { await log.write("listening stalled", ["at": at, "after": String(Int(wait))]) }
            }
            let took = Date.now.timeIntervalSince(from)
            if length >= 60, took > 0.2 {
                pace = length / took
                UserDefaults.standard.set(pace, forKey: "readAlong.pace")
            }
            found += words.map { TimedWord(text: $0.text, start: $0.start + offset, end: $0.end + offset, confidence: $0.confidence) }
        }
        return found
    }
}
