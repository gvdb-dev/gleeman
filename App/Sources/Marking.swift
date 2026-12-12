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

    init(model: Model) { self.model = model }

    func mark(from source: MarkSource, pressed: Date) async {
        let player = model.player
        if player.book == nil, let latest = await model.library.latest() { await player.open(latest) }
        guard let book = player.book else {
            await model.log.write("mark with no book", ["source": source.rawValue])
            return
        }
        let place = player.place
        do {
            let made = try await model.marks.press(book: book.id, place: place, at: pressed, length: Settings.markLength)
            await model.log.write(made.isNew ? "mark" : "mark joined", ["source": source.rawValue, "place": String(format: "%.1f", place)])
            await model.log.write("mark saved", ["source": source.rawValue, "ms": String(Int(Date.now.timeIntervalSince(pressed) * 1000))])
            Confirmation.give(playing: player.isPlaying)
            model.justMarked = .now
            await model.refreshMarks()
            await model.activity.show(why: "mark", marked: true)
            Task { [model] in
                try? await Task.sleep(for: .seconds(2))
                await model.activity.show(why: "mark shown")
            }
            findWords(for: made.mark, in: book)
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            await model.log.write("mark failed", ["source": source.rawValue, "why": "\(error)"])
        }
    }

    /// Marks left without words, by a crash or a phone that was busy, are tried again.
    func findMissingWords() async {
        let support = await transcriber.support()
        model.canTranscribe = support["available"] == "yes"
        await model.log.write("transcriber", support)
        for mark in await model.marks.wordless(since: .now.addingTimeInterval(-7 * 86400)) {
            guard let book = await model.library.book(mark.book) else { continue }
            findWords(for: mark, in: book)
            await finding[mark.id]?.value
        }
    }

    private func findWords(for mark: Mark, in book: Book) {
        // A linked book whose copy has been freed waits until it is on this phone again.
        guard !book.files.isEmpty, model.library.hasAudio(book) else { return }
        // In a book of several files the words are looked for in the file the mark was pressed in.
        let index = book.locate(max(0, mark.pressed - 0.001)).file, offset = book.offset(ofFile: index)
        let url = model.library.folder(for: book.id).appending(path: book.files[index].name)
        let pressed = mark.pressed - offset, end = min(mark.end - offset, book.files[index].duration)
        finding[mark.id]?.cancel()
        finding[mark.id] = Task { [model, transcriber] in
            let began = Date.now
            do {
                _ = try await transcriber.prepare()
                let length = max(30, mark.end - mark.start)
                let words = try await transcriber.words(in: url, from: max(0, pressed - length - 15), to: end)
                guard !Task.isCancelled, !words.isEmpty else { return }
                let start = markStart(pressed: pressed, words: words, length: length)
                let line = text(of: words, from: start, to: end)
                try await model.marks.update(mark.id, in: book.id) { kept in
                    guard kept.textFrom != .edited else { return }
                    kept.start = start + offset
                    kept.text = line
                    kept.textFrom = .phone
                }
                await model.log.write("mark words", ["words": String(words.count), "took": String(format: "%.1f", Date.now.timeIntervalSince(began))])
                await model.refreshMarks()
            } catch {
                await model.log.write("mark words failed", ["why": "\(error)"])
            }
        }
    }
}
