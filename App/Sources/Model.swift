import GleemanKit
import SwiftUI
import UIKit

/// The few things the listener can set. Kept in UserDefaults.
@MainActor enum Settings {
    private static let saved = UserDefaults.standard

    static func register() {
        saved.register(defaults: ["skipBack": 30.0, "skipForward": 30.0, "defaultSpeed": 1.0, "restartEarlier": true, "markLength": 30.0, "markSound": true, "nextTrackMarks": false, "headsetSkips": false, "wholeBookLine": false, "readAlongButton": true, "captionsOn": false, "shortenPauses": false, "sleepAtNight": false, "nightHours": NightHours.usual.saved, "shakeForSleep": true, "lockScreenMark": true, "sleepDefault": 30, "evenVolume": false, "louder": false, "markButton": "large", "keepStarted": true, "freeFinished": true,
                                    "weekGoalHours": 7.0, "yearGoalBooks": 30, "showGoals": true, "showBadges": true, "goalNote": false,
                                    "listeningCard": true, "quill": true, "quillName": "Quill"])
    }

    static var skipBack: Double { saved.double(forKey: "skipBack") }
    static var skipForward: Double { saved.double(forKey: "skipForward") }
    static var defaultSpeed: Double {
        get { saved.double(forKey: "defaultSpeed") }
        set { saved.set(newValue, forKey: "defaultSpeed") }
    }
    /// Book maps show, and the people in a book are looked for. Changed through `Model.setBookMaps`.
    static var bookMaps: Bool {
        get { saved.object(forKey: "bookMaps") as? Bool ?? true }
        set { saved.set(newValue, forKey: "bookMaps") }
    }
    /// Books listened to while maps were off, whose people are still to be looked for.
    static var mapsBehind: Set<UUID> {
        get { Set((saved.stringArray(forKey: "mapsBehind") ?? []).compactMap(UUID.init)) }
        set { saved.set(newValue.map(\.uuidString), forKey: "mapsBehind") }
    }
    static var restartEarlier: Bool { saved.bool(forKey: "restartEarlier") }
    static var markLength: Double { saved.double(forKey: "markLength") }
    static var markSound: Bool { saved.bool(forKey: "markSound") }
    static var nextTrackMarks: Bool { saved.bool(forKey: "nextTrackMarks") }
    /// Next and previous on headphones skip seconds instead of changing chapter.
    static var headsetSkips: Bool { saved.bool(forKey: "headsetSkips") }
    /// Gleeman's panel, with Mark, on the lock screen and in the Dynamic Island.
    static var lockScreenMark: Bool { saved.bool(forKey: "lockScreenMark") }
    /// The detailed log: on in development builds unless switched off, and never in an App Store build.
    #if DEBUG
    static var detailedLog: Bool {
        get { !saved.bool(forKey: "detailedLogOff") }
        set { saved.set(!newValue, forKey: "detailedLogOff") }
    }
    #else
    static let detailedLog = false
    #endif
    static var sleepDefault: Int { saved.integer(forKey: "sleepDefault") }
    /// Pressing play at night starts the last timer again.
    static var sleepAtNight: Bool { saved.bool(forKey: "sleepAtNight") }
    static var nightHours: NightHours { NightHours(saved: saved.string(forKey: "nightHours") ?? "") }
    static var shortenPauses: Bool { saved.bool(forKey: "shortenPauses") }
    /// The line being read shows over the cover. It goes with the Read along button, which is beside its own.
    static var showsCaptions: Bool { saved.bool(forKey: "captionsOn") && saved.bool(forKey: "readAlongButton") }
    static var shakeForSleep: Bool { saved.bool(forKey: "shakeForSleep") }
    /// The last timer started: minutes, or 0 for the end of the chapter.
    static var lastSleep: SleepLength? {
        get { (saved.object(forKey: "lastSleep") as? Int).map { $0 > 0 ? .minutes($0) : .chapterEnd } }
        set { if case .minutes(let minutes) = newValue { saved.set(minutes, forKey: "lastSleep") } else { saved.set(newValue == nil ? nil : 0, forKey: "lastSleep") } }
    }
    /// When the listener last turned a timer off, until one is started again.
    static var sleepTurnedOff: Date? {
        get { saved.object(forKey: "sleepTurnedOff") as? Date }
        set { saved.set(newValue, forKey: "sleepTurnedOff") }
    }
    /// What happens when a book has played to its end.
    static var whenBookEnds: WhenBookEnds { WhenBookEnds(saved: saved.string(forKey: "whenBookEnds")) }
    static var evenVolume: Bool { saved.bool(forKey: "evenVolume") }
    static var louder: Bool { saved.bool(forKey: "louder") }
    /// The size of the Mark button for a book with no choice of its own.
    static var markButton: MarkButton { MarkButton(saved: saved.string(forKey: "markButton")) }
    /// A linked book is copied to this phone when it is started.
    static var keepStarted: Bool { saved.bool(forKey: "keepStarted") }
    /// A linked book's copy is freed when the book is finished.
    static var freeFinished: Bool { saved.bool(forKey: "freeFinished") }
    /// The sounds chosen for all books and for narrators.
    static var sounds: SoundChoices {
        get { saved.data(forKey: "sounds").flatMap { try? JSONDecoder().decode(SoundChoices.self, from: $0) } ?? SoundChoices() }
        set { saved.set(try? JSONEncoder().encode(newValue), forKey: "sounds") }
    }
    /// When each book's comeback card was put away, so it stays away for the rest of that break.
    static var cardDismissals: CardDismissals {
        get { saved.data(forKey: "cardDismissedAt").flatMap { try? JSONDecoder().decode(CardDismissals.self, from: $0) } ?? CardDismissals() }
        set { saved.set(try? JSONEncoder().encode(newValue), forKey: "cardDismissedAt") }
    }
}

