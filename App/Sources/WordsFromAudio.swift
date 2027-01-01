import GleemanKit
import SwiftUI

/// Words for a book, written down from its audio on this iPhone. A stretch of at most five minutes at a time: first what the listener
/// marked, then what was listened to, then the rest from where the book is up to. Off the charger only the first two are made,
/// unless the listener pressed "Make the words": the rest waits for the charger. What is heard is kept beside the book,
/// so the making carries on where it stopped when the book is next opened. For a book with no EPUB the words are its text;
/// for one with an EPUB they are kept beside it, for what needs their times. The files are read, and the words worked on,
/// off the main thread.
@MainActor @Observable final class WordsFromAudio {
    static let shared = WordsFromAudio()

    /// The book whose words are being made now, and the chapter in hand.
    private(set) var working: UUID?
    private(set) var chapter: Int?
    /// How many seconds of a book this iPhone hears in a second, measured the last time it listened. Nil until it has.
    private(set) var pace: Double? = UserDefaults.standard.object(forKey: paceKey) as? Double
    /// Goes up when what is kept beside a book changes, so a card showing it looks again.
    private(set) var changes = 0
    /// Where the open book's own making is: waiting for the charger's run to end, making, or resting until the charger
    /// (what was heard is made, and the rest waits for it). Nil when it is not going.
    private(set) var phase: Phase?
    enum Phase { case waiting, making, resting }
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Counts the books opened, so the reading begun for one that is no longer open is let go.
    @ObservationIgnored private var opens = 0
    /// The stretches of a book that could not be heard this time, so they are not tried again until the listener asks.
    @ObservationIgnored private var failed: [UUID: [ClosedRange<Double>]] = [:]
    /// What is kept beside each book, read from its file once and held here, so the file is not read again for every piece and every look at the card.
    @ObservationIgnored private var held: [UUID: HeardWords] = [:]
    /// Books whose file was looked for and is not there.
    @ObservationIgnored private var absent: Set<UUID> = []
    /// The files being read now, off the main thread.
    @ObservationIgnored private var reading: [UUID: Task<HeardWords?, Never>] = [:]
    /// How many seconds of each book are made, measured off the main thread, and which change of its words that was for.
    @ObservationIgnored private var measured: [UUID: (seconds: Double, version: Int)] = [:]
    @ObservationIgnored private var versions: [UUID: Int] = [:]
    @ObservationIgnored private var measuring: Set<UUID> = []
    /// Books whose words held here are newer than their file, when each was last written, the writes in hand (one after
    /// another for a book, so an older one never lands last), and the write waiting for the 2 minutes to be up. See `WordsSaving`.
    @ObservationIgnored private var dirty: Set<UUID> = []
    @ObservationIgnored private var lastWrite: [UUID: Date] = [:]
    @ObservationIgnored private var writes: [UUID: Task<Void, Error>] = [:]
    @ObservationIgnored private var waitingWrite: [UUID: Task<Void, Never>] = [:]

    private static let paceKey = "wordsFromAudio.pace"
    static let restWaits = "Text up to what you\u{2019}ve heard. The rest comes while this iPhone charges."
    static let restPaused = "Text up to what you\u{2019}ve heard. The rest of the book is paused."

    /// Whether the phone is on its charger now. Asked on every pass, so unplugging is noticed.
    static var charging: Bool {
        let state = UIDevice.current.batteryState
        return state == .charging || state == .full
    }

