import AppIntents
import GleemanKit
import UIKit

/// Offers marking to Siri, the Action Button and Shortcuts.
struct Shortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: MarkIntent(), phrases: ["Mark this in \(.applicationName)"], shortTitle: "Mark this", systemImageName: "bookmark")
    }
}

/// Makes a mark, from wherever the press came. The mark is on disk before the listener is told.
@MainActor final class Marking {
    private unowned let model: Model
    private let transcriber = Transcriber()
    private var finding: [UUID: Task<Void, Never>] = [:]
    /// Takes "Marked" off the panel again.
    private var resetting: Task<Void, Never>?

    init(model: Model) { self.model = model }

    /// Returns false when the press made no mark because the book was paused.
    @discardableResult func mark(from source: MarkSource, pressed: Date) async -> Bool {
        let player = model.player
        guard MarkPress.allowed(inApp: source == .button, playing: player.isPlaying || model.previously.playing) else {
            await model.log.write("mark while paused", ["source": source.rawValue])
            return false
        }
        if player.book == nil, let latest = await model.library.latest(), model.library.hasAudio(latest) { await player.open(latest) }
        guard let book = player.book else {
            await model.log.write("mark with no book", ["source": source.rawValue])
            return true
        }
        // During Previously the moment being heard is marked, not the book's place.
        let replay = model.previously.playing && model.previously.book == book.id
        let place = replay ? model.previously.at : player.place, first = !Model.firstMarkShown
        player.touched()
        do {
            let made = try await model.marks.press(book: book.id, place: place, at: pressed, length: Settings.markLength)
            await model.log.write(made.isNew ? "mark" : "mark joined", ["source": source.rawValue, "place": String(format: "%.1f", place)])
            await model.log.write("mark saved", ["source": source.rawValue, "ms": String(Int(Date.now.timeIntervalSince(pressed) * 1000))])
            Confirmation.give(playing: player.isPlaying || replay)
            model.justMarked = .now
            // A press from anywhere else has only its sound, so that nothing is said over the book there.
            if source == .button { VoiceOver.say("Marked") }
            if first && made.isNew { model.firstMark = made.mark.id }
            await model.refreshMarks()
            await model.activity.show(why: "mark", marked: true)
            // The one before is let go of, or it would cut this one's two seconds short.
            resetting?.cancel()
            resetting = Task { [model] in
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                await model.activity.show(why: "mark shown")
            }
            findWords(for: made.mark, in: book)
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            if source == .button { VoiceOver.say("The mark could not be kept") }
            model.rating.notThisVisit()
            await model.log.write("mark failed", ["source": source.rawValue, "why": "\(error)"])
        }
        return true
    }

    /// Asks the phone whether it can turn speech into words, once at launch. What waits on the answer (the open book's words,
    /// the charger) is told when it is in.
    func checkTranscriber() async {
        guard !model.transcriberKnown else { return }
        let support = await transcriber.support()
        model.canTranscribe = support["available"] == "yes"
        await model.log.write("transcriber", support)
        model.transcriberChecked()
    }

    /// Marks left without words, by a crash or a phone that was busy, are tried again.
    func findMissingWords() async {
        await checkTranscriber()
        for mark in await model.marks.wordless(since: .now.addingTimeInterval(-7 * 86400)) {
            guard let book = await model.library.book(mark.book) else { continue }
            findWords(for: mark, in: book)
            await finding[mark.id]?.value
        }
    }

    /// The words spoken between two places in the book, timed from the start of the book, for a mark being trimmed.
    /// They are looked for in the file the mark was pressed in. Nil when this phone cannot write them out.
    func words(around mark: Mark, in book: Book, from: Double, to: Double) async -> [TimedWord]? {
        guard model.canTranscribe, !book.files.isEmpty, model.library.hasAudio(book) else { return nil }
        let index = book.locate(max(0, mark.pressed - 0.001)).file, offset = book.offset(ofFile: index)
        let url = model.library.folder(for: book.id).appending(path: book.files[index].name)
        let began = Date.now
        do {
            _ = try await transcriber.prepare()
            let words = try await transcriber.words(in: url, from: max(0, from - offset), to: min(to - offset, book.files[index].duration))
            await model.log.write("trim words", ["words": String(words.count), "took": String(format: "%.1f", Date.now.timeIntervalSince(began))])
            return words.map { TimedWord(text: $0.text, start: $0.start + offset, end: $0.end + offset) }
        } catch {
            await model.log.write("trim words failed", ["why": "\(error)"])
            return nil
        }
    }

