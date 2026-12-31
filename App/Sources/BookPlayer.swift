import AVFoundation
import GleemanKit
import MediaPlayer
import Observation
import UIKit

enum SleepLength: Equatable {
    case minutes(Int)
    case chapterEnd
}

/// Plays one book, keeps its place, and answers the lock screen, headphones and calls.
@MainActor @Observable final class BookPlayer {
    private(set) var book: Book? { didSet { keepChapter() } }
    private(set) var isPlaying = false
    private(set) var place = 0.0 { didSet { keepChapter() } }
    /// The chapter playing, changed only when it changes. What shows chapters but not the place (the car) watches this,
    /// so it is not drawn again twice a second as `place` moves.
    private(set) var chapterNow = 0
    /// When Play was asked for before a book was open. It is kept only briefly, for the book the app opens as it starts.
    @ObservationIgnored private var wish = PlayWish()
    @ObservationIgnored private var headphones = HeadphonesBack()
    /// The book is being started again after its headphones came back. Any pause ends that.
    @ObservationIgnored private var goingOn: Task<Void, Never>?
    private func keepChapter() {
        let now = chapter
        if now != chapterNow { chapterNow = now }
    }
    /// The place to the moment, for following the voice word by word. `place` only moves twice a second.
    var placeNow: Double {
        let seconds = player.currentTime().seconds
        return isPlaying && seconds.isFinite && !laying ? pauses?.book(seconds) ?? seconds : place
    }
    private(set) var speed = 1.0
    /// When the sleep timer stops the book, if it is on.
    private(set) var sleepEnds: Date?
    private(set) var sleepLength: SleepLength?
    /// The sound this book plays with, and whether that is its own, its narrator's or the one for all books.
    private(set) var sound = Sound(.asRecorded)
    private(set) var soundScope = SoundScope.all
    /// The place before the last big jump, while it is still on offer.
    private(set) var wayBack: WayBack?
    /// Where the open book has been played, and its big jumps, for the last 30 days.
    private(set) var playLog = PlayLog()
    /// The stretches of the open book that were played, never including what a jump or skip passed over.
    private(set) var listened = Listened()
    /// False while the open book's record could not be read.
    @ObservationIgnored private var listenedWritable = true
    /// The book `playLog`, `listened`, the place and `heard` belong to, set with them.
    @ObservationIgnored private var recordsFor: UUID?
    /// Where the stretch being played now began, or was last counted to.
    @ObservationIgnored private var stretch = ListeningStretch()

    /// Play or pause was asked for, before anything is done: Previously stops.
    @ObservationIgnored var onWillPlay: () -> Void = {}
    @ObservationIgnored var onWillPause: () -> Void = {}
    /// A skip, or the next or previous chapter, was asked for. True when it was taken (Previously or a mark stopped): the book, which was not what
    /// was heard, stays where it is.
    @ObservationIgnored var onWillSkip: () -> Bool = { false }
    /// The book is about to go to a place that was chosen: Previously stops, and a mark gives way to the book.
    @ObservationIgnored var onWillJump: () -> Void = {}
    /// A play or play/pause press from headphones, the lock screen or the car. True when it was taken (Previously stopped),
    /// and the book is not started.
    /// Told whether it was Play, or the one button that is both.
    @ObservationIgnored var onRemotePlay: (CountToNext.Press) -> Bool = { _ in false }
    /// Going on now the headphones are back: true when it is the next book that goes on, not this one, which has ended.
    @ObservationIgnored var onGoOn: () -> Bool = { false }
    /// When Previously last stopped or finished after being heard. A play within 10 minutes of it goes on from the place
    /// itself, without going back a little; it is used once.
    @ObservationIgnored var replayStopped: Date?
    static let replayKeepsPlace: TimeInterval = 600
    @ObservationIgnored var onPlay: () -> Void = {}
    @ObservationIgnored var onSpeed: (Double) -> Void = { _ in }
    @ObservationIgnored var onPause: () -> Void = {}
    @ObservationIgnored var onNextTrack: (Date) -> Void = { _ in }
    /// The library changed: a book was played, finished or given a speed.
    @ObservationIgnored var onChange: () -> Void = {}
    /// A book's item has been made and is about to be given to the player.
    @ObservationIgnored var onItem: (AVPlayerItem, Book) async -> Void = { _, _ in }
    /// A book is about to be opened. Returns it as it should be opened: with all its chapters, if they were not read before.
    @ObservationIgnored var onWillOpen: (Book) async -> Book = { $0 }
    /// A book was opened, or the open one was let go of.
    @ObservationIgnored var onOpen: (Book?) -> Void = { _ in }
    /// A book played to its end.
    @ObservationIgnored var onFinish: (Book) -> Void = { _ in }
    /// The open book has less than `PlayingOn.ahead` left. Told once each time it is opened.
    @ObservationIgnored var onNearEnd: (Book) -> Void = { _ in }
    @ObservationIgnored private var toldNearEnd = false
    /// The next book, while it is counted down: the lock screen names it, and shows a pause button.
    @ObservationIgnored var announces: Book? { didSet { if announces?.id != oldValue?.id { showNowPlaying() } } }
    /// The book gone on to by itself, which keeps the sleep timer that is running.
    /// By itself: the timer still stops it. By a press of Play: one that ran out meanwhile has nothing left to stop.
    @ObservationIgnored var goesOnTo: (id: UUID, byItself: Bool)?