    /// Adds the card for making the words, and starts again where a book left off when it is opened.
    static func install(into extensions: AppExtensions) {
        extensions.textCards.append { model, book in
            guard !book.files.isEmpty else { return nil }
            return AnyView(WordsFromAudioCard(model: model, book: book, words: shared))
        }
        extensions.onOpen.append { model, book in
            shared.opened(model, book)
            if let book { StoryService.shared.opened(model, book) }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { _ in HeardWords.forget() }
    }

    private func file(_ model: Model, _ book: UUID) -> URL { model.library.folder(for: book).appending(path: HeardWords.fileName) }

    // MARK: - What is kept

    /// What has been heard of a book so far, as far as it has been read. Nil for one that was never started, and until its
    /// file has been read: that is begun here, off the main thread, and `changes` goes up when it is in.
    func kept(_ model: Model, _ book: Book) -> HeardWords? {
        if let known = held[book.id] { return known }
        if !absent.contains(book.id), reading[book.id] == nil { Task { _ = await load(model, book.id) } }
        return nil
    }

    /// Whether the book's file has been read, so `kept` is the answer and not only "not yet".
    func known(_ book: Book) -> Bool { held[book.id] != nil || absent.contains(book.id) }

    /// What has been heard of a book, read from its file off the main thread the first time.
    func load(_ model: Model, _ id: UUID) async -> HeardWords? {
        if let known = held[id] { return known }
        if absent.contains(id) { return nil }
        let read: Task<HeardWords?, Never>
        if let running = reading[id] {
            read = running
        } else {
            // After any write in hand, so the file read is the newest.
            let library = model.library, pending = writes[id]
            read = Task.detached {
                _ = try? await pending?.value
                return await library.heardWords(id)
            }
            reading[id] = read
        }
        let found = await read.value
        // Only if nothing was kept, or let go of, while it was read.
        if reading[id] == read {
            reading[id] = nil
            if held[id] == nil, !absent.contains(id) {
                if let found { remember(found, id) } else { absent.insert(id) }
                changes += 1
            }
        }
        return held[id] ?? found
    }

    private func remember(_ words: HeardWords, _ id: UUID, seconds: Double? = nil) {
        held[id] = words
        absent.remove(id)
        versions[id, default: 0] += 1
        if let seconds { measured[id] = (seconds, versions[id, default: 0]) }
    }

    /// Lets go of what is held of a book that is not open, once the charger is done with it. What is not yet written is written first.
    private func forget(_ model: Model, _ id: UUID) {
        writeNow(model, id)
        held[id] = nil
        absent.remove(id)
        reading[id] = nil
        measured[id] = nil
        versions[id] = nil
    }

    /// Keeps what was heard: here at once, and in the book's folder off the main thread. `soon` is a piece made while the
    /// making goes on: it is written with the others now and then, not on its own.
    private func keep(_ words: HeardWords, _ model: Model, _ book: UUID, seconds: Double? = nil, soon: Bool = false) async throws {
        remember(words, book, seconds: seconds)
        changes += 1
        dirty.insert(book)
        let wait = WordsSaving.wait(lastWrite: lastWrite[book], now: .now, force: !soon, words: words.words.count)
        if wait <= 0 {
            try await writeNow(model, book)?.value
        } else if waitingWrite[book] == nil {
            waitingWrite[book] = Task {
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                waitingWrite[book] = nil
                writeNow(model, book)
            }
        }
    }

    /// Writes a book's words, as held now, if they are newer than its file. The write is begun here and done off the main thread,
    /// after the one before it. Nil when there was nothing to write.
    @discardableResult private func writeNow(_ model: Model, _ id: UUID) -> Task<Void, Error>? {
        guard dirty.contains(id), let words = held[id] else { return nil }
        dirty.remove(id)
        lastWrite[id] = .now
        waitingWrite[id]?.cancel()
        waitingWrite[id] = nil
        let url = file(model, id), before = writes[id]
        let write = Task.detached {
            _ = try? await before?.value
            try words.write(to: url)
        }
        writes[id] = write
        Task {
            do { try await write.value } catch {
                // Still to be written, with the next words or when the app is left.
                if held[id] != nil { dirty.insert(id) }
                await model.log.write("words not saved", ["why": "\(error)"])
            }
        }
        return write
    }

    /// Writes what is not yet written of a book, and waits for every write of it in hand. For a reader of its file.
    func flush(_ model: Model, _ id: UUID) async {
        writeNow(model, id)
        _ = try? await writes[id]?.value
    }

    /// Lets go of a book's words once its file has them, as the file is about to be another's: books joined, or taken apart.
    func letGo(_ model: Model, _ id: UUID) async {
        await flush(model, id)
        forget(model, id)
    }

    /// Writes every book's words not yet written: when the book is paused, or the app goes to the background.
    func flushAll(_ model: Model) async {
        for id in dirty { writeNow(model, id) }
        for write in writes.values { _ = try? await write.value }
    }

    /// The words held for a book, newest first, for a reader that need not read the file. Nil when they are not held.
    func held(_ id: UUID) -> HeardWords? { held[id] }

    /// Whether a book's words are held or being read, so its chapters must not change now.
    func holds(_ id: UUID) -> Bool { held[id] != nil || reading[id] != nil }

    /// How many stretches of a book could not be heard this time.
    func failures(_ book: Book) -> Int { failed[book.id]?.count ?? 0 }

    /// How many seconds of a book are made, as last measured. A change since is measured off the main thread, and `changes`
    /// goes up when it is in.
    func seconds(_ model: Model, _ book: Book) -> Double {
        guard let kept = kept(model, book) else { return 0 }
        let version = versions[book.id, default: 0], last = measured[book.id]
        if last?.version != version, !measuring.contains(book.id) {
            measuring.insert(book.id)
            Task {
                let seconds = await Self.made(kept, of: book)
                measuring.remove(book.id)
                // Only for what is still held: a newer change is measured at the next look.
                guard held[book.id] != nil else { return }
                measured[book.id] = (seconds, version)
                changes += 1
            }
        }
        return last?.seconds ?? 0
    }

    /// How many seconds of a book are made, now, worked out off the main thread.
    func measure(_ model: Model, _ book: Book) async -> Double {
        guard let kept = await load(model, book.id) else { return 0 }
        return await Self.made(kept, of: book)
    }

    @concurrent private nonisolated static func made(_ kept: HeardWords, of book: Book) async -> Double {
        kept.made(chapters: book.chapters, duration: book.duration).reduce(0) { $0 + $1.upperBound - $1.lowerBound }
    }

    func minutesLeft(_ book: Book, made: Double) -> Int? {
        guard let pace, pace > 0 else { return nil }
        return max(1, Int((max(0, book.duration - made) / pace / 60).rounded(.up)))
    }

    private static func chapter(at time: Double, in book: Book) -> Int? {
        book.chapters.lastIndex { $0.start <= time + 0.001 }
    }

    /// Whether the open book's own making is going on now for this book, and not only resting until the charger.
    func making(_ model: Model, _ id: UUID) -> Bool {
        task != nil && model.player.book?.id == id && phase != .resting
    }

    /// The charger takes the open book's making, waiting for it, so it begins at once.
    func handOver(_ model: Model, _ id: UUID) {
        guard model.player.book?.id == id, phase == .waiting else { return }
        run(model, id, afterCharger: false)
    }

    // MARK: - What the listener asks for

    /// Starts making a book's words. `charging` is only logged: the battery rule asks the phone on every pass, so unplugging
    /// later is noticed. `asked` is the listener pressing "Make the words", which makes the whole book, off the charger too.
    /// `byCharger` is the charger handing the open book its own making, which then begins at once, not after the charger's run.
    /// Words already made are kept, and carried on from.
    func start(_ model: Model, _ book: Book, charging: Bool, asked: Bool = false, byCharger: Bool = false) async {
        do {
            if await load(model, book.id) == nil {
                var fresh = HeardWords()
                fresh.goes(by: book.chapters)
                if asked { fresh.asked = true }
                try await keep(fresh, model, book.id)
            }
            // A book with no text has these words for its text. One with an EPUB keeps its own.
            if book.text == nil { try await model.readAlong.useHeard(for: book) }
            await model.log.write("words from audio", ["chapters": String(book.chapters.count), "hours": String(format: "%.1f", book.duration / 3600),
                                                       "charging": String(charging), "asked": String(asked), "by charger": String(byCharger)])
        } catch {
            await model.log.write("words from audio failed", ["why": "\(error)"])
            return
        }
        set(model, book.id) {
            $0.paused = false
            if asked { $0.asked = true }
        }
        changes += 1
        if model.player.book?.id == book.id {
            // A run resting until the charger looks again at once.
            if phase == .resting { stopRun() }
            run(model, book.id, afterCharger: !byCharger)
            // Asked by the listener while the charger is on another book: it gives way at its next piece.
            if asked, !byCharger { WordsOnCharger.shared.listenerAsked() }
        }
    }

    /// Keeps words made on the Mac as the book's words, stopping any making here. False when they could not be kept.
    func take(_ mac: MacWords, from name: String, model: Model, book: Book) async -> Bool {
        // Making here stops, and is waited for, so no piece of its own lands on the Mac's words.
        if model.player.book?.id == book.id, let old = task {
            old.cancel()
            task = nil
            phase = nil
            working = nil
            chapter = nil
            await old.value
        }
        var heard = HeardWords(mac: mac, chapters: book.chapters.count)
        heard.from = name
        heard.goes(by: book.chapters)
        do {
            try await keep(heard, model, book.id)
            try await model.readAlong.useHeard(for: book)
            await model.readAlong.show(heard, of: book)
        } catch {
            await model.log.write("mac words failed", ["why": "\(error)"])
            return false
        }
        failed[book.id] = nil
        changes += 1
        StoryService.shared.ask(model, book, .ended)
        return true
    }

    /// Stops the making ahead after the piece in hand. What is listened to is still made as it plays.
    func pause(_ model: Model, _ book: Book) {
        set(model, book.id) { $0.paused = true }
    }

    /// The open book's words were opened: a run resting, or ended, looks again at once, so the piece at the place comes now.
    func wordsOpened(_ model: Model) {
        guard let book = model.player.book, !book.files.isEmpty else { return }
        if task != nil {
            guard phase == .resting else { return }
            stopRun()
        }
        run(model, book.id)
    }

    func carryOn(_ model: Model, _ book: Book) {
        set(model, book.id) { $0.paused = false }
        failed[book.id] = nil
        model.readAlong.say(failed: [], for: book.id)
        model.readAlong.say(held: nil, resting: nil, for: book.id)
        if model.player.book?.id == book.id {
            // A run resting until the charger looks again at once, now that what failed may be tried again.
            if phase == .resting { stopRun() }
            run(model, book.id)
            WordsOnCharger.shared.listenerAsked()
        }
    }

    private func set(_ model: Model, _ book: UUID, _ change: (inout HeardWords) -> Void) {
        guard var kept = held[book] else { return }
        change(&kept)
        held[book] = kept
        changes += 1
        // A pause or an ask is written at once, with any words not yet written.
        dirty.insert(book)
        writeNow(model, book)
    }

    // MARK: - The work

    private func stopRun() {
        task?.cancel()
        task = nil
        phase = nil
        working = nil
        chapter = nil
    }

    private func opened(_ model: Model, _ book: Book?) {
        stopRun()
        // Every book's words not yet written are written before what is held is let go of.
        for id in dirty { writeNow(model, id) }
        failed = [:]
        held = [:]
        absent = []
        reading = [:]
        measured = [:]
        versions = [:]
        opens += 1
        let mine = opens
        guard let book, !book.files.isEmpty else { return }
        // Read off the main thread, and only then begun, if the book is still the open one.
        Task { await begin(model, book, mine) }
    }

    /// Begins the open book's making, as `OpenBookWords` says: carries on with words already begun, or begins them for a book
    /// in progress (what was heard, under the battery rule; the rest waits for the charger). With the transcriber not yet
    /// known, it is begun again when it is (`transcriberKnown`).
    private func begin(_ model: Model, _ book: Book, _ mine: Int) async {
        let kept = await load(model, book.id)
        guard opens == mine, model.player.book?.id == book.id, task == nil else { return }
        switch OpenBookWords.action(hasWords: kept != nil, played: book.lastPlayed != nil, finished: book.finished,
                                    transcriberKnown: model.transcriberKnown, canListen: model.readAlong.canListen) {
        case .carryOn: run(model, book.id)
        case .begin: await start(model, book, charging: Self.charging)
        case .waitForTranscriber, .nothing: break
        }
    }

    /// The open book was played. A book opened before it was ever played had nothing to begin with then: its making begins
    /// now, so what is heard turns into text (and Read along appears) without opening the book again.
    func played(_ model: Model) { transcriberKnown(model) }

    /// The phone has said whether it can turn speech into words: the open book's making, if it was waiting on that, begins.
    func transcriberKnown(_ model: Model) {
        guard let book = model.player.book, !book.files.isEmpty, task == nil else { return }
        let mine = opens
        Task {
            // The library's copy, for when it was last played.
            let fresh = await model.library.book(book.id) ?? book
            await begin(model, fresh, mine)
        }
    }

    /// The open book's own making. After the charger's run, unless the charger began it; off the charger it makes what was
    /// heard and then rests, looking again now and then for new listening, new marks, or the charger.
    private func run(_ model: Model, _ id: UUID, afterCharger: Bool = true) {
        if task != nil {
            // The charger takes over a run that is only waiting, for the charger's own run or for the charger to be plugged in:
            // it begins again at once. One already making is left to go on, and the charger waits for it.
            guard !afterCharger, phase != .making else { return }
            stopRun()
        }
        phase = afterCharger ? .waiting : .making
        task = Task {
            if afterCharger {
                // The charger's worker may still be winding down after a book was opened: it finishes first, so two never listen at once.
                await WordsOnCharger.shared.settled()
            }
            var rested = false
            while !Task.isCancelled {
                phase = .making
                let (made, ending) = await make(model, id)
                // The making ended, paused, begins its rest or was stopped: what was made is written now. Resting beside the listening it
                // makes a piece every half minute, and those are written now and then, and when the book is paused.
                if !rested || ending != .restWaits || Task.isCancelled || !model.player.isPlaying { writeNow(model, id) }
                // The making ended or paused: the story is made again with what was made. A piece made after a rest follows
                // the listening, and is left to the story's own pace.
                if made > 0, !rested, let book = await model.library.book(id) { StoryService.shared.ask(model, book, .ended) }
                guard !Task.isCancelled, ending == .restWaits else { break }
                phase = .resting
                rested = true
                model.readAlong.say(held: nil, resting: held[id]?.paused == true ? Self.restPaused : Self.restWaits, for: id)
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled else { break }
                // Never beside the charger's own making.
                await WordsOnCharger.shared.settled()
            }
            guard !Task.isCancelled else { return }
            task = nil
            phase = nil
            working = nil
            chapter = nil
        }
    }

    /// Makes the words of a book that is not open, until they are done or `stop` says so. For the charger: the open book's own making is `run`.
    /// Returns the seconds made and why it ended. What is held of the book is let go of after, unless it is open.
    func makeAway(_ model: Model, _ book: Book, stop: @escaping @MainActor () -> Bool) async -> (seconds: Double, why: String) {
        let before = await measure(model, book)
        let (_, ending) = await make(model, book.id, stop: stop)
        // Only if this book's mark is still there: opening a book may have taken over.
        if working == book.id { working = nil; chapter = nil }
        let why = Task.isCancelled || stop() ? "stopped"
            : held[book.id]?.paused == true ? "paused" : ending == .restWaits ? "the rest waits for the charger" : "done or waiting"
        var after = before
        if let fresh = await model.library.book(book.id) { after = await measure(model, fresh) }
        if model.player.book?.id != book.id { forget(model, book.id) } else { writeNow(model, book.id) }
        return (max(0, after - before), why)
    }

    /// How a making ended: nothing left that it may make, what was heard made and the rest waiting for the charger, or stopped.
    private enum Ending { case done, restWaits, stopped }

    /// With `stop` nil the book must be the open one, as when the listener is in it. With `stop` given the book need not be open, and the making ends when it says so.
    /// Returns how many pieces were made, and how it ended.
    private func make(_ model: Model, _ id: UUID, stop: (@MainActor () -> Bool)? = nil) async -> (made: Int, ending: Ending) {
        let reading: ReadAlong = model.readAlong
        var count = 0
        while !Task.isCancelled, stop.map({ !$0() }) ?? (model.player.book?.id == id) {
            guard let book = await model.library.book(id), !book.files.isEmpty, !model.notEnglish.contains(id), let kept = await load(model, id) else { return (count, .done) }
            // A pause stops the making ahead, on the charger or of the whole book. The open book's words are still made as it
            // is listened to, so read-along never waits on a pause.
            if kept.paused, stop != nil { return (count, .done) }
            let place = stop == nil ? model.player.place : await model.places.place(for: id).seconds
            let marks = ((try? await model.marks.marks(for: id)) ?? []).map { $0.start...max($0.start, $0.end) }
            let listened = Listened.read(model.library.folder(for: id).appending(path: Listened.fileName)) ?? Listened()
            // With the open book's words showing, the piece at the place is made first, ahead of what was heard.
            let found = await Self.next(kept, of: book, failed: failed[id] ?? [], marks: marks, listened: listened, place: place,
                                        charging: Self.charging && !kept.paused, reading: stop == nil && (model.player.book.map { ($0.readsAlong ?? model.captions) || Settings.showsCaptions } ?? false))
            guard !Task.isCancelled else { return (count, .stopped) }
            guard let next = found.next else { return (count, found.restWaits ? .restWaits : .done) }
            if let why = reading.waiting(for: book) {
                reading.say(held: why, resting: nil, for: id)
                try? await Task.sleep(for: .seconds(5))
                continue
            }
            working = id
            chapter = Self.chapter(at: next.lowerBound, in: book)
            reading.say(held: nil, resting: nil, for: id)
            let finished = await hear(next, of: book, model)
            guard !Task.isCancelled, let finished else { return (count, .stopped) }
            if finished {
                count += 1
            } else {
                failed[id, default: []].append(next)
                reading.say(failed: Set(failed[id, default: []].compactMap { Self.chapter(at: $0.lowerBound, in: book) }), for: id)
                changes += 1
            }
        }
        return (count, .stopped)
    }

    /// The next stretch to make, worked out off the main thread, and whether the rest of the book is only waiting for the charger.
    @concurrent private nonisolated static func next(_ kept: HeardWords, of book: Book, failed: [ClosedRange<Double>], marks: [ClosedRange<Double>],
                                                     listened: Listened, place: Double, charging: Bool, reading: Bool) async -> (next: ClosedRange<Double>?, restWaits: Bool) {
        let made = kept.made(chapters: book.chapters, duration: book.duration) + failed
        // Paused, only what is listened to is made: as off the charger, with the whole book not asked for.
        let asked = kept.asked == true && !kept.paused
        let next = WordsOrder.next(duration: book.duration, chapters: book.chapters, made: made, marks: marks, listened: listened, place: place,
                                   charging: charging, asked: asked, reading: reading)
        guard next == nil, !charging, !asked else { return (next, false) }
        let rest = WordsOrder.next(duration: book.duration, chapters: book.chapters, made: made, marks: marks, listened: listened, place: place,
                                   charging: true, asked: true)
        return (nil, rest != nil)
    }

    /// Hears one stretch. True when it was heard, false when it could not be, nil when it was left part way.
    private func hear(_ stretch: ClosedRange<Double>, of book: Book, _ model: Model) async -> Bool? {
        let began = Date.now, viaText = book.text?.made == true
        do {
            let words = try await model.readAlong.words(in: book, stretch)
            try Task.checkCancellation()
            // Speech that does not sound like English would come out as made-up English words: none are kept. Twice in a row,
            // the book is left (one piece can be music or a quotation).
            let english = Spoken.soundsEnglish(words)
            model.heard(english: english, in: book.id)
            if english == false {
                await model.log.write("not english", ["from": String(Int(stretch.lowerBound)), "left": model.notEnglish.contains(book.id) ? "yes" : "no"])
                return model.notEnglish.contains(book.id) ? nil : false
            }
            let took = Date.now.timeIntervalSince(began)
            if took > 0.5 {
                pace = (stretch.upperBound - stretch.lowerBound) / took
                UserDefaults.standard.set(pace, forKey: Self.paceKey)
            }
            // Read again: the listener may have taken the words away, or chosen another text, while this was heard.
            guard let fresh = await model.library.book(book.id), !fresh.files.isEmpty, !viaText || fresh.text?.made == true,
                  let kept = await load(model, book.id) else { return nil }
            try Task.checkCancellation()
            // Every word of the book is sorted and its chapters looked at again: off the main thread.
            var (added, seconds) = await Self.add(words, stretch, to: kept, of: fresh)
            // A pause or an ask made while that was worked out is kept.
            if let now = held[book.id] {
                added.paused = now.paused
                added.asked = now.asked
            }
            try Task.checkCancellation()
            try await keep(added, model, book.id, seconds: seconds, soon: true)
            try Task.checkCancellation()
            await model.readAlong.show(added, of: book, working: chapter)
            await model.log.write("words made", ["from": String(Int(stretch.lowerBound)), "seconds": String(Int(stretch.upperBound - stretch.lowerBound)), "took": String(format: "%.1f", Date.now.timeIntervalSince(began))])
            // Not waited for: the story is made beside the words, at its own pace while they are being made.
            StoryService.shared.ask(model, book, .piece)
            return true
        } catch is CancellationError {
            return nil
        } catch {
            await model.log.write("words from audio failed", ["from": String(Int(stretch.lowerBound)), "why": "\(error)"])
            return false
        }
    }

    @concurrent private nonisolated static func add(_ words: [TimedWord], _ stretch: ClosedRange<Double>, to kept: HeardWords, of book: Book) async -> (HeardWords, Double) {
        var added = kept
        added.add(words, from: stretch.lowerBound, to: stretch.upperBound)
        added.close(chapters: book.chapters, duration: book.duration)
        return (added, added.made(chapters: book.chapters, duration: book.duration).reduce(0) { $0 + $1.upperBound - $1.lowerBound })
    }
}

/// The card on a book's text sheet: what making the words costs, how far it has got, and a way to stop it.
private struct WordsFromAudioCard: View {
    @Bindable var model: Model
    let book: Book
    let words: WordsFromAudio

