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
    @ObservationIgnored private var sentences: [(text: String, start: Double, end: Double)] = []
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var ended: NSObjectProtocol?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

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
    func play(_ model: Model, _ book: Book, _ range: ClosedRange<Double>) {
        stop()
        guard !book.files.isEmpty, model.library.hasAudio(book), range.upperBound > range.lowerBound else { return }
        self.model = model
        // The book waits at its place while the replay plays.
        model.player.pause()
        asked += 1
        let ask = asked, folder = model.library.folder(for: book.id), log = model.log
        self.book = book.id
        preparing = true
        state = ReplayState(place: range.upperBound)
        Task {
            let made = await Self.prepare(book: book, folder: folder, range: range)
            guard ask == asked else { return }
            guard let item = await Self.item(made.cut, book: book, folder: folder) else {
                preparing = false
                self.book = nil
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
            player.playImmediately(atRate: Float(model.player.speed))
            await log.write("previously", ["seconds": String(format: "%.1f", made.cut.length), "asked": String(format: "%.1f", range.upperBound - range.lowerBound),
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
        let was = playing || preparing
        asked += 1
        clear()
        if was, let why, let log = model?.log { Task { await log.write("previously stopped", ["why": why]) } }
    }

    private func finish() {
        guard playing else { return }
        _ = state?.finish()
        clear()
    }

    /// Lets the replay go. The place to go on from is the book's own, which was never moved.
    private func clear() {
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
    private nonisolated static func prepare(book: Book, folder: URL, range: ClosedRange<Double>) async
        -> (cut: ReplayCut, heard: [TimedWord], music: Bool, pauses: Int) {
        let music = Story.read(folder.appending(path: Story.fileName))?.music ?? false
        let pauses = await findReplayPauses(book: book, folder: folder, range: range)
        let cut = replayCut(range, pauses: pauses, files: book.files, music: music)
        let words = HeardWords.read(folder.appending(path: HeardWords.fileName))?.words ?? []
        let heard = words.filter { $0.start >= cut.start - 0.05 && $0.start < cut.end }.sorted { $0.start < $1.start }
        return (cut, heard, music, pauses.count)
    }

    /// The pieces laid end to end, with the fades as volume ramps.
    private static func item(_ cut: ReplayCut, book: Book, folder: URL) async -> AVPlayerItem? {
        let whole = AVMutableComposition()
        guard !cut.pieces.isEmpty, let track = whole.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        var at = CMTime.zero
        for piece in cut.pieces {
            let asset = AVURLAsset(url: folder.appending(path: book.files[piece.file].name), options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            let range = CMTimeRange(start: CMTime(seconds: piece.from, preferredTimescale: 48_000), end: CMTime(seconds: piece.to, preferredTimescale: 48_000))
            guard let source = try? await asset.loadTracks(withMediaType: .audio).first, (try? track.insertTimeRange(range, of: source, at: at)) != nil else { return nil }
            at = at + range.duration
        }
        let fadeIn = CMTime(seconds: min(cut.fadeIn, at.seconds / 2), preferredTimescale: 48_000)
        let fadeOut = CMTime(seconds: min(cut.fadeOut, at.seconds / 2), preferredTimescale: 48_000)
        let input = AVMutableAudioMixInputParameters(track: track)
        input.setVolumeRamp(fromStartVolume: 0, toEndVolume: 1, timeRange: CMTimeRange(start: .zero, duration: fadeIn))
        input.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0, timeRange: CMTimeRange(start: at - fadeOut, duration: fadeOut))
        let mix = AVMutableAudioMix()
        mix.inputParameters = [input]
        let item = AVPlayerItem(asset: whole)
        item.audioMix = mix
        item.audioTimePitchAlgorithm = .timeDomain
        return item
    }
}