    @ObservationIgnored private let library: Library
    @ObservationIgnored private let places: PlaceStore
    @ObservationIgnored private let playLogs: PlayLogStore
    @ObservationIgnored private let log: EventLog
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private let openings = Openings()
    /// The book whose audio the player holds. Not yet the open one while its files are put together.
    @ObservationIgnored private var loaded: UUID?
    @ObservationIgnored private var watching: NSKeyValueObservation?
    /// Kept as long as the player: AVPlayer asks for that.
    @ObservationIgnored private var ticking: Any?
    @ObservationIgnored private let listenedStore = ListenedStore()
    /// Counts the saves asked for, so the latest is the one kept.
    @ObservationIgnored private var saveTurn = 0
    @ObservationIgnored private var saves = Spaced(every: .seconds(5))
    /// What could not be saved last time, so a full phone is said once and not every five seconds.
    @ObservationIgnored private var notSaved: Set<String> = []
    @ObservationIgnored private var heard: [ClosedRange<Double>] = []
    @ObservationIgnored private var jumps = Jumps()
    @ObservationIgnored private var fading: Task<Void, Never>?
    /// When the open book was last paused: the start of the break the comeback card measures.
    @ObservationIgnored private(set) var pausedAt = Date.distantPast
    /// When the listener last moved the place without playing, so it is known to be later than one kept before.
    @ObservationIgnored private var movedAt = Date.distantPast
    @ObservationIgnored private var wantsToPlay = false
    @ObservationIgnored private var cutOff = false
    /// Counts the moves, and when the one still under way began: until it is there the player goes on naming the place it left.
    @ObservationIgnored private var moves = 0
    @ObservationIgnored private var moving: Date?
    @ObservationIgnored private var stopped = Date.distantPast
    @ObservationIgnored private(set) var sleepStopped = Date.distantPast
    @ObservationIgnored private var lastSleep: SleepLength? = Settings.lastSleep { didSet { Settings.lastSleep = lastSleep } }
    /// Whether the play under way was pressed, for the log of where the book was played.
    @ObservationIgnored private var byHand = true
    /// How the player's seconds and the open book's go together, while its long pauses are shortened. Nil when they are the same.
    private(set) var pauses: PauseMap?
    /// The seconds of the open book left out, or about to be. Nil while its long pauses are as they were.
    var pausesSaved: Double? { (ready.map(\.map) ?? pauses)?.saved }
    /// How much of the open book has been looked through for its long pauses, while that goes on.
    private(set) var pausesSearched: Double?
    /// What was found in it so far, and what it is laid out without now.
    @ObservationIgnored private var found: PauseCuts?
    @ObservationIgnored private var laidWithout: PauseCuts?
    /// A layout is being made.
    @ObservationIgnored private var preparing = false
    @ObservationIgnored private var finding: Task<Void, Never>?
    /// The open book laid out the other way. While it plays the change waits for the start of a long pause, where nobody hears it.
    private var ready: (item: AVPlayerItem, map: PauseMap?, cuts: PauseCuts?)?
    @ObservationIgnored private var waiting: Any?
    /// Counts what was asked for: only the latest layout is used.
    @ObservationIgnored private var layTurn = 0
    /// The change is being made, at the same place of the same book: for the listener nothing stopped.
    @ObservationIgnored private var laying = false
    /// Seconds left out that the lock screen's clock has not been told of.
    @ObservationIgnored private var untold = 0.0
    /// Shake for more sleep.
    @ObservationIgnored let shake: ShakeForSleep
    @ObservationIgnored private var artwork: MPMediaItemArtwork?
    @ObservationIgnored private static weak var current: BookPlayer?

    var chapter: Int { book.map { chapterIndex(at: place, in: $0.chapters) } ?? 0 }
    var chapterStart: Double { book?.chapter(at: place).start ?? 0 }
    var chapterEnd: Double {
        guard let book else { return 0 }
        return chapter + 1 < book.chapters.count ? book.chapters[chapter + 1].start : book.duration
    }
    var chapterTitle: String { book?.chapter(at: place).title ?? "" }
    /// The file a place in the open book is in, and where that file starts in the book.
    func file(at seconds: Double) -> (url: URL, start: Double)? {
        guard let book, !book.files.isEmpty else { return nil }
        let index = book.locate(seconds).file
        return (library.folder(for: book.id).appending(path: book.files[index].name), book.offset(ofFile: index))
    }

    /// One thing to play for the whole book. Several files are laid end to end, so there is one timeline and no gap between them.
    /// `cuts` are the parts of its long pauses to leave out. Then the map says which second of the book is which of the player's.
    private func item(for book: Book, without cuts: PauseCuts?) async -> (item: AVPlayerItem?, map: PauseMap?) {
        // A book with no long pauses is played as it is.
        let cuts = cuts?.cuts.isEmpty == true ? nil : cuts
        let folder = library.folder(for: book.id)
        guard let first = book.files.first else { return (nil, nil) }
        if book.files.count == 1, cuts == nil { return (AVPlayerItem(url: folder.appending(path: first.name)), nil) }
        guard let laid = await Self.lay(book, in: folder, without: cuts) else { return (nil, nil) }
        await log.write("files joined", ["files": String(book.files.count), "missing": String(laid.missing), "seconds": String(Int(laid.seconds)), "expected": String(Int(book.duration)), "pauses": String(cuts?.cuts.count ?? 0)])
        return (AVPlayerItem(asset: laid.whole), laid.map)
    }

    private struct Laid: @unchecked Sendable {
        /// Made by one task and not changed after.
        let whole: AVComposition
        let map: PauseMap?
        let missing: Int, seconds: Double
    }