    var body: some View {
        let _ = words.changes
        let kept = words.kept(model, book)
        let made = words.seconds(model, book), whole = kept != nil && made >= book.duration - 1
        // Words fetched from a Mac are told of by the card that fetched them. Nothing shows until the book's file has been read.
        if !words.known(book) || (kept?.from != nil && whole) {
            EmptyView()
        } else {
            VStack(spacing: 0) {
                TextCard {
                    Text("Turn the audio into text").font(.system(size: 17, weight: .semibold))
                    if model.notEnglish.contains(book.id) {
                        TextCard.note("This book doesn\u{2019}t sound like English, and only English speech turns into text for now.")
                    } else if kept != nil {
                        if whole {
                            TextCard.note("The whole book is done.")
                        } else {
                            TextCard.note(cost(made: made))
                            ProgressView(value: made, total: max(1, book.duration)).tint(.primary).padding(.vertical, 6)
                            TextCard.note(progress(kept, made: made))
                        }
                    } else if !model.readAlong.canListen {
                        TextCard.note("This iPhone can\u{2019}t turn speech into text, so there is no text here.")
                    } else {
                        TextCard.note("Gleeman listens to the audiobook and writes its words down, on this iPhone. " + cost(made: 0))
                    }
                }
                if model.notEnglish.contains(book.id) {
                    TextCard.button("Try again") {
                        model.tryEnglishAgain(book.id)
                        Task { await words.start(model, book, charging: WordsFromAudio.charging, asked: true) }
                    }.padding(.top, 14)
                } else if let kept {
                    if !whole {
                        let open = model.player.book?.id == book.id
                        if kept.asked != true, !kept.paused, !WordsFromAudio.charging, !(open && words.phase == .making) {
                            // What was heard is made; the rest waits for the charger unless the listener wants it now.
                            TextCard.button("Do the rest now") { Task { await words.start(model, book, charging: false, asked: true) } }.padding(.top, 14)
                        } else if kept.paused || (words.failures(book) > 0 && words.working != book.id) {
                            TextCard.button(kept.paused ? "Carry on" : "Try again") { words.carryOn(model, book) }.padding(.top, 14)
                        } else {
                            TextCard.button("Pause") { words.pause(model, book) }.padding(.top, 14)
                        }
                    }
                } else if model.readAlong.canListen {
                    TextCard.button("Turn it into text", filled: true) { Task { await words.start(model, book, charging: WordsFromAudio.charging, asked: true) } }.padding(.top, 14)
                }
            }
        }
    }

