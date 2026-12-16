import GleemanKit
import SwiftUI

/// Words for a book, written down from its audio on this iPhone. A stretch of at most five minutes at a time: first what the listener
/// marked, then what was listened to, then the rest from where the book is up to. What is heard is kept beside the book,
/// so the making carries on where it stopped when the book is next opened. For a book with no EPUB the words are its text;
/// for one with an EPUB they are kept beside it, for what needs their times.
@MainActor @Observable final class WordsFromAudio {
    static let shared = WordsFromAudio()

    /// The book whose words are being made now, and the chapter in hand.
    private(set) var working: UUID?
    private(set) var chapter: Int?
    /// How many seconds of a book this iPhone hears in a second, measured the last time it listened. Nil until it has.
    private(set) var pace: Double? = UserDefaults.standard.object(forKey: paceKey) as? Double
    /// Goes up when what is kept beside a book changes, so a card showing it looks again.
    private(set) var changes = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Whether the open book's own making has been started, and is still going or waiting.
    var isMaking: Bool { task != nil }
    /// The stretches of a book that could not be heard this time, so they are not tried again until the listener asks.
    @ObservationIgnored private var failed: [UUID: [ClosedRange<Double>]] = [:]
    /// What is kept beside each book, read from its file once and held here, so the file is not read again for every piece and every look at the card.
    @ObservationIgnored private var held: [UUID: HeardWords] = [:]
    /// Books whose file was looked for and is not there.
    @ObservationIgnored private var absent: Set<UUID> = []

    private static let paceKey = "wordsFromAudio.pace"

    /// Adds the card for making the words, and starts again where a book left off when it is opened.
    static func install(into extensions: AppExtensions) {
        extensions.textCards.append { model, book in
            guard !book.files.isEmpty else { return nil }
            return AnyView(WordsFromAudioCard(model: model, book: book, words: shared))
        }
        extensions.onOpen.append { model, book in shared.opened(model, book) }
    }

    private func file(_ model: Model, _ book: UUID) -> URL { model.library.folder(for: book).appending(path: HeardWords.fileName) }

    /// What has been heard of a book so far. Nil for one that was never started.
    func kept(_ model: Model, _ book: Book) -> HeardWords? { words(model, book.id) }

    private func words(_ model: Model, _ book: UUID) -> HeardWords? {
        if let known = held[book] { return known }
        if absent.contains(book) { return nil }
        guard let read = HeardWords.read(file(model, book)) else {
            absent.insert(book)
            return nil
        }
        held[book] = read
        return read
    }

    /// Keeps what was heard: here at once, and in the book's folder off the main thread.
    private func keep(_ words: HeardWords, _ model: Model, _ book: UUID) async throws {
        held[book] = words
        absent.remove(book)
        changes += 1
        let url = file(model, book)
        try await Task.detached { try words.write(to: url) }.value
    }

    /// How many stretches of a book could not be heard this time.
    func failures(_ book: Book) -> Int { failed[book.id]?.count ?? 0 }

    /// How many seconds of a book are made.
    func seconds(_ model: Model, _ book: Book) -> Double {
        guard let kept = words(model, book.id) else { return 0 }
        return kept.made(chapters: book.chapters, duration: book.duration).reduce(0) { $0 + $1.upperBound - $1.lowerBound }
    }

    func minutesLeft(_ book: Book, made: Double) -> Int? {
        guard let pace, pace > 0 else { return nil }
        return max(1, Int((max(0, book.duration - made) / pace / 60).rounded(.up)))
    }

    private static func chapter(at time: Double, in book: Book) -> Int? {
        book.chapters.lastIndex { $0.start <= time + 0.001 }
    }

    // MARK: - What the listener asks for

    /// Starts making a book's words. `charging` is only logged: the battery rule asks the phone on every pass, so unplugging later is noticed.
    /// Words already made are kept, and carried on from.
    func start(_ model: Model, _ book: Book, charging: Bool) async {
        do {
            if words(model, book.id) == nil { try await keep(HeardWords(), model, book.id) }
            // A book with no text has these words for its text. One with an EPUB keeps its own.
            if book.text == nil { try await model.readAlong.useHeard(for: book) }
            await model.log.write("words from audio", ["chapters": String(book.chapters.count), "hours": String(format: "%.1f", book.duration / 3600), "charging": String(charging)])
        } catch {
            await model.log.write("words from audio failed", ["why": "\(error)"])
            return
        }
        set(model, book.id) { $0.paused = false }
        changes += 1
        if model.player.book?.id == book.id { run(model, book.id) }
    }