/// Everything the screens share: the library, the player and the marks.
@MainActor @Observable final class Model {
    /// Nil if the library file is there and cannot be read. Nothing is overwritten in that case.
    static let shared: Model? = try? Model()
    static var root: URL { URL.applicationSupportDirectory.appending(path: "Gleeman") }

    let library: Library
    let places: PlaceStore
    let playLogs: PlayLogStore
    let marks: MarkStore
    let log: EventLog
    let player: BookPlayer
    let activity = LiveActivity()
    /// The free replay of the end of the last session, on a playhead of its own.
    let previously = Previously()
    /// What the open book's comeback card and Where Was I? show, made when its cover appears.
    let comeback = Comeback()
    /// The time listened, goals and badges.
    let stats: Stats
    /// When to ask for a rating.
    let rating = Rating()
    /// What has been added to the app; nothing, in the open app.
    let extensions = AppExtensions()
    @ObservationIgnored private(set) var marking: Marking!
    @ObservationIgnored private(set) var readAlong: ReadAlong!
    @ObservationIgnored private(set) var playingOn: PlayingOn!

    private(set) var books: [Book] = []
    /// False until the library has been read once, so the empty screen is not shown by mistake.
    private(set) var loaded = false
    /// The marks of the open book, for the progress line and the count.
    private(set) var openMarks: [Mark] = []
    /// Every book's marks, the newest made first: for the Library's Marks card and the list of all marks.
    private(set) var allMarks: [Mark] = []
    /// When the last mark was made, so the button can say so for a moment.
    var justMarked: Date? {
        didSet {
            guard let stamp = justMarked else { return }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                if self?.justMarked == stamp { self?.justMarked = nil }
            }
        }
    }
    /// True for two seconds after a mark, while the button says so.
    var marked: Bool { justMarked != nil }
    /// The books of which it was said that some of their files cannot be read.
    @ObservationIgnored private var toldUnread: Set<UUID> = []
    /// A message for the listener about a file that could not be added.
    var importProblem: (title: String, message: String)? { didSet { if importProblem != nil { rating.notThisVisit() } } }
    /// A map someone sent, opened and not yet answered.
    var openedMap: OpenedMap?
    /// Goes up when a sent map is taken into use, maps are turned on or off, or the people of a book that was behind or had an old map are found, so a
    /// page showing a book reads it again.
    var mapsUsed = 0
    /// Whether book maps show at all: the switch in Settings.
    private(set) var bookMaps = Settings.bookMaps
    /// Something to tell the listener about marks that were sent, or could not be.
    var sendNotice: (title: String, message: String)? { didSet { if sendNotice != nil { rating.notThisVisit() } } }
    /// The book that has just played to its end, while the cover screen says so.
    var justFinished: UUID?
    /// The iPhone's own Closed Captions setting. With it on, a book's words show by themselves until the listener closes them.
    private(set) var captions = UIAccessibility.isClosedCaptioningEnabled
    /// The book whose text is being added or looked at.
    var textSheet: UUID?
    /// Whether the cover screen is up.
    var showingCover = false
    /// A first mark whose sheet is still to show, once its words are in and the app is open.
    var firstMark: UUID?
    /// True once the app has opened the last book played for itself at launch.
    private(set) var launched = false
    /// The book the app opens for itself at launch, until that opening has been told of: it is not the listener's doing.
    @ObservationIgnored var launchOpen: UUID?
    /// Each book's book rule for Cast, from its story; a book with no story yet has nil. Read once, and again when a story is made.
    /// Books no longer here whose marks or map were kept.
    private(set) var removed: [RemovedBook] = []
    private(set) var castKinds: [UUID: CastShown?] = [:]
    /// Seconds into each book, for the library's rings and shelf.
    private(set) var progress: [UUID: Double] = [:]
    /// The folders the listener linked.
    private(set) var folders: [LinkedFolder] = []
    /// Linked books whose file is not on this phone.
    private(set) var away: Set<UUID> = []
    /// Linked books being copied to this phone now.
    var fetching: Set<UUID> = []
    /// Those of them that are here and are copied again, beside the files they play from.
    @ObservationIgnored var refetching: Set<UUID> = []
    /// Books that came and cannot be played. They are not fetched by themselves again, only when asked for.
    @ObservationIgnored var unplayable: Set<UUID> = []
    /// Books asked for ahead of listening that have not arrived yet, in the order asked.
    var queue: [UUID] = []
    /// How much of a book being fetched has arrived, from 0 to 1, where that is known.
    var arrived: [UUID: Double] = [:]
    /// Why nothing that is asked for is moving, when nothing is.
    var held: String?
    /// How many books this run of fetching was asked for, and how many have arrived.
    var batch = (total: 0, done: 0)
    @ObservationIgnored var fetchTasks: [UUID: Task<Void, Never>] = [:]
    /// Books that could not be fetched just now, with why, and when to try again.
    @ObservationIgnored var fetchWaits: [UUID: (why: String, until: Date)] = [:]
    /// How many times running a book could not be reached, so each wait before trying again is longer.
    @ObservationIgnored var fetchTries: [UUID: Int] = [:]
    @ObservationIgnored var retrying: Task<Void, Never>?
    /// Books being fetched without having been asked for, which say nothing if they fail.
    @ObservationIgnored var quietFetches: Set<UUID> = []
    /// Books whose fetching was stopped, until one is fetched again: whoever was waiting for it fetches it.
    @ObservationIgnored var stoppedFetches: Set<UUID> = []
    /// The size of each linked book's file, as last seen in its folder.
    @ObservationIgnored var sizes: [UUID: Int64] = [:]
    @ObservationIgnored var syncing = false
    /// True while books are joined or split. One at a time: a second would work on books the first has replaced.
    @ObservationIgnored var remaking = false
    /// The book the listener last asked for, so a slow fetch does not open over a later choice.
    @ObservationIgnored private(set) var asked: UUID?
    /// Files that could not be added for want of room, and all that could not be added for now, room or not.
    @ObservationIgnored private(set) var noRoom: Set<URL> = []
    @ObservationIgnored private var later: Set<URL> = []
    /// Those the listener was told of. They are tried at every return to the app, and that is said once.
    @ObservationIgnored private var saidLater: Set<URL> = []

    /// Whether the listener knows of these already. One they add themselves is always answered.
    private func toldLater(_ urls: [URL], again: Bool) -> Bool {
        defer { saidLater.formUnion(urls) }
        return again && saidLater.isSuperset(of: urls)
    }
    /// False on a phone, or for a language, that cannot turn speech into words.
    var canTranscribe = false
    /// The speed a book plays at: the open book's as it is now, any other's as it was left.
    func speed(of book: Book) -> Double { player.book?.id == book.id ? player.speed : book.speed ?? Settings.defaultSpeed }

    /// Books that do not sound like English. Speech is turned into text in English only for now, so none is made for them.
    /// Two pieces of the book in a row must sound unlike English: one can be music, credits or a quotation.
    private(set) var notEnglish: Set<UUID> = Set((UserDefaults.standard.stringArray(forKey: "notEnglish") ?? []).compactMap(UUID.init))
    @ObservationIgnored private var notEnglishDoubts: Set<UUID> = Set((UserDefaults.standard.stringArray(forKey: "notEnglishDoubts") ?? []).compactMap(UUID.init))
    /// What a piece of the book sounded like: English clears any doubt, not English twice in a row leaves the book.
    func heard(english: Bool?, in book: UUID) {
        guard let english else { return }
        if english { notEnglishDoubts.remove(book) }
        else if notEnglishDoubts.contains(book) { notEnglishDoubts.remove(book); notEnglish.insert(book) }
        else { notEnglishDoubts.insert(book) }
        keepEnglish()
    }
    /// The listener says to try the book again.
    func tryEnglishAgain(_ book: UUID) {
        notEnglish.remove(book)
        notEnglishDoubts.remove(book)
        keepEnglish()
    }
    private func keepEnglish() {
        UserDefaults.standard.set(notEnglish.map(\.uuidString), forKey: "notEnglish")
        UserDefaults.standard.set(notEnglishDoubts.map(\.uuidString), forKey: "notEnglishDoubts")
    }
    /// True once the phone has said whether it can, at launch. Until then `canTranscribe` is false only for want of an answer.
    private(set) var transcriberKnown = false

    /// The phone has said whether it can turn speech into words: what was waiting on that begins.
    func transcriberChecked() {
        guard !transcriberKnown else { return }
        transcriberKnown = true
        WordsFromAudio.shared.transcriberKnown(self)
    }
    /// The pictures last drawn, up to about 150 MB of them; iOS empties it when the phone needs the memory. A whole library's
    /// covers kept for good, each large enough for the whole screen, once took all there was.
    @ObservationIgnored private let covers = {
        let covers = NSCache<NSString, UIImage>()
        covers.totalCostLimit = 150_000_000
        return covers
    }()
    /// Changes when a cover may have: for what keeps pictures made of them.
    @ObservationIgnored private(set) var coversChanged = 0
    @ObservationIgnored private var noCover: Set<UUID> = []
    @ObservationIgnored private var looks: [UUID: Look] = [:]
    @ObservationIgnored private var takingIn = false
    @ObservationIgnored private var refused = Set(UserDefaults.standard.stringArray(forKey: "refusedFiles") ?? [])

    private init() throws {
        Settings.register()
        let root = Self.root
        library = try Library(folder: root)
        places = PlaceStore(folder: root)
        marks = MarkStore(folder: root)
        log = EventLog(file: root.appending(path: "events.jsonl")) { await phoneState() }
        playLogs = PlayLogStore(folder: root)
        player = BookPlayer(library: library, places: places, playLogs: playLogs, log: log)
        stats = Stats(folder: root)
        marking = Marking(model: self)
        readAlong = ReadAlong(model: self)
        playingOn = PlayingOn(model: self)
        installExtensions(into: extensions)
        player.onItem = { [extensions] item, book in for prepare in extensions.onItem { await prepare(item, book) } }
    }

    func start() {
        // Before any screen can offer one of them.
        clearOutbox()
        MarkIntent.run = { [weak self] source, pressed in await self?.marking.mark(from: source, pressed: pressed) ?? true }
        player.onWillPlay = { [weak self] in
            self?.playingOn.forget()
            self?.previously.stop()
            MarkPlayer.quiet()
        }
        player.onWillPause = { [weak self] in
            self?.playingOn.stay(why: "pause")
            self?.previously.stop()
            MarkPlayer.quiet()
        }
        let stopReplay = { [weak self] in
            guard let previously = self?.previously, previously.playing || previously.preparing else { return false }
            previously.stop()
            return true
        }
        // A press while a mark or Previously is heard stops that, and does not start the book.
        player.onRemotePlay = { [weak self] press in MarkPlayer.quiet() || stopReplay() || self?.playingOn.pressed(press) == true }
        player.onWillSkip = { MarkPlayer.quiet() || stopReplay() }
        player.onGoOn = { [weak self] in self?.playingOn.pressed(.play) == true }
        player.onNearEnd = { [weak self] in self?.playingOn.nearEnd($0) }
        player.onWillJump = { [weak self] in
            self?.playingOn.stay(why: "moved")
            self?.previously.stop()
            MarkPlayer.giveWay()
        }
        previously.onFinish = { [weak self] book, range in self?.comeback.replayed(book, range) }
        player.onPlay = { [weak self] in
            self?.justFinished = nil
            if let book = self?.player.book { self?.stats.started(book.id, speed: self?.player.speed); self?.comeback.played(book.id) }
            if let self { WordsFromAudio.shared.played(self) }
            Task { await self?.activity.show(why: "play") }
        }
        player.onSpeed = { [weak self] in self?.stats.speed(now: $0) }
        NotificationCenter.default.addObserver(forName: UIAccessibility.closedCaptioningStatusDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.captions = UIAccessibility.isClosedCaptioningEnabled
                if self.captions { WordsFromAudio.shared.wordsOpened(self) }
            }
        }
        player.onPause = { [weak self] in
            self?.stats.stopped()
            Task { await self?.activity.paused() }
            // The app may be stopped while the book is.
            if let self { Task { await WordsFromAudio.shared.flushAll(self) } }
        }
        player.onNextTrack = { [weak self] pressed in
            guard let self else { return }
            switch headsetPress(forward: true, marks: Settings.nextTrackMarks, skips: Settings.headsetSkips, carPlay: self.player.inCar) {
            case .mark: Task { await self.marking.mark(from: .headphones, pressed: pressed) }
            case .skip: self.player.skip(Settings.skipForward, why: "headset next")
            case .chapter: self.player.nextChapter()
            }
        }
        player.onChange = { [weak self] in Task { await self?.refresh() } }
        player.onFinish = { [weak self] book in
            self?.justFinished = book.id
            self?.rating.heardOut(book)
            self?.stats.flush()
            self?.playingOn.finished(book)
        }
        player.onWillOpen = { [weak self] book in await self?.withChapters(book) ?? book }
        player.onUnread = { [weak self] book, files, none in
            // Said once, not each time the book is opened. Under another message it would not be seen: then the next time.
            guard let self, importProblem == nil, toldUnread.insert(book.id).inserted else { return }
            let names = "\u{201C}\(files[0])\u{201D}" + (files.count > 1 ? " and \(files.count - 1) more" : "")
            // A linked book's files are fetched again; one that was removed would leave the list for good.
            let mend = book.link == nil ? "remove the book, then add its files again." : "play another book, then turn Keep on this iPhone off and on again in this book\u{2019}s menu."
            importProblem = none
                ? ("\u{201C}\(book.title)\u{201D} cannot be played", "None of its files can be read. They may be damaged. Your place and your marks are kept. To put it right, \(mend)")
                : ("Part of this book cannot be played", "\(names) of \u{201C}\(book.title)\u{201D} cannot be read, so Gleeman goes past \(files.count > 1 ? "them" : "it"). Your marks stay in their places. To put it right, \(mend)")
        }
        player.onOpen = { [weak self] book in
            self?.playingOn.opened()
            // Joined or split, the open book is closed for a moment: its panel waits for what comes of it.
            if let self, book != nil || !remaking { Task { await self.activity.opened(book) } }
            Task { await self?.readAlong.opened(book) }
        }
        Task {
            await log.write("launched")
            // Before the Library shows, so no fetch can have begun.
            await library.freeParts()
            await refresh()
            await takeInDocuments()
            // Not over one the listener asked for meanwhile.
            if let book = await library.latest(), library.hasAudio(book), asked == nil, player.book == nil {
                launchOpen = book.id
                // Cut short by one they asked for, or open already: that is their doing.
                if await !player.open(book) { launchOpen = nil }
            }
            launched = true
            // Beside the rest: with many books it takes a while.
            Task(priority: .utility) {
                await findSeries()
                await findChapters()
                await MapDoor.knowKept(in: library)
            }
            // Early, as the open book's words and the charger wait on it.
            await marking.checkTranscriber()
            await syncFolders()
            await refreshMarks()
            settleTips()
            rating.settle()
            stats.celebrateIfDue(playing: player.isPlaying, covered: showingCover)
            await emptyBin()
            for start in extensions.onStart { start(self) }
            await marking.findMissingWords()
        }
    }

    /// Reads the library and what goes with it again. Asked for while one is being read, everyone waits for the same next one.
    func refresh() async {
        if let nextRefresh { return await nextRefresh.value }
        let before = lastRefresh
        let task = Task {
            await before?.value
            nextRefresh = nil
            await reread()
        }
        nextRefresh = task
        lastRefresh = task
        await task.value
    }
    @ObservationIgnored private var nextRefresh: Task<Void, Never>?
    @ObservationIgnored private var lastRefresh: Task<Void, Never>?

    private func reread() async {
        let all = await library.books(), linked = await library.folders()
        let seconds = await places.seconds(for: all.map(\.id))
        // Asks for each file whether it is here, which takes a while with many.
        let gone = await Task.detached { [library] in Set(all.filter { $0.link != nil && !library.hasAudio($0) }.map(\.id)) }.value
        if books != all { books = all }
        if progress != seconds { progress = seconds }
        comeback.keep(only: Set(all.map(\.id)))
        folders = linked
        if away != gone { away = gone }
        // The Library shows now: reading the maps and the removed books takes longer with many.
        loaded = true
        let unread = all.filter { castKinds[$0.id] == nil }
        if !unread.isEmpty {
            let read = await Task.detached { [library] in unread.map { ($0.id, MapDoor($0, in: library).kind) } }.value
            for (id, kind) in read where castKinds[id] == nil { castKinds[id] = .some(kind) }
        }
        removed = await library.removedBooks()
        await stats.refresh(books: all, marks: marks)
    }

    /// Books added before their series could be read are asked once what series they belong to.
    private func findSeries() async {
        let found = await SeriesFinder(library: library) { try await AVBookReader().series(of: $0) }.run()
        // Kept here before, by a Gleeman that did not see the series of an MP3.
        UserDefaults.standard.removeObject(forKey: "seriesAsked")
        guard found > 0 else { return }
        await log.write("series found", ["books": String(found)])
        await refresh()
    }

    private var chapterFinder: ChapterFinder { ChapterFinder(library: library) { try await AVBookReader().chapters(of: $0) } }

    /// Books added before all chapters could be read are asked once for theirs. The open book, and one whose words are held, are left
    /// for when they are next opened.
    private func findChapters() async {
        let found = await chapterFinder.run { [weak self] ids in
            await MainActor.run { ids.filter { self?.player.book?.id == $0 || WordsFromAudio.shared.holds($0) } }
        }
        guard !found.isEmpty else { return }
        await log.write("chapters found", ["books": String(found.count)])
        await refresh()
    }

    /// A book about to be opened, or to have its words made: with all its chapters, so that nothing is counted by the old ones.
    func withChapters(_ book: Book) async -> Book {
        // What is held of it is counted by the chapters it had.
        if await library.chaptersCanChange(book.id) { await WordsFromAudio.shared.letGo(self, book.id) }
        let now = await chapterFinder.fill(book)
        guard now.chapters.count != book.chapters.count else { return book }
        await log.write("chapters found", ["books": "1", "chapters": String(now.chapters.count)])
        await refresh()
        return now
    }

    /// "Book 2 · Sherlock Holmes", for a book that says its series.
    func seriesLine(_ book: Book, numberFirst: Bool = true) -> String? {
        guard let name = book.series, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        guard let number = book.seriesNumber else { return name }
        return numberFirst ? "Book \(numberWords(number)) · \(name)" : "\(name) · Book \(numberWords(number))"
    }

    /// How far into a book the listener is, from 0 to 1.
    func fraction(of book: Book) -> Double {
        if book.finished { return 1 }
        let seconds = book.id == player.book?.id ? player.place : progress[book.id] ?? 0
        return book.duration > 0 ? min(1, seconds / book.duration) : 0
    }

    func seconds(into book: Book) -> Double {
        book.id == player.book?.id ? player.place : progress[book.id] ?? 0
    }

    /// How long a book is: by its files, or as its server says before they are here.
    func duration(of book: Book) -> Double { book.duration > 0 ? book.duration : book.link?.seconds ?? 0 }

    /// Back to the beginning, for hearing a finished book again. It stays finished, so the year's count does not lose it.
    func rewind(_ book: Book) async {
        for told in extensions.onRewind { told(self, book) }
        if player.book?.id == book.id { player.seek(to: 0, why: "listen again") } else { try? await places.save(Place(), for: book.id) }
    }

    /// Opens a book on the cover screen, without starting it.
    func open(_ book: Book) async {
        playingOn.stay(why: "another book")
        player.chosen(book.id)
        asked = book.id
        guard let book = await ready(book), asked == book.id else { return }
        if justFinished != book.id { justFinished = nil }
        await player.open(book)
        await refreshMarks()
        // Removed, or another chosen, while it was opened.
        guard player.book?.id == book.id else { return }
        showingCover = true
        await tidyCopies()
    }

    /// Starts a book from the library without opening it.
    func play(_ book: Book) async {
        playingOn.stay(why: "another book")
        player.chosen(book.id)
        asked = book.id
        guard let book = await ready(book), asked == book.id else { return }
        justFinished = nil
        await player.open(book, play: true)
        await refreshMarks()
        await tidyCopies()
    }

    /// Plays a stretch already heard, on Previously's playhead. A book that is not in the player is opened there first, at its place.
    func hear(_ book: Book, _ range: ClosedRange<Double>) {
        guard !isGone(book.id) else { return }
        playingOn.stay(why: "previously")
        if player.book?.id == book.id { return previously.play(self, book, range) }
        asked = book.id
        Task {
            guard let here = await ready(book), asked == book.id else { return }
            justFinished = nil
            await player.open(here)
            await refreshMarks()
            guard asked == book.id, player.book?.id == book.id else { return }
            previously.play(self, here, range)
        }
    }

    /// Opens a book's own page, over the library and under the player.
    func showPage(_ book: Book) {
        showingCover = false
        if stats.path.last != .book(book.id) { stats.path.append(.book(book.id)) }
    }

    /// Opens a book at a place in it, on the playing screen.
    func open(_ book: Book, at seconds: Double) async {
        await open(book)
        if player.book?.id == book.id { player.seek(to: seconds, why: "chapter list") }
    }

    /// A book's cover is read again after its file has been fetched.
    func forgetCover(_ id: UUID) {
        noCover.remove(id)
        for size in CoverSize.allCases { covers.removeObject(forKey: Self.key(id, size)) }
        looks[id] = nil
        CoverLayers.shared.forget(id)
        coversChanged += 1
    }

    private static func key(_ id: UUID, _ size: CoverSize) -> NSString { "\(id.uuidString) \(size.rawValue)" as NSString }

    func remove(_ book: Book) async {
        await player.close(book.id)
        // Its newest words are kept with its map.
        await WordsFromAudio.shared.letGo(self, book.id)
        do {
            let whole = try await library.remove(book.id)
            forgetCover(book.id)
            await log.write("book removed", ["kept whole": String(whole)])
            if !whole { importProblem = Self.notAllKept }
        } catch {
            importProblem = ("\u{201C}\(book.title)\u{201D} was not removed", "What you kept of it could not be saved first. Check there is a little room on the iPhone, then try again.")
            await log.write("remove failed", ["why": "\(error)"])
        }
        await refresh()
        await refreshMarks()
    }

    /// Said when there was no room for the words and people of a removed book.
    static let notAllKept = ("Not all of the book map could be kept", "There was no room for the people Gleeman found. What you added, your marks and your place are kept.")

    /// Marks a month in the bin go for good, unless something still has to hear of them first.
    func emptyBin() async {
        for may in extensions.mayEmptyBin { guard await may(self) else { return } }
        try? await marks.emptyBin(now: .now)
    }

    /// A book no longer here, with only its marks or map kept. It cannot be played.
    func isGone(_ id: UUID) -> Bool { removed.contains { $0.id == id } }

    /// Deletes what was kept of a removed book, for good. The marks first: while anything is left it stays listed, to try again.
    func forget(_ gone: RemovedBook) async {
        await CastLoad.settled(gone.id)
        // Added again while the question was up: it is a book here, and nothing of it goes.
        guard await library.book(gone.id) == nil else { return await refresh() }
        do {
            // Marks that cannot be read can still be deleted.
            let kept = (try? await marks.all(for: gone.id))?.marks.map(\.id) ?? []
            for told in extensions.onForget { await told(self, kept) }
            try await marks.forget(gone.id)
            try await library.forget(gone.id)
            await log.write("removed book forgotten")
        } catch {
            importProblem = ("Not all of it could be deleted", "Try again in a moment.")
            await log.write("forget failed", ["why": "\(error)"])
        }
        HeardWords.forget()
        MapDoor.forget()
        clearOutbox(of: gone.book)
        forgetCover(gone.id)
        castKinds[gone.id] = nil
        Settings.mapsBehind.remove(gone.id)
        await refresh()
        // With none left there is no list to go back to.
        if removed.isEmpty { stats.path.removeAll { $0 == .removed || $0 == .gone(gone.id) } }
        await refreshMarks()
    }

    /// The switch in Settings. Off hides every map and looks for nobody; nothing is deleted. On again, the people in what was
    /// heard meanwhile are looked for, the open book's first.
    func setBookMaps(_ on: Bool) {
        guard on != bookMaps else { return }
        bookMaps = on
        Settings.bookMaps = on
        mapsUsed += 1
        if on { StoryService.shared.catchUp(self) }
        Task {
            await log.write("book maps", ["on": String(on)])
            if let open = player.book { await comeback.prepare(self, open, again: true) }
        }
    }

    /// A book's story was made: its book rule may have changed.
    func storyMade(_ id: UUID, kind: CastShown) {
        castKinds[id] = .some(kind)
    }

    /// The listener's Show Cast switch for a book: on or off, whatever its book rule says. Choosing what the rule gives
    /// keeps no choice, so the book follows its rule again. While the rule is undecided every choice is kept.
    func setShowCast(_ book: Book, _ on: Bool) async {
        let kind = castKinds[book.id] ?? nil
        let kept: Bool? = (kind == .on && on) || (kind == .off && !on) ? nil : on
        try? await library.update(book.id) { $0.showCast = kept }
        if player.book?.id == book.id { player.setShowCast(kept) }
        await log.write("show cast", ["on": String(on)])
        await refresh()
        if let open = player.book, open.id == book.id { await comeback.prepare(self, open, again: true) }
    }

    func setFinished(_ book: Book, _ finished: Bool) async {
        if !finished {
            if player.book?.id == book.id { player.pause(); player.seek(to: 0, why: "marked not finished") }
            try? await places.save(Place(), for: book.id)
        }
        try? await library.update(book.id) { $0.setFinished(finished) }
        await tidyCopies()
    }

    /// The size of the books on this phone, in bytes.
    func storage() async -> Int64 {
        let folder = library.root.appending(path: "Books")
        return await Task.detached {
            var total: Int64 = 0
            let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
            while let url = files?.nextObject() as? URL { total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            return total
        }.value
    }

    func look(for book: Book) -> Look {
        if let look = looks[book.id] { return look }
        let look = cover(for: book)?.look() ?? Look.drawn(for: book.title)
        looks[book.id] = look
        return look
    }

    func refreshMarks() async {
        allMarks = await marks.all()
        guard let book = player.book else { openMarks = []; return }
        openMarks = (try? await marks.marks(for: book.id)) ?? []
    }

    /// The file a place in a book is in, and where that file starts: for the open book or any other one whose audio is here.
    func file(of book: Book, at seconds: Double) -> (url: URL, start: Double)? {
        if book.id == player.book?.id { return player.file(at: seconds) }
        guard !book.files.isEmpty, library.hasAudio(book) else { return nil }
        let index = book.locate(seconds).file
        return (library.folder(for: book.id).appending(path: book.files[index].name), book.offset(ofFile: index))
    }

    /// Adds files to the library. Files that are parts of one book become one book. Says plainly why one was refused,
    /// in an alert unless `quietly`, when the last refusal is only answered.
    @discardableResult func add(_ urls: [URL], move: Bool, quietly: Bool = false) async -> (title: String, message: String)? {
        var refusal: (title: String, message: String)?
        func refuse(_ why: (title: String, message: String), told: Bool = false) { refusal = why; if !quietly, !told { importProblem = why } }
        let open = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer { for url in open { url.stopAccessingSecurityScopedResource() } }
        let back = await Importer(library: library, reader: AVBookReader()).giveBack(urls, move: move)
        for book in back.books {
            forgetCover(book.id)
            await log.write("audio given back", ["files": String(book.files.count), "whole": String(library.hasAudio(book))])
        }
        for (url, why) in back.failed {
            later.insert(url)
            if noRoomLeft(why) { noRoom.insert(url) }
            refuse(("This file could not be added", "\u{201C}\(url.lastPathComponent)\u{201D}: \(plainReason(why))"), told: toldLater([url], again: move))
            await log.write("audio not given back", ["why": "\(why)"])
        }
        var groups = await books(in: back.left)[...]
        while let group = groups.popFirst() {
            let name = group.count == 1 ? group[0].lastPathComponent : "\(group[0].lastPathComponent) and \(group.count - 1) more"
            do {
                let book = group.count == 1 ? try await Importer(library: library, reader: AVBookReader()).add(group[0], move: move)
                    : try await Importer(library: library, reader: AVBookReader(precise: true)).add(together: group, move: move)
                await log.write("book added", ["chapters": String(book.chapters.count), "files": String(book.files.count), "hours": String(format: "%.1f", book.duration / 3600)])
            } catch ImportError.protected {
                refuse(("This file is protected", "\u{201C}\(name)\u{201D} has copy protection, so Gleeman cannot play it. Gleeman plays files without it, such as M4B and MP3."))
                await log.write("book refused", ["why": "protected"])
            } catch ImportError.notAudio {
                refuse(("This file could not be added", "\u{201C}\(name)\u{201D} is not an audio file Gleeman can play."))
                await log.write("book refused", ["why": "not audio"])
            } catch ImportError.alreadyHere {
                await log.write("book refused", ["why": "already here"])
                // New ones among them are added by themselves.
                let new = await Importer(library: library, reader: AVBookReader()).new(group)
                if new.isEmpty { refusal = ("Already in your library", "") } else if new.count < group.count { groups.append(new) }
                if move, let kept = await Importer(library: library, reader: AVBookReader()).clearCopies(group).first {
                    // Not deleted, and the listener is told why it is still there.
                    refuse(("Already in your library", "\u{201C}\(kept.lastPathComponent)\u{201D} is not quite the same as the copy in your library, so it was not deleted. One of the two may be damaged. To use this one, remove the book and add this file. Your place and your marks are kept."))
                    await log.write("copy kept", ["why": "not the same"])
                }
            } catch {
                later.formUnion(group)
                if noRoomLeft(error) { noRoom.formUnion(group) }
                refuse(("This file could not be added", "\u{201C}\(name)\u{201D}: \(plainReason(error))"), told: toldLater(group, again: move))
                await log.write("book refused", ["why": "\(error)"])
            }
        }
        await refresh()
        return refusal
    }

    /// Sorts files into books: files in one folder that are numbered parts of the same thing are one book, in order.
    private func books(in urls: [URL]) async -> [[URL]] {
        var all: [[URL]] = []
        for same in Dictionary(grouping: urls, by: { $0.deletingLastPathComponent().path }).values {
            guard same.count > 1 else { all.append(same); continue }
            var parts: [Part] = []
            for url in same {
                let found = try? await AVBookReader().read(url)
                // A file with only a title of its own does not name a book.
                parts.append(Part(name: url.lastPathComponent, album: found?.title == found?.part ? nil : found?.title, track: found?.track))
            }
            let files = Dictionary(same.map { ($0.lastPathComponent, $0) }) { first, _ in first }
            for group in Parts.groups(parts) { all.append(group.compactMap { files[$0.name] }) }
        }
        return all.sorted { $0[0].lastPathComponent.compare($1[0].lastPathComponent, options: .numeric) == .orderedAscending }
    }

    /// Files dropped into the app's folder in Files are moved into the library.
    func takeInDocuments() async {
        guard !takingIn else { return }
        takingIn = true
        defer { takingIn = false }
        let files = FileManager.default
        let found = (try? files.contentsOfDirectory(at: .documentsDirectory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? []
        var ready: [URL] = []
        for url in found where ["m4b", "m4a", "mp3", "aax"].contains(url.pathExtension.lowercased()) {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = values?.fileSize ?? 0
            // A file still being copied in is left for the next look.
            if let changed = values?.contentModificationDate, changed.timeIntervalSinceNow > -5 { continue }
            // An empty file is a copy that failed. It is no one's book.
            if size == 0 { try? files.removeItem(at: url); await log.write("empty file removed"); continue }
            // A file refused once is not tried, or complained about, again.
            if refused.contains("\(url.lastPathComponent)|\(size)") { continue }
            ready.append(url)
        }
        // One taken away and put back is answered again.
        saidLater = saidLater.filter { files.fileExists(atPath: $0.path) }
        guard !ready.isEmpty else { return }
        noRoom.subtract(ready)
        later.subtract(ready)
        await add(ready, move: true)
        // One that could not be added for now is tried again the next time. Only one that is no book is not.
        for url in ready where !later.contains(url) && files.fileExists(atPath: url.path) {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            refused.insert("\(url.lastPathComponent)|\(size)")
        }
        UserDefaults.standard.set(Array(refused), forKey: "refusedFiles")
    }

    /// A book's cover, read no larger than it is drawn.
    func cover(for book: Book, _ size: CoverSize = .whole) -> UIImage? {
        guard book.hasCover else { return nil }
        let key = Self.key(book.id, size)
        if let cover = covers.object(forKey: key) { return cover }
        // One that could not be read is not read again at every drawing.
        guard !noCover.contains(book.id) else { return nil }
        let cover = CoverPicture.read(library.home(for: book.id).appending(path: "cover.jpg"), side: size.side).map { UIImage(cgImage: $0).trimmed() }
        if let cover, let picture = cover.cgImage { covers.setObject(cover, forKey: key, cost: picture.bytesPerRow * picture.height) } else { noCover.insert(book.id) }
        return cover
    }
}

/// How large a cover is drawn: in a row, as a tile, or across the screen.
enum CoverSize: Int, CaseIterable {
    case row = 480, tile = 800, whole = 0

    var side: Int { self == .whole ? CoverPicture.side : rawValue }

    /// The one to read for so many points across.
    init(points: CGFloat) { self = points <= 120 ? .row : points <= 210 ? .tile : .whole }
}

/// What each event says about the phone at the time.
@MainActor private func phoneState() -> [String: String] {
    let device = UIDevice.current, app = UIApplication.shared
    device.isBatteryMonitoringEnabled = true
    return [
        "app": ["active", "inactive", "background"][app.applicationState.rawValue],
        "locked": app.isProtectedDataAvailable ? "no" : "yes",
        "battery": device.batteryLevel.formatted(.number.precision(.fractionLength(2))),
    ]
}