    /// What it costs, with the time once this iPhone's own pace is known.
    private func cost(made: Double) -> String {
        let hours = book.duration / 3600, length = hours >= 1.5 ? "\(Int(hours.rounded())) hour" : "\(max(1, Int((book.duration / 60).rounded()))) minute"
        let time = words.minutesLeft(book, made: made).map { "About \($0) \($0 == 1 ? "minute" : "minutes")\(made > 0 ? " more" : "") for this \(length) book. " } ?? ""
        return time + "It uses a lot of battery, so it is best done while charging. You can keep listening."
    }

    private func progress(_ kept: HeardWords?, made: Double) -> String {
        let open = model.player.book?.id == book.id
        let percent = Int((made / max(1, book.duration) * 100).rounded(.down))
        let place = "\(percent)% of the book"
        if kept?.paused == true { return "\(place) · Paused. What you hear still turns into text." }
        let missed = words.failures(book)
        if missed > 0, words.working != book.id { return "\(missed) \(missed == 1 ? "part" : "parts") could not be heard. Read-along works in what is done." }
        // Off the charger only what was heard is made, unless the listener asked for the whole book.
        if kept?.asked != true, !WordsFromAudio.charging {
            return "\(place) · What you hear turns into text as you go; the rest while this iPhone charges."
        }
        if !open { return "\(place) · Gleeman carries on while this book is open, or while this iPhone charges." }
        return "\(place) · Read-along already works in what is done."
    }
}
