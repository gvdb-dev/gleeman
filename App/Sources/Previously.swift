import AVFoundation
import GleemanKit
import Observation

/// Previously, the free replay: the end of the listener's last session played again, cut at real pauses, on a playhead of
/// its own. The book is paused while it plays and its place never moves. Pressing the book's play stops it and the book
/// plays on from its place; when it ends, or is stopped, the book stays paused at its place. An interruption stops it for
/// good. A mark made while it plays marks the moment being heard.
@MainActor @Observable final class Previously {
    /// True while the replay is heard.
    private(set) var playing = false
    /// True while the cut is being found and put together, before it is heard.
    private(set) var preparing = false
    /// The sentence being heard now, from the book's heard words. Empty where there are none.
    private(set) var words = ""
    /// Where the replay is, in book seconds, for lighting the words.
    private(set) var at = 0.0
    /// What is played: its pieces, fades and length.
    private(set) var cut: ReplayCut?
    /// The book the replay is of.
    private(set) var book: UUID?
    /// The stretch asked for, in book seconds, so whoever asked can tell their replay is the one playing.
    private(set) var range: ClosedRange<Double>?
    /// A replay was heard to its end: the book, and the stretch that was asked for.
    @ObservationIgnored var onFinish: (UUID, ClosedRange<Double>) -> Void = { _, _ in }

    /// How long the replay is, in book seconds.
    var length: Double { cut?.length ?? 0 }
    /// How far through it is, from 0 to 1, for the progress line.
    var progress: Double {
        guard let cut, cut.length > 0 else { return 0 }
        return min(1, max(0, (at - cut.start) / cut.length))
    }
    /// The heard words of the whole replay, each with when it is spoken in book seconds, for lighting word by word.
    private(set) var heard: [TimedWord] = []
    /// Where the sentence being heard begins, in book seconds.
    private(set) var sentenceStart: Double?

    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private weak var model: Model?
    @ObservationIgnored private var state: ReplayState?
    /// The sentences of `heard`, for lighting them word by word.
    @ObservationIgnored private(set) var sentences: [(text: String, start: Double, end: Double)] = []
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var ended: NSObjectProtocol?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// True once this replay has been heard at all, so the book then goes on from its place without going back.
    @ObservationIgnored private var heardAny = false
    /// True while `play` pauses the book, whose pause stops any replay: that stop is this call's own.
    @ObservationIgnored private var starting = false

