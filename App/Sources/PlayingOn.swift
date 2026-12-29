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
    @ObservationIgnored private var endedAt = 0.0
    private(set) var next: Book?
    /// When the next book starts, from the count until it plays. Past while it is still on its way here.
    private(set) var until: Date?
    /// The next book, copied ahead: not freed again while the one before it plays.
    @ObservationIgnored private(set) var copied: UUID?

    @ObservationIgnored private unowned let model: Model
    /// The count, and the opening after it.
    @ObservationIgnored private var work: Task<Void, Never>?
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
        guard ended != book.id || count.phase == .idle || count.phase == .stayed else { return }
        forget()
        guard Settings.whenBookEnds != .stop, !asleep, let next = choose(after: book) else { return }
        ended = book.id
        endedAt = model.player.place
        self.next = next
        count.begin()
        lineUp(next, until: .now.addingTimeInterval(Self.wait))
        if next.link != nil, !model.library.hasAudio(next), model.hasRoom(for: [next]) { model.enqueue([next.id]) }
        say("Next, \(next.title)\(next.author.isEmpty ? "" : ", by \(next.author)")")
        Task { await model.log.write("next book in a moment") }
        work = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.wait))
            // A long name is said to its end, within reason.
            for _ in 0..<40 {
                guard !Task.isCancelled, self?.voice.isSpeaking == true else { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard !Task.isCancelled, let self, !stoppedBySleep(), count.ranOut() else { return }
            await open(next, byItself: true)
        }
    }

    /// The sleep timer ran out meanwhile: it stops this too.
    private func stoppedBySleep() -> Bool {
        guard let left = model.player.sleepLeft, left <= 0 else { return false }
        stay(why: "sleep timer")
        model.player.sleep(nil)
        return true
    }

    /// "Stay here", a pause, or the headphones taken off. The next book is still offered.
    func stay(why: String) {
        guard count.stay() else { return }
        letGo()
        held(why)
    }

    /// The listener chose something else.
    func forget() {
        count.forget()
        letGo()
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
        begin(next)
    }

    /// A press on the lock screen, the headphones or in the car. True when it was for the next book.
    func pressed(_ press: CountToNext.Press) -> Bool {
        guard let next, let ended, count.phase != .idle else { return false }
        // The listener went back in the book that ended, to hear its end again: Play is for that one.
        guard model.player.book?.id == ended, model.player.place > endedAt - 1 else {
            forget()
            return false
        }
        switch count.pressed(press) {
        case .pass: return false
        case .wait: break
        case .stay:
            letGo()
            held("button")
        case .start: begin(next)
        }
        return true
    }

    /// Play was pressed for the next book.
    private func begin(_ next: Book) {
        letGo()
        model.player.pressedForNext()
        lineUp(next, until: .now)
        work = Task { [weak self] in await self?.open(next, byItself: false) }
    }

    /// Copies the next book here if it is not, and plays it. Until it plays, all that stops the count stops this.
    private func open(_ next: Book, byItself: Bool) async {
        await model.log.write("next book", ["by itself": byItself ? "yes" : "no"])
        // Nobody pressed for it, so it keeps to what is allowed: no mobile data where only Wi-Fi may be used, and not the last of the room.
        if byItself, next.link != nil, !model.library.hasAudio(next) {
            if let why = model.extensions.holdFetch.lazy.compactMap({ $0(self.model, next) }).first { return missed(next, why: why) }
            // One already on its way was found to fit when it began.
            if !model.fetching.contains(next.id), !model.hasRoom(for: [next]) { return missed(next, why: "Not enough room on this iPhone") }
        }
        // Work of its own: stopping this only stops the playing, and the copy still comes.
        let here: Book? = await Task { () -> Book? in await model.ready(next) }.value
        // Stopped, or another book chosen, while it came.
        guard !Task.isCancelled, count.phase == .opening, self.next?.id == next.id else {
            // Nobody waits for it any more, so nobody is told that it did not come.
            if here == nil, model.importProblem?.1.contains(next.title) == true { model.importProblem = nil }
            return
        }
        guard let here else { return missed(next, why: nil) }
        if byItself, stoppedBySleep() { return }
        // Held until it plays: opening it gives back the time the count had.
        let held = BackgroundTime("open next book"), before = model.player.book?.id
        model.player.goesOnTo = (next.id, byItself)
        // From here it is the player's, which stops the book before it as it opens this one.
        count.forget()
        model.player.announces = nil
        // Of its own as well: once the book is open, what belongs to the count is let go of, this work with it.
        await Task { await model.play(here) }.value
        model.player.goesOnTo = nil
        if model.player.book?.id == before, model.asked == next.id, self.next?.id == next.id { missed(next, why: nil) }
        held.end()
    }

    /// It did not come: whoever is away from the phone hears why it is quiet. It is still offered.
    private func missed(_ next: Book, why: String?) {
        count.offer()
        letGo()
        say(why.map { "\(next.title) is not on this iPhone. \($0)." } ?? "\(next.title) could not be opened.")
        held(why == nil ? "did not open" : "may not be fetched")
        // Long enough to be said to the end with the phone locked.
        let time = BackgroundTime("say why")
        Task {
            try? await Task.sleep(for: .seconds(10))
            time.end()
        }
    }

    /// The next book is on its way: the lock screen names it, and the app is kept awake, as it would sleep in the silence.
    private func lineUp(_ next: Book, until: Date) {
        self.until = until
        time = BackgroundTime("next book") { [weak self] in self?.stay(why: "out of time") }
        model.player.announces = next
    }

    private func held(_ why: String) {
        Task {
            await model.log.write("next book held", ["why": why])
            // The panel kept for the next book is let go of after a while, as at any book's end.
            await model.activity.paused()
        }
    }

    private func letGo() {
        work?.cancel()
        work = nil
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
