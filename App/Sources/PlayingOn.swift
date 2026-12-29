import AVFoundation
import GleemanKit
import Observation

/// Plays the next book by itself when one ends, for a listener who chose that in Settings. A voice says its name first, for whoever is
/// away from the phone, and there are a few seconds to stop it. A linked book is copied before the one playing ends.
@MainActor @Observable final class PlayingOn {
    /// The seconds between two books.
    static let wait = 8.0
    /// How long before the end, in the listener's time, the next book is copied to this iPhone.
    static let ahead = 1200.0

    private(set) var count = CountToNext()
    /// The book that ended, and the one that comes after it.
    private(set) var ended: UUID?
    private(set) var next: Book?
    /// When the next book starts, while it is counted down.
    private(set) var until: Date?
    /// The next book, copied ahead: not freed again while the one before it plays.
    @ObservationIgnored private(set) var copied: UUID?

    @ObservationIgnored private unowned let model: Model
    @ObservationIgnored private var counting: Task<Void, Never>?
    @ObservationIgnored private var time: BackgroundTime?
    @ObservationIgnored private let voice = AVSpeechSynthesizer()
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(model: Model) {
        self.model = model
        // A call, or another app's sound: nothing starts by itself after it.
        observer = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor in self?.stay(why: "interrupted") }
        }
    }

    /// The book offered after this one, once it has ended.
    func next(after book: Book) -> Book? { ended == book.id ? next : nil }

    private func choose(after book: Book) -> Book? { nextToPlay(after: book, in: model.books, Settings.whenBookEnds, leaving: model.unplayable) }

    /// The sleep timer's end is the book's own: "end of chapter" in its last one, or the minutes ran out in the same moment.
    private var asleep: Bool {
        model.player.sleepLength == .chapterEnd || Date.now.timeIntervalSince(model.player.sleepStopped) < 5
    }

    /// Whether another book starts by itself after this one, which is at its end.
    func goesOn(after book: Book) -> Bool {
        if ended == book.id { return count.phase != .stayed }
        return Settings.whenBookEnds != .stop && !asleep && choose(after: book) != nil
    }

    /// The open book is near its end: the next is copied here, if it is somewhere else.
    func nearEnd(_ book: Book) {
        guard let next = choose(after: book), next.link != nil, !model.library.hasAudio(next) else { return }
        guard model.hasRoom(for: [next]) else {
            Task { await model.log.write("next book not copied", ["why": "no room"]) }
            return
        }
        copied = next.id
        model.enqueue([next.id])
    }

    /// A book has played to its end.
    func finished(_ book: Book) {
        // Said once, should the player tell of the end twice.
        guard ended != book.id || count.phase != .counting else { return }
        forget()
        guard Settings.whenBookEnds != .stop, !asleep, let next = choose(after: book) else { return }
        ended = book.id
        self.next = next
        until = .now.addingTimeInterval(Self.wait)
        count.begin()
        // Without it the app is put to sleep in the silence, and nothing would start.
        time = BackgroundTime("next book")
        model.player.announces = next
        if next.link != nil, !model.library.hasAudio(next) { model.enqueue([next.id]) }
        say("Next, \(next.title)\(next.author.isEmpty ? "" : ", by \(next.author)")")
        Task { await model.log.write("next book in a moment") }
        counting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.wait))
            // A long name is said to its end, within reason.
            for _ in 0..<40 {
                guard !Task.isCancelled, self?.voice.isSpeaking == true else { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard !Task.isCancelled, let self else { return }
            // The sleep timer ran out meanwhile: it stops this too.
            if let left = model.player.sleepLeft, left <= 0 {
                stay(why: "sleep timer")
                model.player.sleep(nil)
            } else if count.ranOut() { begin(next, byItself: true) }
        }
    }

    /// "Stay here", a pause, or the headphones taken off. The next book is still offered.
    func stay(why: String) {
        guard count.stay() else { return }
        stopCounting()
        held(why)
    }

    /// The listener chose something else.
    func forget() {
        count.forget()
        stopCounting()
        ended = nil
        next = nil
    }

    /// A book was opened: what was copied for after the one before is this one, or is no longer wanted.
    func opened() {
        copied = nil
        forget()
    }

    /// Play in the few seconds, on the screen: now.
    func startNow() {
        guard let next, count.pressed(.play) == .start else { return }
        begin(next, byItself: false)
    }

    /// A press on the lock screen, the headphones or in the car. True when it was for the next book.
    func pressed(_ press: CountToNext.Press) -> Bool {
        guard let next, ended != nil else { return false }
        switch count.pressed(press) {
        case .pass: return false
        case .stay:
            stopCounting()
            held("button")
        case .start: begin(next, byItself: false)
        }
        return true
    }

    private func begin(_ next: Book, byItself: Bool) {
        // Held until it plays, as this gives back the time the count had.
        let held = BackgroundTime("open next book"), before = model.player.book?.id
        stopCounting()
        model.player.goesOnTo = next.id
        Task {
            await model.log.write("next book", ["by itself": byItself ? "yes" : "no"])
            await model.play(next)
            model.player.goesOnTo = nil
            // It did not come: whoever is away from the phone hears why it is quiet.
            if model.player.book?.id == before, model.importProblem != nil { say("\(next.title) could not be opened.") }
            held.end()
        }
    }

    private func held(_ why: String) {
        Task {
            await model.log.write("next book held", ["why": why])
            // The panel kept for the next book is let go of after a while, as at any book's end.
            await model.activity.paused()
        }
    }

    private func stopCounting() {
        counting?.cancel()
        counting = nil
        until = nil
        voice.stopSpeaking(at: .immediate)
        model.player.announces = nil
        time?.end()
        time = nil
    }

    private func say(_ words: String) {
        let said = AVSpeechUtterance(string: words)
        said.prefersAssistiveTechnologySettings = true
        said.preUtteranceDelay = 0.6
        // The words are English, so a voice that speaks it: the phone's own when it does.
        let own = AVSpeechSynthesisVoice.currentLanguageCode()
        said.voice = AVSpeechSynthesisVoice(language: own.hasPrefix("en") ? own : "en-US")
        voice.speak(said)
    }
}