    /// Keeps words made on the Mac as the book's words, stopping any making here. False when they could not be kept.
    func take(_ mac: MacWords, from name: String, model: Model, book: Book) async -> Bool {
        // Making here stops, and is waited for, so no piece of its own lands on the Mac's words.
        if model.player.book?.id == book.id, let old = task {
            old.cancel()
            task = nil
            working = nil
            chapter = nil
            await old.value
        }
        var heard = HeardWords(mac: mac, chapters: book.chapters.count)
        heard.from = name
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
        Task { await StoryService.shared.rebuild(model, book) }
        return true
    }

    /// Stops after the piece in hand.
    func pause(_ model: Model, _ book: Book) {
        set(model, book.id) { $0.paused = true }
        model.readAlong.say(held: nil, resting: "Paused. Carry on from the book\u{2019}s text in the library.", for: book.id)
    }

    func carryOn(_ model: Model, _ book: Book) {
        set(model, book.id) { $0.paused = false }
        failed[book.id] = nil
        model.readAlong.say(failed: [], for: book.id)
        model.readAlong.say(held: nil, resting: nil, for: book.id)
        if model.player.book?.id == book.id { run(model, book.id) }
    }

    private func set(_ model: Model, _ book: UUID, _ change: (inout HeardWords) -> Void) {
        guard var kept = words(model, book) else { return }
        change(&kept)
        held[book] = kept
        changes += 1
        let url = file(model, book)
        Task.detached { [kept] in try? kept.write(to: url) }
    }

    // MARK: - The work

    private func opened(_ model: Model, _ book: Book?) {
        task?.cancel()
        task = nil
        working = nil
        chapter = nil
        failed = [:]
        held = [:]
        absent = []
        guard let book, !book.files.isEmpty, words(model, book.id) != nil else { return }
        run(model, book.id)
    }

    private func run(_ model: Model, _ id: UUID) {
        guard task == nil else { return }
        task = Task {
            // The charger's worker may still be winding down after a book was opened: it finishes first, so two never listen at once.
            await WordsOnCharger.shared.settled()
            guard !Task.isCancelled else { return }
            await make(model, id)
            guard !Task.isCancelled else { return }
            task = nil
            working = nil
            chapter = nil
        }
    }

    /// Makes the words of a book that is not open, until they are done or `stop` says so. For the charger: the open book's own making is `run`.
    /// Returns the seconds made and why it ended.
    func makeAway(_ model: Model, _ book: Book, stop: @escaping @MainActor () -> Bool) async -> (seconds: Double, why: String) {
        let before = seconds(model, book)
        await make(model, book.id, stop: stop)
        // Only if this book's mark is still there: opening a book may have taken over.
        if working == book.id { working = nil; chapter = nil }
        let why = Task.isCancelled || stop() ? "stopped" : (words(model, book.id)?.paused == true ? "paused" : "done or waiting")
        let after = (await model.library.book(book.id)).map { seconds(model, $0) } ?? before
        return (max(0, after - before), why)
    }

    /// With `stop` nil the book must be the open one, as when the listener is in it. With `stop` given the book need not be open, and the making ends when it says so.
    private func make(_ model: Model, _ id: UUID, stop: (@MainActor () -> Bool)? = nil) async {
        let reading: ReadAlong = model.readAlong
        while !Task.isCancelled, stop.map({ !$0() }) ?? (model.player.book?.id == id), let book = await model.library.book(id), !book.files.isEmpty, let kept = words(model, id) {
            if kept.paused {
                reading.say(held: nil, resting: "Paused. Carry on from the book\u{2019}s text in the library.", for: id)
                return
            }
            let place = stop == nil ? model.player.place : await model.places.place(for: id).seconds
            let marks = ((try? await model.marks.marks(for: id)) ?? []).map { $0.start...max($0.start, $0.end) }
            let listened = Listened.read(model.library.folder(for: id).appending(path: Listened.fileName)) ?? Listened()
            let made = kept.made(chapters: book.chapters, duration: book.duration) + (failed[id] ?? [])
            guard let next = WordsOrder.next(duration: book.duration, chapters: book.chapters, made: made, marks: marks, listened: listened, place: place) else { return }
            if let why = reading.waiting(for: book) {
                reading.say(held: why, resting: nil, for: id)
                try? await Task.sleep(for: .seconds(5))
                continue
            }
            working = id
            chapter = Self.chapter(at: next.lowerBound, in: book)
            reading.say(held: nil, resting: nil, for: id)
            let finished = await hear(next, of: book, model)
            guard !Task.isCancelled else { return }
            guard finished != nil else { return }
            if finished == false {
                failed[id, default: []].append(next)
                reading.say(failed: Set(failed[id, default: []].compactMap { Self.chapter(at: $0.lowerBound, in: book) }), for: id)
                changes += 1
            }
        }
    }