    /// The words already made from a book's audio between two places, in book seconds, when the whole stretch has been made.
    /// `held` are the newest, not all in the file yet. Off the main thread: a long book's file is tens of megabytes, and reading it there froze the app for a second a mark.
    @concurrent nonisolated static func heard(in book: Book, folder: URL, held: HeardWords?, from: Double, to: Double) async -> [TimedWord]? {
        guard let kept = held ?? HeardWords.read(folder.appending(path: HeardWords.fileName)),
              kept.made(chapters: book.chapters, duration: book.duration).contains(where: { $0.lowerBound <= from + 1 && $0.upperBound >= to - 1 }) else { return nil }
        return kept.words.filter { $0.start >= from && $0.start <= to }
    }

    private func findWords(for mark: Mark, in book: Book) {
        // A linked book whose copy has been freed waits until it is on this phone again.
        guard !book.files.isEmpty, model.library.hasAudio(book), !model.notEnglish.contains(book.id), mark.stretch <= Mark.longest else { return }
        // In a book of several files the words are looked for in the file the mark was pressed in.
        let index = book.locate(max(0, mark.pressed - 0.001)).file, offset = book.offset(ofFile: index)
        let url = model.library.folder(for: book.id).appending(path: book.files[index].name)
        let pressed = mark.pressed - offset, end = min(mark.end - offset, book.files[index].duration)
        // Timed from the start of the file. Nil when there are none to be had.
        func spoken(from: Double, to: Double) async throws -> [TimedWord]? {
            // Words already made from the audio are used as they are: the mark has them at once, with no speech engine.
            if let made = await Self.heard(in: book, folder: model.library.folder(for: book.id), held: WordsFromAudio.shared.held(book.id), from: from + offset, to: to + offset) {
                return made.map { TimedWord(text: $0.text, start: $0.start - offset, end: $0.end - offset, confidence: $0.confidence) }
            }
            // A phone that has said it cannot is not asked again at every mark.
            if model.transcriberKnown, !model.canTranscribe { return nil }
            _ = try await transcriber.prepare()
            let words = try await transcriber.words(in: url, from: from, to: to)
            return await notEnglish(words, book) ? nil : words
        }
        finding[mark.id]?.cancel()
        finding[mark.id] = Task { [model] in
            let began = Date.now
            // One that was taken over by another is that one's to clear.
            defer { if !Task.isCancelled { finding[mark.id] = nil } }
            do {
                // A mark whose ends were set by hand keeps them: only its words are looked for.
                if mark.trimmed == true {
                    let from = max(0, mark.start - offset)
                    guard let words = try await spoken(from: max(0, from - 2), to: min(end + 2, book.files[index].duration)) else { return }
                    guard !Task.isCancelled, let held = WordTrim(words: words, start: from, end: end) else { return }
                    let line = held.text, start = mark.start, last = mark.end
                    try await model.marks.update(mark.id, in: book.id, byListener: false) { kept in
                        guard kept.textFrom == .none, kept.start == start, kept.end == last else { return }
                        kept.text = line
                        kept.textFrom = .phone
                    }
                    await model.refreshMarks()
                    await model.kept(in: book)
                    return
                }
                let length = mark.reach
                // Read on past the press so the mark can finish the sentence being spoken.
                let from = max(0, pressed - length - 15), to = min(end + 22, book.files[index].duration)
                guard let words = try await spoken(from: from, to: to) else { return }
                guard !Task.isCancelled, !words.isEmpty else { return }
                let start = markStart(pressed: pressed, words: words, length: length)
                let last = max(end, markEnd(pressed: end, words: words))
                let line = text(of: words, from: start, to: last)
                try await model.marks.update(mark.id, in: book.id, byListener: false) { kept in
                    guard kept.textFrom != .edited, kept.trimmed != true else { return }
                    kept.start = start + offset
                    kept.end = max(kept.end, last + offset)
                    kept.text = line
                    kept.textFrom = .phone
                }
                await model.log.write("mark words", ["words": String(words.count), "took": String(format: "%.1f", Date.now.timeIntervalSince(began))])
                await model.refreshMarks()
                // With its words the mark can go out: to Readwise and the notes folder, when they are sent by themselves.
                await model.kept(in: book)
            } catch {
                await model.log.write("mark words failed", ["why": "\(error)"])
            }
        }
    }

    /// Words heard in a stretch that does not sound like English are not given to the mark: they would be made-up English.
    /// A mark is a minute or so, so it needs more words to tell than a piece of the book, and it never decides for the
    /// whole book: the pieces of the book do that.
    private func notEnglish(_ words: [TimedWord], _ book: Book) async -> Bool {
        guard Spoken.soundsEnglish(words, atLeast: 25) == false else { return false }
        await model.log.write("not english", ["mark": "yes"])
        return true
    }
}