    init() {
        player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] time in
            let seconds = time.seconds
            MainActor.assumeIsolated { self?.reached(seconds) }
        }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let began = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
            guard began else { return }
            Task { @MainActor in self?.stop(why: "interrupted") }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let unplugged = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            guard unplugged else { return }
            Task { @MainActor in self?.stop(why: "headphones gone") }
        })
    }

    /// Plays `range` of the book (book seconds, ending at the place) again. The book is paused, and stays where it is.
    /// Only for the open book, whose place it leaves alone.
    func play(_ model: Model, _ book: Book, _ range: ClosedRange<Double>) {
        guard !starting else { return }
        stop()
        let log = model.log
        guard book.id == model.player.book?.id else {
            Task { await log.write("previously refused", ["why": "not the open book"]) }
            return
        }
        guard !book.files.isEmpty, model.library.hasAudio(book), range.upperBound > range.lowerBound else { return }
        // Only what was listened to, in one stretch, before the place, is ever played again: nothing unheard, whoever asks.
        guard let part = heardRange(range, stretches: model.player.listened.stretches, place: model.player.place) else {
            Task { await log.write("previously refused", ["why": "not heard"]) }
            return
        }
        self.model = model
        // The book waits at its place while the replay plays. Its pause calls `stop()` (through `onWillPause`); nothing of
        // this replay is set yet, so that stop has nothing to undo, and `starting` keeps it from coming back in here.
        starting = true
        model.player.pause()
        starting = false
        asked += 1
        let ask = asked, folder = model.library.folder(for: book.id)
        // A range that begins where listening began must not start before it: what came before was not heard.
        let startsAStretch = part.lowerBound <= 0 || model.player.listened.upTo(part.upperBound).contains { abs($0.lowerBound - part.lowerBound) < 0.01 }
        self.book = book.id
        self.range = range
        preparing = true
        state = ReplayState(place: part.upperBound)
        Task {
            // Words made and not yet written are written first, as they are read from the file.
            await WordsFromAudio.shared.flush(model, book.id)
            let made = await Self.prepare(book: book, folder: folder, range: part, startsAStretch: startsAStretch)
            guard ask == asked else { return }
            guard let item = await Self.item(made.cut, book: book, folder: folder, log: log) else {
                preparing = false
                self.book = nil
                self.range = nil
                state = nil
                await log.write("previously failed", ["why": "the audio could not be put together"])
                return
            }
            guard ask == asked else { return }
            cut = made.cut
            heard = made.heard
            sentences = Sentences.split(made.heard)
            at = made.cut.start
            follow(at)
            preparing = false
            ended = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.finish() }
            }
            do {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
                try AVAudioSession.sharedInstance().setActive(true)
            } catch {
                await log.write("audio session failed", ["why": "\(error)"])
            }
            player.replaceCurrentItem(with: item)
            state?.start()
            playing = true
            heardAny = true
            player.playImmediately(atRate: Float(model.player.speed))
            await log.write("previously", ["seconds": String(format: "%.1f", made.cut.length), "asked": String(format: "%.1f", part.upperBound - part.lowerBound),
                                           "pieces": String(made.cut.pieces.count), "music": String(made.music), "pauses": String(made.pauses)])
        }
    }

    /// Stops the replay. The book stays paused at its place.
    func stop() { stop(why: nil) }

    /// Tapping the words: stops the replay and moves the book to the sentence being heard, leaving "Back to where I was".
    func goToWords() {
        guard let model, let target = sentenceStart ?? (playing ? at : nil), book == model.player.book?.id else { return stop() }
        stop()
        model.player.seek(to: target)
    }

    private func stop(why: String?) {
        guard !starting else { return }
        let was = playing || preparing
        asked += 1
        clear()
        if was, let why, let log = model?.log { Task { await log.write("previously stopped", ["why": why]) } }
    }

    private func finish() {
        guard playing else { return }
        _ = state?.finish()
        let done = (book, range)
        clear()
        if let id = done.0, let range = done.1 { onFinish(id, range) }
    }

    /// Lets the replay go. The place to go on from is the book's own, which was never moved.
    private func clear() {
        // Heard at all: a play in the next 10 minutes goes on from the book's place, not from a little before it (its pause was long ago).
        if heardAny, let model, model.player.book?.id == book { model.player.replayStopped = .now }
        heardAny = false
        _ = state?.stop()
        state = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let ended { NotificationCenter.default.removeObserver(ended) }
        ended = nil
        playing = false
        preparing = false
        cut = nil
        book = nil
        range = nil
        words = ""
        heard = []
        sentences = []
        sentenceStart = nil
    }

    private func reached(_ seconds: Double) {
        guard playing, seconds.isFinite, let cut else { return }
        at = min(cut.end, cut.start + seconds)
        follow(at)
    }

    private func follow(_ seconds: Double) {
        let sentence = sentences.last { $0.start <= seconds + 0.05 } ?? sentences.first
        if words != sentence?.text ?? "" { words = sentence?.text ?? "" }
        if sentenceStart != sentence?.start { sentenceStart = sentence?.start }
    }

    /// Finds the cut and the words heard in it. All the reading is done off the main actor.
    @concurrent private nonisolated static func prepare(book: Book, folder: URL, range: ClosedRange<Double>, startsAStretch: Bool) async
        -> (cut: ReplayCut, heard: [TimedWord], music: Bool, pauses: Int) {
        let music = Story.read(folder.appending(path: Story.fileName))?.music ?? false
        let pauses = await findReplayPauses(book: book, folder: folder, range: range)
        let cut = replayCut(range, pauses: pauses, files: book.files, music: music, startsAStretch: startsAStretch)
        let words = HeardWords.recent(folder.appending(path: HeardWords.fileName))?.words ?? []
        // The cut may run a moment past the place to end at a pause; the words lit never do.
        let end = min(cut.end, range.upperBound)
        let heard = words.filter { $0.start >= cut.start - 0.05 && $0.start < end }.sorted { $0.start < $1.start }
        return (cut, heard, music, pauses.count)
    }

    /// The pieces laid end to end, with the fades as volume ramps and the book's sound chain on the same input.
    private static func item(_ cut: ReplayCut, book: Book, folder: URL, log: EventLog) async -> AVPlayerItem? {
        let whole = AVMutableComposition()
        guard !cut.pieces.isEmpty, let track = whole.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        var at = CMTime.zero
        for piece in cut.pieces {
            let asset = AVURLAsset(url: folder.appending(path: book.files[piece.file].name), options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard let source = try? await asset.loadTracks(withMediaType: .audio).first, let real = try? await source.load(.timeRange) else { return nil }
            // Kept inside the track's real time range, as the book's own item does: the file's saved duration can differ a little.
            let wanted = CMTimeRange(start: CMTime(seconds: piece.from, preferredTimescale: 48_000), end: CMTime(seconds: piece.to, preferredTimescale: 48_000))
            let range = wanted.intersection(real)
            guard range.duration > .zero else { continue }
            guard (try? track.insertTimeRange(range, of: source, at: at)) != nil else { return nil }
            at = at + range.duration
        }
        guard at > .zero else { return nil }
        let input = AVMutableAudioMixInputParameters(track: track)
        let fadeIn = min(cut.fadeIn, at.seconds / 2), fadeOut = min(cut.fadeOut, at.seconds / 2)
        ramp(input, from: 0, length: fadeIn, up: true)
        ramp(input, from: at.seconds - fadeOut, length: fadeOut, up: false)
        // The book's sound (its sliders, the car's lift, "Even out the volume" and "Louder"), before the fades.
        if let tap = SoundTap.tap(log: log) { input.audioTapProcessor = tap }
        let mix = AVMutableAudioMix()
        mix.inputParameters = [input]
        let item = AVPlayerItem(asset: whole)
        item.audioMix = mix
        item.audioTimePitchAlgorithm = .timeDomain
        return item
    }

    /// A raised-cosine fade, as the research rendered it, made of short straight ramps.
    private static func ramp(_ input: AVMutableAudioMixInputParameters, from start: Double, length: Double, up: Bool) {
        guard length > 0 else { return }
        let steps = 8
        func level(_ k: Int) -> Float {
            let x = Double(up ? k : steps - k) / Double(steps)
            return Float(0.5 - 0.5 * cos(Double.pi * x))
        }
        for k in 0..<steps {
            let begin = CMTime(seconds: start + length * Double(k) / Double(steps), preferredTimescale: 48_000)
            let finish = CMTime(seconds: start + length * Double(k + 1) / Double(steps), preferredTimescale: 48_000)
            input.setVolumeRamp(fromStartVolume: level(k), toEndVolume: level(k + 1), timeRange: CMTimeRange(start: begin, end: finish))
        }
    }
}