    /// Hears one stretch. True when it was heard, false when it could not be, nil when it was left part way.
    private func hear(_ stretch: ClosedRange<Double>, of book: Book, _ model: Model) async -> Bool? {
        let began = Date.now, viaText = book.text?.made == true
        do {
            let words = try await model.readAlong.words(in: book, stretch)
            try Task.checkCancellation()
            let took = Date.now.timeIntervalSince(began)
            if took > 0.5 {
                pace = (stretch.upperBound - stretch.lowerBound) / took
                UserDefaults.standard.set(pace, forKey: Self.paceKey)
            }
            // Read again: the listener may have taken the words away, or chosen another text, while this was heard.
            guard let fresh = await model.library.book(book.id), !fresh.files.isEmpty, !viaText || fresh.text?.made == true, var kept = self.words(model, book.id) else { return nil }
            try Task.checkCancellation()
            kept.add(words, from: stretch.lowerBound, to: stretch.upperBound)
            kept.close(chapters: book.chapters, duration: book.duration)
            try await keep(kept, model, book.id)
            try Task.checkCancellation()
            await model.readAlong.show(kept, of: book, working: kept.paused ? nil : chapter, resting: kept.paused ? "Paused. Carry on from the book\u{2019}s text in the library." : nil)
            await model.log.write("words made", ["from": String(Int(stretch.lowerBound)), "seconds": String(Int(stretch.upperBound - stretch.lowerBound)), "took": String(format: "%.1f", Date.now.timeIntervalSince(began))])
            // Not waited for: the story is made beside the words, and the next piece need not wait for it.
            Task { await StoryService.shared.rebuild(model, book) }
            return true
        } catch is CancellationError {
            return nil
        } catch {
            await model.log.write("words from audio failed", ["from": String(Int(stretch.lowerBound)), "why": "\(error)"])
            return false
        }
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
        // Words fetched from a Mac are told of by the card that fetched them.
        if kept?.from != nil, whole {
            EmptyView()
        } else {
            VStack(spacing: 0) {
                TextCard {
                    Text("Make the words from the audio").font(.system(size: 17, weight: .semibold))
                    if kept != nil {
                        if whole {
                            TextCard.note("The whole book is done.")
                        } else {
                            TextCard.note(cost(made: made))
                            ProgressView(value: made, total: max(1, book.duration)).tint(.primary).padding(.vertical, 6)
                            TextCard.note(progress(kept, made: made))
                        }
                    } else if !model.readAlong.canListen {
                        TextCard.note("This iPhone cannot turn speech into words, so the words cannot be made here.")
                    } else {
                        TextCard.note("Gleeman listens to the audiobook and writes its words down, on this iPhone. " + cost(made: 0))
                    }
                }
                if let kept {
                    if !whole {
                        if kept.paused || (words.failures(book) > 0 && words.working != book.id) {
                            TextCard.button(kept.paused ? "Carry on" : "Try again") { words.carryOn(model, book) }.padding(.top, 14)
                        } else {
                            TextCard.button("Pause") { words.pause(model, book) }.padding(.top, 14)
                        }
                    }
                } else if model.readAlong.canListen {
                    TextCard.button("Make the words", filled: true) { Task { await words.start(model, book, charging: UIDevice.current.batteryState != .unplugged) } }.padding(.top, 14)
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
        if kept?.paused == true { return "\(place) · Paused. Read-along works in what is done." }
        let missed = words.failures(book)
        if missed > 0, words.working != book.id { return "\(missed) \(missed == 1 ? "part" : "parts") could not be heard. Read-along works in what is done." }
        if !open { return "\(place) · Gleeman carries on while this book is open." }
        return "\(place) · Read-along already works in what is done."
    }
}