    /// Away from the screen's work: a long book is laid from thousands of pieces.
    @concurrent private nonisolated static func lay(_ book: Book, in folder: URL, without cuts: PauseCuts?) async -> Laid? {
        let whole = AVMutableComposition()
        guard let track = whole.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        // An MP3 loses a fortieth of a second at some joins, and with hundreds of them the words would fall behind the voice.
        // Laid in turn on two tracks, each piece starts by its own time.
        let mp3 = book.files.contains { ($0.name as NSString).pathExtension.lowercased() == "mp3" }
        let other = cuts != nil && mp3 ? whole.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) : nil
        var at = CMTime.zero, missing = 0, map = PauseMap(), turn = false
        // A few at a time: a book of a hundred files opens in a third of the time. They are joined in their own order.
        let assets = await inOrder(book.files.map { folder.appending(path: $0.name) }, atMost: 8) { url in
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            _ = try? await asset.loadTracks(withMediaType: .audio).first?.load(.timeRange, .naturalTimeScale)
            return asset
        }
        for (index, asset) in assets.enumerated() {
            // Loaded above, so nothing is read again here.
            guard let source = try? await asset.loadTracks(withMediaType: .audio).first, let range = try? await source.load(.timeRange) else { missing += 1; continue }
            guard let cuts, let scale = try? await source.load(.naturalTimeScale) else {
                if (try? track.insertTimeRange(range, of: source, at: at)) == nil { missing += 1 } else { at = at + range.duration }
                continue
            }
            let begins = book.offset(ofFile: index), length = range.duration.seconds
            for piece in cuts.kept(of: begins...(begins + length)) {
                // To the sample: the two sides of a cut were chosen to meet, and one sample off is heard as a click.
                func time(_ seconds: Double) -> CMTime { range.start + CMTime(value: Int64(((seconds - begins) * Double(scale)).rounded()), timescale: scale) }
                let part = CMTimeRange(start: time(piece.lowerBound), end: min(range.end, time(piece.upperBound)))
                // An MP3 begun in its middle is silent for the first hundredths of a second. So it begins early, in the pause, under the end of the piece before.
                let early = other != nil && at > .zero && piece.lowerBound > begins ? CMTime(seconds: 0.045, preferredTimescale: scale) : .zero
                guard part.duration > .zero,
                      (try? (turn ? other ?? track : track).insertTimeRange(CMTimeRange(start: part.start - early, end: part.end), of: source, at: at - early)) != nil else { continue }
                turn.toggle()
                at = at + part.duration
                map.add(book: piece.lowerBound, length: part.duration.seconds)
            }
        }
        return Laid(whole: whole, map: cuts == nil ? nil : map, missing: missing, seconds: at.seconds)
    }

    // MARK: - Shorten long pauses

    /// The switch was turned on or off, or a book was opened: lays the book out as it is wanted, if it is not so already.
    func pausesChanged() {
        dropLayout()
        stopFinding()
        // While a book opens or the change is being made this is asked again after.
        guard let book, loaded == book.id, !laying else { return }
        guard Settings.shortenPauses else {
            if pauses != nil { layOut(without: nil, atOnce: true) }
            return
        }
        guard library.hasAudio(book) else { return }
        found = PauseCuts.read(library.folder(for: book.id), files: book.files) ?? PauseCuts(files: book.files, cuts: [], searched: [])
        takeFound()
        if found?.isWhole(book.duration) == false { findPauses(in: book) }
    }

    /// Whatever was laid out and not yet taken is not wanted any more.
    private func dropLayout() {
        layTurn += 1
        if let waiting { player.removeTimeObserver(waiting) }
        (preparing, ready, waiting) = (false, nil, nil)
    }

    private func stopFinding() {
        finding?.cancel()
        (finding, pausesSearched, found) = (nil, nil, nil)
    }

    /// Lays the book out again with what was found since, when that is worth the short stop it may be heard as.
    private func layFound() {
        // One made before and still waiting for its pause gives way to a better one, as there may be no pause left that it was made for.
        guard let found, !laying, !preparing, let book, loaded == book.id,
              found.isWanted(over: ready?.cuts ?? laidWithout, at: place, of: book.duration, playing: isPlaying) else { return }
        dropLayout()
        layOut(without: found, atOnce: false)
    }

    private func takeFound() {
        // More was looked through, and there was nothing in it.
        if let found, !laying, found.cuts == laidWithout?.cuts ?? [] { laidWithout = found }
        layFound()
    }

    /// Listens to the book once for its long pauses, a part at a time from the place on, and keeps them with it. Stopped, it goes on
    /// where it was when the book is opened again.
    private func findPauses(in book: Book) {
        pausesSearched = found?.share(of: book.duration)
        let folder = library.folder(for: book.id)
        finding = Task(priority: .utility) { [weak self] in
            var saved = ContinuousClock.now, missed = 0
            // From a little before the place, as Play and the skips go back.
            while let self, !Task.isCancelled, let part = found?.next(from: max(0, place - 90), in: book.files) {
                let some = await Self.pauses(of: book, in: folder, part.file, part.range)
                guard !Task.isCancelled else { return }
                // One file that cannot be read is no reason to leave the others.
                if let some { found?.add(some, searched: part.range) } else { found?.pass(over: part.range); missed += 1 }
                pausesSearched = found?.share(of: book.duration)
                takeFound()
                guard let found, ContinuousClock.now - saved > .seconds(60) || found.isWhole(book.duration) else { continue }
                saved = .now
                await Self.keep(found, folder)
                await log.write("pauses", ["found": String(found.cuts.count), "share": String(format: "%.2f", found.share(of: book.duration))])
            }
            guard let self, !Task.isCancelled else { return }
            pausesSearched = nil
            if missed > 0 { await log.write("pauses", ["found": "file not read", "parts": String(missed)]) }
        }
    }

    @concurrent private nonisolated static func pauses(of book: Book, in folder: URL, _ file: Int, _ range: ClosedRange<Double>) async -> [ClosedRange<Double>]? {
        let begins = book.offset(ofFile: file)
        return await LongPauses.cuts(in: folder.appending(path: book.files[file].name), offset: begins, part: (range.lowerBound - begins)...(range.upperBound - begins))
    }

    @concurrent private nonisolated static func keep(_ cuts: PauseCuts, _ folder: URL) async { try? cuts.write(folder) }

    /// Lays the open book out again, with its long pauses shortened or as they were, ready to go on from the same place.
    /// Unless it is `atOnce`, one that plays by the time it is ready changes over in a pause.
    private func layOut(without cuts: PauseCuts?, atOnce: Bool) {
        guard let book else { return }
        layTurn += 1
        let turn = layTurn
        preparing = true
        Task {
            defer { if turn == layTurn { preparing = false } }
            let made = await item(for: book, without: cuts)
            guard turn == layTurn else { return }
            // It cannot be laid out, and would not be the next time either: it plays on as it is.
            guard let item = made.item else { return stopFinding() }
            item.audioTimePitchAlgorithm = .timeDomain
            await SoundTap.prepare(item, state: SoundState(sound: sound, evens: evens, louder: Settings.louder), log: log)
            await onItem(item, book)
            guard turn == layTurn else { return }
            ready = (item, made.map, cuts)
            guard isPlaying, !atOnce, let cuts else { return changeOver() }
            // At the start of a pause with room for it. Of a book that has none so long, any of them.
            let long = cuts.cuts.filter { $0.upperBound - $0.lowerBound > 0.4 }
            let times = (long.isEmpty ? cuts.cuts : long).map { NSValue(time: CMTime(seconds: pauses?.played($0.lowerBound) ?? $0.lowerBound, preferredTimescale: 600)) }
            // The player will not take an empty list.
            guard !times.isEmpty else { return changeOver() }
            waiting = player.addBoundaryTimeObserver(forTimes: times, queue: .main) { [weak self] in
                MainActor.assumeIsolated { self?.changeOver() }
            }
        }
    }

    /// Takes the layout that is ready, at the place the book is at.
    private func changeOver() {
        guard let (item, map, cuts) = ready, let book, loaded == book.id, !laying else { return }
        let here = moving == nil ? placeNow : place, chapterBefore = chapter
        // The chapter ended since the last look at the place: the timer stops here, and the change is made as it does.
        if isPlaying, moving == nil, sleepLength == .chapterEnd, chapterIndex(at: here, in: book.chapters) != chapterBefore {
            place = here
            return stopForSleep()
        }
        dropLayout()
        let turn = layTurn
        laying = true
        place = here
        pauses = map
        laidWithout = cuts
        if chapter != chapterBefore { showNowPlaying() }
        // The new one is silent until it is at its place, or its start would be heard.
        player.rate = 0
        player.replaceCurrentItem(with: item)
        SoundTap.changed(item, state: SoundState(sound: sound, evens: evens, louder: Settings.louder), log: log)
        Task {
            var at = here
            await player.seek(to: CMTime(seconds: map?.played(at) ?? at, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            // Moved meanwhile, it goes there.
            while player.currentItem === item, place != at {
                at = place
                await player.seek(to: CMTime(seconds: map?.played(at) ?? at, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            guard player.currentItem === item, self.book?.id == book.id, loaded == book.id else { return }
            laying = false
            // Paused meanwhile, it stays so.
            if wantsToPlay { player.playImmediately(atRate: Float(speed)) }
            statusChanged()
            // The switch was used meanwhile.
            if turn != layTurn { pausesChanged() }
        }
    }

    init(library: Library, places: PlaceStore, playLogs: PlayLogStore, log: EventLog) {
        self.library = library
        self.places = places
        self.playLogs = playLogs
        self.log = log
        shake = ShakeForSleep(log: log)
        Self.current = self
        shake.onShake = { [weak self] in self?.sleepOn() }
        ticking = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 2), queue: .main) { time in
            let seconds = time.seconds
            MainActor.assumeIsolated { Self.current?.reached(seconds) }
        }
        // The player reports this from its own queue, so the closure must not be tied to the main actor.
        watching = player.observe(\.timeControlStatus) { @Sendable _, _ in
            Task { @MainActor in Self.current?.statusChanged() }
        }
        listenToTheSystem()
        DetailedLog.shared.attach(player: player, log: log) { [weak self] in self?.pauses?.book($0) ?? $0 }
    }

    /// Opens a book, one at a time: of two asked for close together the last is opened, and nothing of the first plays or is saved under it.
    /// With `play` it plays once it is open, unless it is paused before that. Says whether it was opened now, and `onOpen` told.
    @discardableResult func open(_ book: Book, play: Bool = false) async -> Bool {
        var opened = false
        // Noted now, so a pause while it waits its turn is heeded.
        if play { wish.ask(book.id, now: .now) }
        await openings.run(book.id) { [self] in opened = await bring(book) }
        return opened
    }

    /// Stops and lets go of a book that is removed or changed, also when it is only being opened. Says whether it was.
    @discardableResult func close(_ id: UUID) async -> Bool {
        await openings.close(id) { [self] in
            wish.letGo(id)
            await letGo()
        }
    }

    /// Another book is chosen, and may have to be fetched first: one still being opened no longer plays by itself.
    func chosen(_ id: UUID) { wish.chosen(id) }

    /// Whether no book is open or being opened.
    var isFree: Bool { book == nil && openings.wanted == nil }
    /// Whether a book is open or being opened, so its files must stay.
    func holds(_ id: UUID) -> Bool { book?.id == id || openings.isWanted(id) }

    private func bring(_ book: Book) async -> Bool {
        if self.book?.id == book.id, loaded == book.id {
            if wish.taken(book.id) { play() }
            return false
        }
        if self.book != nil { halt() }
        // Stopping the one before is no pause: the Play that asked for this one still counts for the headphones.
        if let goesOnTo, goesOnTo.id == book.id, !goesOnTo.byItself { pressedForNext() }
        // From here a Play is for the new book: it waits, and never starts the one before again.
        loaded = nil
        wish.begins(book.id, now: .now)
        playLog.stopped(at: place, now: .now)
        endStretch()
        await save()
        // Everything the new book needs is read before any of the player's state changes. A save that runs during these
        // waits (a pause's, or the periodic one) then finds the old book with its own records and writes them to its own folder.
        let book = await onWillOpen(book)
        let saved = await places.placeToOpen(for: book.id)
        var kept = await playLogs.logToOpen(for: book.id)
        // A stretch left open when the app was last stopped ends where it was last seen.
        if let open = kept.open { kept.stopped(at: open.to, now: open.ended) }
        kept.prune(now: .now)
        let start = book.opening(at: saved.seconds)
        let record: Listened
        var writable = true
        switch SavedFile.read(Listened.self, from: library.folder(for: book.id).appending(path: Listened.fileName)) {
        case .kept(let read): record = read
        case let found:
            var first = Listened()
            first.firstOpen(at: start)
            record = first
            // What may still be there is not written over.
            writable = found == .missing
        }
        // Drawn away from the screen's own work: a large cover takes a moment.
        let coverFile = library.folder(for: book.id).appending(path: "cover.jpg")
        let cover = await Task.detached { CoverPicture.read(coverFile) }.value
        guard openings.isWanted(book.id) else { return false }
        // Nothing is heard again of the one before.
        onWillPause()
        // From here nothing waits until the book, its place and its records are all the new book's. The sound of the one before goes first.
        player.pause()
        player.replaceCurrentItem(with: nil)
        dropLayout()
        stopFinding()
        (laying, pauses, laidWithout) = (false, nil, nil)
        self.book = book
        place = start
        heard = saved.heard
        pausedAt = saved.saved
        movedAt = .distantPast
        playLog = kept
        listened = record
        listenedWritable = writable
        recordsFor = book.id
        replayStopped = nil
        jumps.forget()
        offerChanged()
        stretch = ListeningStretch()
        speed = book.speed ?? Settings.defaultSpeed
        toldNearEnd = false
        let goesOn = goesOnTo?.id == book.id, byItself = goesOn && goesOnTo?.byItself == true
        if !goesOn { sleep(nil) }
        artwork = cover.map { Self.artwork(UIImage(cgImage: $0)) }
        let cuts = Settings.shortenPauses ? PauseCuts.read(library.folder(for: book.id), files: book.files) : nil
        let made = await item(for: book, without: cuts)
        guard let item = made.item else { wish.clear(); onOpen(book); return true }
        item.audioTimePitchAlgorithm = .timeDomain
        sound = Settings.sounds.sound(for: book)
        soundScope = Settings.sounds.scope(for: book)
        await SoundTap.prepare(item, state: SoundState(sound: sound, evens: evens, louder: Settings.louder), log: log)
        await onItem(item, book)
        // Another was asked for while the files were put together: it is opened next.
        guard openings.isWanted(book.id) else { return false }
        player.replaceCurrentItem(with: item)
        pauses = made.map
        laidWithout = cuts
        await player.seek(to: CMTime(seconds: pauses?.played(place) ?? place, preferredTimescale: 600))
        // Only now: until it is at its place the player says it is at the start.
        loaded = book.id
        showNowPlaying()
        await log.write("book opened", ["place": String(Int(place))])
        onOpen(book)
        if wish.taken(book.id) { play(byItself: byItself) }
        pausesChanged()
        return true
    }

    /// iOS asks for the picture from a queue of its own, so this must not be tied to the main actor.
    private nonisolated static func artwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
    }

    /// Whether the volume is evened out for the open book: its own choice, else the switch for all books.
    private var evens: Bool { book?.evens(app: Settings.evenVolume) ?? Settings.evenVolume }

    /// "Even out the volume", "Louder" or the sound for all books was changed.
    func soundSettingsChanged() {
        if let book {
            sound = Settings.sounds.sound(for: book)
            soundScope = Settings.sounds.scope(for: book)
        }
        SoundTap.changed(player.currentItem, state: SoundState(sound: sound, evens: evens, louder: Settings.louder), log: log)
    }

    /// Chooses the sound for this book, its narrator or all books. It is heard at once. While a slider is
    /// being dragged it is not yet kept.
    func setSound(_ new: Sound, for scope: SoundScope, keep: Bool = true) {
        guard var book else { return }
        sound = new
        SoundTap.changed(player.currentItem, state: SoundState(sound: new, evens: evens, louder: Settings.louder), log: log)
        guard keep else { return }
        var choices = Settings.sounds
        choices.choose(new, for: scope, book: &book)
        Settings.sounds = choices
        self.book = book
        soundScope = choices.scope(for: book)
        let own = book.sound
        Task {
            await saving("book") { try await self.library.update(book.id) { $0.sound = own } }
            await log.write("sound", ["preset": new.preset.rawValue, "for": scope.rawValue])
            onChange()
        }
    }

    /// The size of the Mark button while the open book plays.
    var markButton: MarkButton { book?.markButton(app: Settings.markButton) ?? Settings.markButton }

    /// The listener's Show Cast switch for the open book, kept on the copy the player holds. The library is changed by the caller.
    func setShowCast(_ on: Bool?) {
        guard var book else { return }
        book.showCast = on
        self.book = book
    }

    /// The listener's choice of Mark button for the open book.
    func setMarkButton(_ size: MarkButton) {
        guard var book else { return }
        book.markButton = size
        self.book = book
        Task {
            await saving("book") { try await self.library.update(book.id) { $0.markButton = size } }
            await log.write("mark button", ["for": "book", "size": size.rawValue])
            onChange()
        }
    }

    /// The open book's text was added, taken away, or opened and closed on the playing screen.
    /// `why` names what asked, for the detailed log in development builds.
    func setText(_ file: BookTextFile?, readsAlong: Bool?, why: String = "text changed") {
        guard var book else { return }
        // Each time the words open or close in development builds, with what did it, since they have been found open after a lock.
        if DetailedLog.on.load(ordering: .relaxed), (book.readsAlong == true) != (readsAlong == true) {
            let fields = ["why": why, "place": String(format: "%.1f", place), "playing": isPlaying ? "yes" : "no"]
            Task { await log.write(readsAlong == true ? "words opened" : "words closed", fields) }
        }
        book.text = file
        book.readsAlong = readsAlong
        self.book = book
        Task {
            await saving("book") { try await self.library.update(book.id) { $0.text = file; $0.readsAlong = readsAlong } }
            onChange()
        }
    }

    /// "Even out the volume" for the open book alone: on, off, or nil for the switch for all books. It is heard at once.
    func setEvenVolume(_ own: Bool?) {
        guard var book else { return }
        book.evenVolume = own
        self.book = book
        SoundTap.changed(player.currentItem, state: SoundState(sound: sound, evens: evens, louder: Settings.louder), log: log)
        Task {
            await saving("book") { try await self.library.update(book.id) { $0.evenVolume = own } }
            await log.write("even volume", ["for": "book", "set": own.map { $0 ? "on" : "off" } ?? "as all books"])
            onChange()
        }
    }

    /// `byItself`: nobody pressed Play. The book goes on after a call or a mark, unless the sleep timer ran out meanwhile.
    func play(byItself: Bool = false) {
        // Play asked for before any book is open (the car or headphones, as the app starts again), or while its files are put together:
        // it plays once one is. Asked for with a book on the screen it is waited for, however long that takes.
        guard let book, loaded == book.id else {
            wish.ask(openings.wanted ?? book?.id, now: .now)
            Task { await log.write("play waits for the book") }
            return
        }
        if case .minutes = sleepLength, let left = sleepLeft, left <= 0 {
            // The listener is asleep by now: the book stays stopped, as it would have been.
            if byItself { stopForSleep(); return }
            // One that ran out while the book was paused has nothing left to stop.
            sleep(nil)
        }
        if !byItself { headphones.pressed(now: .now) }
        onWillPlay()
        cutOff = false
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            Task { await log.write("audio session failed", ["why": "\(error)"]) }
        }
        if !isPlaying, !wantsToPlay {
            let skipRestart = replayStopped.map { Date.now.timeIntervalSince($0) < Self.replayKeepsPlace } ?? false
            replayStopped = nil
            let steppedBack = Settings.restartEarlier && !skipRestart ? Date.now.timeIntervalSince(pausedAt) : nil
            let start = book.playPlace(from: place, pausedFor: steppedBack)
            if start < place { move(to: start, why: book.isAtEnd(place) ? "from the start" : "restart earlier") }
            // Soon after the sleep timer stopped the book the same timer starts again, and at night whenever play is pressed, if that was chosen.
            if sleepLength == nil, sleepsAgain(now: .now, stopped: sleepStopped, atNight: Settings.sleepAtNight, hours: Settings.nightHours,
                                               turnedOff: Settings.sleepTurnedOff, byItself: byItself, car: inCar) {
                sleep(lastSleep ?? .minutes(Settings.sleepDefault))
            }
        }
        // Also after a call, where the app asked for the play itself.
        if !isPlaying { byHand = !byItself }
        shake.stop()
        wantsToPlay = true
        player.volume = 1
        player.playImmediately(atRate: Float(speed))
        let from = place
        Task {
            await saving("book") { try await self.library.update(book.id) { $0.played(from: from) } }
            onChange()
        }
    }

    func pause() {
        wish.clear()
        halt()
    }

    /// Stops what is heard. A press of play for a book that is still to open is not taken back.
    private func halt() {
        onWillPause()
        headphones.paused()
        goingOn?.cancel()
        wantsToPlay = false
        cutOff = false
        shake.stop()
        player.pause()
    }

    /// Play was pressed for the next book, which is still to open. The press counts for the headphones all the same.
    func pressedForNext() { headphones.pressed(now: .now) }

    /// The headphones went, by the system's word. That may be old news: see `HeadphonesBack`.
    private func headphonesGone() -> HeadphonesBack.Answer {
        var kept = headphones
        let answer = kept.gone(now: .now, private: Self.heardAlone)
        if answer == .playOn { goOn() } else { pause() }
        headphones = kept
        return answer
    }

    /// Plays on now the headphones are back. The system may stop the player once more while it moves the sound over, so this looks again.
    private func goOn() {
        goingOn?.cancel()
        goingOn = Task { [weak self] in
            for wait in [0.3, 0.7, 1.0] {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, let self, Self.heardAlone else { return }
                // The Play that brought them back may have been for the next book.
                if !isPlaying, !onGoOn() { play(byItself: true) }
            }
        }
    }

    /// Whether the sound goes to headphones or the car, and not aloud from the phone.
    private static var heardAlone: Bool {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType)
        let alone: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio, .carAudio]
        return !outputs.isEmpty && outputs.allSatisfy(alone.contains)
    }

    func toggle() { isPlaying ? pause() : play() }

    private func letGo() async {
        halt()
        playLog.stopped(at: place, now: .now)
        endStretch()
        await save()
        book = nil
        loaded = nil
        place = 0
        dropLayout()
        stopFinding()
        (laying, pauses, laidWithout) = (false, nil, nil)
        onOpen(nil)
        player.replaceCurrentItem(with: nil)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    /// The skip lengths were changed in Settings.
    func settingsChanged() {
        let remote = MPRemoteCommandCenter.shared()
        remote.skipForwardCommand.preferredIntervals = [NSNumber(value: Settings.skipForward)]
        remote.skipBackwardCommand.preferredIntervals = [NSNumber(value: Settings.skipBack)]
    }

    /// The short skips never leave a way back, whatever their length.
    func skip(_ seconds: Double, why: String = "skip") {
        if onWillSkip() { return }
        seek(to: place + seconds, remember: false, why: why)
    }

    /// `why` names what asked for the jump, for the detailed log.
    func seek(to seconds: Double, remember: Bool = true, why: String = "unknown") {
        guard let book else { return }
        onWillJump()
        let target = book.opening(at: max(0, seconds))
        if remember {
            jumps.moved(from: place, to: target, at: .now)
            offerChanged()
            playLog.jumped(from: place, to: target, now: .now, playing: isPlaying, car: inCar)
        }
        move(to: target, why: why)
        if !isPlaying { movedAt = .now }
        // After the move, so a stretch left playing on is gone back to from where it was last touched.
        touched()
        Task { await save() }
    }

    /// Returns to the place before the last big jump, or forward again after doing so.
    func takeWayBack() {
        onWillJump()
        guard let target = jumps.take(from: place, at: .now) else { return offerChanged() }
        offerChanged()
        playLog.jumped(from: place, to: target, now: .now, playing: isPlaying, car: inCar)
        move(to: target, why: "way back")
        touched()
        Task { await save() }
    }

    /// Goes back to a place from the log. The move is logged too, and the way forward is offered for ten seconds.
    func go(to visit: Visit) {
        guard let book else { return }
        onWillJump()
        let target = book.opening(at: max(0, visit.target))
        playLog.jumped(from: place, to: target, now: .now, playing: isPlaying, car: inCar)
        jumps.went(from: place, to: target, at: .now)
        offerChanged()
        move(to: target, why: "where you've been")
        touched()
        Task { await save() }
    }

    /// Plays from a place chosen on the morning card, exactly there: the time away takes nothing off. The way forward is offered.
    func play(from seconds: Double) {
        guard let book else { return }
        onWillJump()
        let target = book.opening(at: max(0, seconds))
        playLog.jumped(from: place, to: target, now: .now, playing: isPlaying, car: inCar)
        jumps.went(from: place, to: target, at: .now)
        offerChanged()
        move(to: target, why: "morning")
        replayStopped = .now
        play()
    }

    /// The listener did something while the book played, so it was not left playing on its own.
    func touched() { playLog.touched(at: place, now: .now) }

    /// Playing through the car.
    var inCar: Bool { AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .carAudio } }

    private func offerChanged() {
        jumps.lasts = UIAccessibility.isVoiceOverRunning ? Jumps.spoken : Jumps.usual
        wayBack = jumps.offer(at: .now)
        fading?.cancel()
        guard wayBack != nil else { return }
        fading = Task { [weak self, lasts = jumps.lasts] in
            try? await Task.sleep(for: .seconds(lasts))
            guard !Task.isCancelled, let self else { return }
            self.wayBack = self.jumps.offer(at: .now)
        }
    }

    func nextChapter() {
        if onWillSkip() { return }
        guard let book, chapter + 1 < book.chapters.count else { return }
        seek(to: book.chapters[chapter + 1].start, why: "next chapter")
    }

    func previousChapter() {
        if onWillSkip() { return }
        guard let book else { return }
        // Within the first seconds of a chapter, go to the one before.
        seek(to: place - chapterStart < 3 && chapter > 0 ? book.chapters[chapter - 1].start : chapterStart, why: "previous chapter")
    }

    func setSpeed(_ new: Double, forAllBooks: Bool) {
        guard let book else { return }
        speed = min(3.5, max(0.5, (new * 20).rounded() / 20))
        touched()
        if isPlaying { player.rate = Float(speed) }
        onSpeed(speed)
        if forAllBooks { Settings.defaultSpeed = speed }
        let speed = speed
        Task {
            await saving("book") { try await self.library.update(book.id) { $0.speed = speed } }
            onChange()
        }
        showNowPlaying()
    }

    /// `remembered` is whether it is the one that starts again at night.
    func sleep(_ length: SleepLength?, remembered: Bool = true) {
        sleepLength = length
        touched()
        player.volume = 1
        switch length {
        case .minutes(let minutes): sleepEnds = .now.addingTimeInterval(Double(minutes) * 60)
        case .chapterEnd, nil: sleepEnds = nil
        }
        if length != nil {
            if remembered { lastSleep = length }
            Settings.sleepTurnedOff = nil
        }
        shake.stop()
    }

    /// The listener turned the timer off: it does not start by itself again this night.
    func turnSleepOff() {
        sleep(nil)
        Settings.sleepTurnedOff = .now
    }

    /// A shake: the same timer again, and the book with it if the timer had stopped it.
    private func sleepOn() {
        guard isPlaying else { return play() }
        // Within a chapter's last moments its end is no longer time to fall asleep in.
        let chapter = sleepLength == .chapterEnd
        sleep(chapter ? .minutes(Settings.sleepDefault) : lastSleep ?? .minutes(Settings.sleepDefault), remembered: !chapter)
    }

    /// "15 minutes", as the timer last was.
    var lastSleepWords: String {
        if case .minutes(let minutes) = lastSleep ?? .minutes(Settings.sleepDefault) { "\(minutes) minutes" } else { "chapter" }
    }

    /// Seconds until the sleep timer stops the book, if it is on.
    var sleepLeft: Double? {
        switch sleepLength {
        case .minutes: sleepEnds.map { $0.timeIntervalSinceNow }
        case .chapterEnd: (chapterEnd - place) / speed
        case nil: nil
        }
    }

    func save() async {
        // Only the records that are this book's: never another book's, should a save come between a book and its records.
        guard let book, recordsFor == book.id else { return }
        // All taken before the first wait, so a book opened meanwhile never gets this one's.
        playLog.prune(now: .now)
        saveTurn += 1
        let turn = saveTurn, kept = playLog, record = listened, writable = listenedWritable
        let now = Place(seconds: place, heard: heard, saved: isPlaying ? .now : max(pausedAt, movedAt))
        let file = library.folder(for: book.id).appending(path: Listened.fileName)
        // The place first: it is what the listener would miss most.
        await saving("place") { try await self.places.save(now, for: book.id) }
        if writable { await saving("listened") { try await self.listenedStore.save(record, to: file, turn: turn) } }
        await saving("play log") { try await self.playLogs.save(kept, for: book.id) }
    }

    /// Saves something, and logs it when that fails.
    private func saving(_ what: String, _ save: () async throws -> Void) async {
        do {
            try await save()
            notSaved.remove(what)
        } catch {
            guard notSaved.insert(what).inserted else { return }
            // Without the path, which names nothing the log needs.
            let why = error as NSError
            await log.write("not saved", ["what": what, "why": "\(why.domain) \(why.code)"])
        }
    }

    /// Counts the stretch played so far and ends it. A jump or skip ends one; what it passes over is never added.
    private func endStretch() {
        if let span = stretch.end(at: place, speed: speed) { listened.add(from: span.lowerBound, to: span.upperBound) }
    }

    private func move(to seconds: Double, why: String) {
        // Every jump in development builds, with what asked for it, so a lost place can always be explained.
        if DetailedLog.on.load(ordering: .relaxed) {
            let fields = ["from": String(format: "%.1f", place), "to": String(format: "%.1f", seconds), "why": why, "playing": isPlaying ? "yes" : "no"]
            Task { await log.write("jumped", fields) }
        }
        endStretch()
        place = seconds
        if isPlaying { stretch.begin(at: seconds) }
        moves += 1
        moving = .now
        let move = moves
        player.seek(to: CMTime(seconds: pauses?.played(seconds) ?? seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { @Sendable [weak self] _ in
            Task { @MainActor in if self?.moves == move { self?.moving = nil } }
        }
        showNowPlaying()
    }

    private func reached(_ played: Double) {
        // A last word of the book before is not a place in this one.
        guard isPlaying, played.isFinite, !laying, let book, loaded == book.id else { return }
        let seconds = pauses?.book(played) ?? played
        // On its way to another place. Not for long, should the player never say it is there.
        if let began = moving, Date.now.timeIntervalSince(began) < 3 { return }
        let chapterBefore = chapter
        // Of a pause that was shortened. It counts as heard.
        let leftOut = pauses.map { max(0, seconds - place - ($0.played(seconds) - $0.played(place))) } ?? 0
        untold += leftOut
        place = seconds
        hear(seconds, in: &heard, leftOut: leftOut)
        playLog.reached(seconds, now: .now)
        if let span = stretch.reached(seconds, speed: speed, leftOut: leftOut) { listened.add(from: span.lowerBound, to: span.upperBound) }
        layFound()
        if saves.isDue(at: .now) { Task { await save() } }
        if chapter != chapterBefore {
            // The chapter-end timer stops at the join, not a moment into the next chapter.
            if sleepLength == .chapterEnd { stopForSleep(); return }
            showNowPlaying()
        }
        if let left = sleepLeft, sleepLength != nil {
            player.volume = Float(sleepVolume(secondsLeft: left))
            // Skipped back out of the last moments, there is nothing to shake for.
            if left < sleepFade { shake.fading() } else { shake.stop() }
            if left <= 0 { stopForSleep() }
        }
        if !toldNearEnd, (book.duration - seconds) / speed < PlayingOn.ahead {
            toldNearEnd = true
            onNearEnd(book)
        }
        if book.isOver(at: seconds) { finish(); return }
        // The lock screen counts on by itself, so it is put right now and then.
        if untold > 2 { showNowPlaying() }
    }

    private func stopForSleep() {
        playLog.timerStops()
        pause()
        player.volume = 1
        sleepStopped = .now
        sleepLength = nil
        sleepEnds = nil
        shake.stoppedTheBook()
        Task { await log.write("sleep timer stopped the book") }
    }

    private func finish() {
        guard let book else { return }
        pause()
        Task {
            await saving("book") { try await self.library.update(book.id) { $0.setFinished(true) } }
            await log.write("book finished")
            onChange()
            onFinish(book)
        }
    }

    private func statusChanged() {
        guard !laying else { return }
        let now = player.timeControlStatus != .paused
        guard now != isPlaying else { return }
        isPlaying = now
        if now {
            wantsToPlay = true
            playLog.started(at: place, now: .now, car: inCar, byHand: byHand)
            stretch.begin(at: place)
        } else {
            stopped = .now
            pausedAt = .now
            playLog.stopped(at: place, now: .now)
            endStretch()
        }
        showNowPlaying()
        Task {
            await save()
            await log.write(now ? "play" : "pause", ["place": String(format: "%.1f", place)])
        }
        now ? onPlay() : onPause()
        // Nobody hears it now.
        if !now { changeOver(); layFound() }
    }

    private func showNowPlaying() {
        untold = 0
        guard let book else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: book.title,
            MPMediaItemPropertyArtist: chapterTitle,
            MPMediaItemPropertyAlbumTitle: book.author,
            MPMediaItemPropertyPlaybackDuration: chapterEnd - chapterStart,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: place - chapterStart,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? speed : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: speed,
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        if let announces {
            info = [MPMediaItemPropertyTitle: announces.title, MPMediaItemPropertyArtist: "Next", MPMediaItemPropertyAlbumTitle: announces.author,
                    MPMediaItemPropertyPlaybackDuration: PlayingOn.wait, MPNowPlayingInfoPropertyElapsedPlaybackTime: 0.0, MPNowPlayingInfoPropertyPlaybackRate: 1.0]
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// The place bar outside the app can be dragged only in the car.
    static func carConnected(_ connected: Bool) {
        carIsConnected = connected
        MPRemoteCommandCenter.shared().changePlaybackPositionCommand.isEnabled = connected
    }
    private static var carIsConnected = false
    private static var listens = false

    /// Once only: everything here goes to the current player, so a second one made would have each press done twice.
    private func listenToTheSystem() {
        guard !Self.listens else { return }
        Self.listens = true
        let remote = MPRemoteCommandCenter.shared(), log = log
        func on(_ command: MPRemoteCommand, _ name: String, _ action: @escaping @MainActor @Sendable (BookPlayer, Date) -> Void) {
            command.addTarget { @Sendable _ in
                let pressed = Date.now
                Task { @MainActor in
                    if let player = Self.current { action(player, pressed) }
                    await log.write("remote", ["command": name])
                }
                return .success
            }
        }
        on(remote.playCommand, "play") { player, _ in if !player.onRemotePlay(.play) { player.play() } }
        on(remote.pauseCommand, "pause") { player, _ in player.pause() }
        on(remote.togglePlayPauseCommand, "toggle") { player, _ in if !player.onRemotePlay(.toggle) { player.toggle() } }
        on(remote.nextTrackCommand, "next") { $0.onNextTrack($1) }
        on(remote.previousTrackCommand, "previous") { player, _ in
            if headsetPress(forward: false, marks: false, skips: Settings.headsetSkips, carPlay: player.inCar) == .skip {
                player.skip(-Settings.skipBack, why: "headset previous")
            } else { player.previousChapter() }
        }
        on(remote.skipForwardCommand, "forward") { player, _ in player.skip(Settings.skipForward, why: "remote forward") }
        on(remote.skipBackwardCommand, "back") { player, _ in player.skip(-Settings.skipBack, why: "remote back") }
        settingsChanged()
        // A bar dragged on the phone's lock screen once moved a paused book hours back without the listener knowing.
        // iOS sends the car's bar and the lock screen's the same way, so dragging is allowed only while CarPlay is connected.
        remote.changePlaybackPositionCommand.addTarget { @Sendable event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor in
                if let player = Self.current { player.seek(to: player.chapterStart + position, why: "car bar") }
            }
            return .success
        }
        // The car may have connected before the player was made.
        remote.changePlaybackPositionCommand.isEnabled = Self.carIsConnected

        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            let began = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            let resume = !began && options.contains(.shouldResume)
            Task { @MainActor in
                guard let player = Self.current else { return }
                // Only a book the call cut off should start again.
                if began {
                    player.headphones.interrupted(now: .now)
                    player.cutOff = player.wantsToPlay && (player.isPlaying || player.stopped.timeIntervalSinceNow > -3)
                    // From here a Play is a new one, which goes back a little as after any pause.
                    player.wantsToPlay = false
                }
                let cutOff = player.cutOff
                if resume, cutOff {
                    // Started again by itself it goes on where the call cut it off.
                    player.wantsToPlay = true
                    player.play(byItself: true)
                }
                if !began { player.cutOff = false }
                await log.write(began ? "interrupted" : "interruption over", ["resume": resume ? "yes" : "no", "wasPlaying": cutOff ? "yes" : "no"])
            }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { note in
            let unplugged = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            Task { @MainActor in
                guard let player = Self.current else { return }
                if unplugged {
                    let answer = player.headphonesGone()
                    await log.write("headphones gone", ["then": answer == .playOn ? "played on, they are back" : "paused"])
                } else if player.headphones.routeChanged(now: .now, private: Self.heardAlone) {
                    player.goOn()
                    await log.write("headphones back")
                }
            }
        }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in await Self.current?.save() }
        }
    }
}
