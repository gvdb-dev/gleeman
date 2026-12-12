import GleemanKit
import SwiftUI
import UIKit

/// The few things the listener can set. Kept in UserDefaults.
@MainActor enum Settings {
    private static let saved = UserDefaults.standard

    static func register() {
        saved.register(defaults: ["skipBack": 30.0, "skipForward": 30.0, "defaultSpeed": 1.0, "restartEarlier": true, "markLength": 30.0, "markSound": true, "nextTrackMarks": false, "sleepDefault": 30, "evenVolume": false])
    }

    static var skipBack: Double { saved.double(forKey: "skipBack") }
    static var skipForward: Double { saved.double(forKey: "skipForward") }
    static var defaultSpeed: Double {
        get { saved.double(forKey: "defaultSpeed") }
        set { saved.set(newValue, forKey: "defaultSpeed") }
    }
    static var restartEarlier: Bool { saved.bool(forKey: "restartEarlier") }
    static var markLength: Double { saved.double(forKey: "markLength") }
    static var markSound: Bool { saved.bool(forKey: "markSound") }
    static var nextTrackMarks: Bool { saved.bool(forKey: "nextTrackMarks") }
    static var sleepDefault: Int { saved.integer(forKey: "sleepDefault") }
    static var evenVolume: Bool { saved.bool(forKey: "evenVolume") }
    /// The sounds chosen for all books and for narrators.
    static var sounds: SoundChoices {
        get { saved.data(forKey: "sounds").flatMap { try? JSONDecoder().decode(SoundChoices.self, from: $0) } ?? SoundChoices() }
        set { saved.set(try? JSONEncoder().encode(newValue), forKey: "sounds") }
    }
}

/// Everything the screens share: the library, the player and the marks.
@MainActor @Observable final class Model {
    /// Nil if the library file is there and cannot be read. Nothing is overwritten in that case.
    static let shared: Model? = try? Model()
    static var root: URL { URL.applicationSupportDirectory.appending(path: "Gleeman") }

    let library: Library
    let places: PlaceStore
    let marks: MarkStore
    let log: EventLog
    let player: BookPlayer
    let activity = LiveActivity()
    /// What has been added to the app; nothing, in the open app.
    let extensions = AppExtensions()
    @ObservationIgnored private(set) var marking: Marking!

    private(set) var books: [Book] = []
    /// False until the library has been read once, so the empty screen is not shown by mistake.
    private(set) var loaded = false
    /// The marks of the open book, for the progress line and the count.
    private(set) var openMarks: [Mark] = []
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
    /// A message for the listener about a file that could not be added.
    var importProblem: (title: String, message: String)?
    /// The book that has just played to its end, while the cover screen says so.
    var justFinished: UUID?
    /// Whether the cover screen is up.
    var showingCover = false
    /// Seconds into each book, for the library's rings and shelf.
    private(set) var progress: [UUID: Double] = [:]
    /// False on a phone, or for a language, that cannot turn speech into words.
    var canTranscribe = false
    @ObservationIgnored private var covers: [UUID: UIImage] = [:]
    @ObservationIgnored private var looks: [UUID: Look] = [:]
    @ObservationIgnored private var edges: [UUID: UIImage] = [:]
    @ObservationIgnored private var takingIn = false
    @ObservationIgnored private var refused = Set(UserDefaults.standard.stringArray(forKey: "refusedFiles") ?? [])

    private init() throws {
        Settings.register()
        let root = Self.root
        library = try Library(folder: root)
        places = PlaceStore(folder: root)
        marks = MarkStore(folder: root)
        log = EventLog(file: root.appending(path: "events.jsonl")) { await phoneState() }
        player = BookPlayer(library: library, places: places, log: log)
        marking = Marking(model: self)
        installExtensions(into: extensions)
        player.onItem = { [extensions] item, book in for prepare in extensions.onItem { await prepare(item, book) } }
    }

    func start() {
        MarkIntent.run = { [weak self] source, pressed in await self?.marking.mark(from: source, pressed: pressed) }
        player.onPlay = { [weak self] in self?.justFinished = nil; Task { await self?.activity.show(why: "play") } }
        player.onPause = { [weak self] in Task { await self?.activity.paused() } }
        player.onNextTrack = { [weak self] pressed in
            guard let self else { return }
            if Settings.nextTrackMarks { Task { await self.marking.mark(from: .headphones, pressed: pressed) } } else { self.player.nextChapter() }
        }
        player.onChange = { [weak self] in Task { await self?.refresh() } }
        player.onFinish = { [weak self] book in self?.justFinished = book.id }
        Task {
            await log.write("launched")
            await refresh()
            await takeInDocuments()
            await readSeries()
            if let book = await library.latest() { await player.open(book) }
            await refreshMarks()
            try? await marks.emptyBin(now: .now)
            for start in extensions.onStart { start(self) }
            await marking.findMissingWords()
        }
    }

    func refresh() async {
        let all = await library.books()
        var seconds: [UUID: Double] = [:]
        for book in all { seconds[book.id] = await places.place(for: book.id).seconds }
        books = all
        progress = seconds
        loaded = true
    }

    /// Books added before series were read are asked once what series they belong to.
    func readSeries() async {
        var asked = Set(UserDefaults.standard.stringArray(forKey: "seriesAsked") ?? [])
        var changed = false
        for book in await library.books() where !asked.contains(book.id.uuidString) {
            asked.insert(book.id.uuidString)
            guard book.series == nil, let file = book.files.first,
                  let found = try? await AVBookReader().read(library.folder(for: book.id).appending(path: file.name)), let name = found.series else { continue }
            try? await library.update(book.id) { $0.series = name; $0.seriesNumber = found.seriesNumber }
            changed = true
        }
        UserDefaults.standard.set(Array(asked), forKey: "seriesAsked")
        if changed { await refresh() }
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

    /// Opens a book on the cover screen, without starting it.
    func open(_ book: Book) async {
        if justFinished != book.id { justFinished = nil }
        await player.open(book)
        await refreshMarks()
        showingCover = true
    }

    /// Starts a book from the library without opening it.
    func play(_ book: Book) async {
        justFinished = nil
        await player.open(book)
        await refreshMarks()
        player.play()
    }

    func remove(_ book: Book) async {
        if player.book?.id == book.id { await player.close() }
        try? await library.remove(book.id)
        covers[book.id] = nil
        edges[book.id] = nil
        looks[book.id] = nil
        await log.write("book removed")
        await refresh()
        await refreshMarks()
    }

    func setFinished(_ book: Book, _ finished: Bool) async {
        if !finished {
            if player.book?.id == book.id { player.pause(); player.seek(to: 0) }
            try? await places.save(Place(), for: book.id)
        }
        try? await library.update(book.id) { $0.finished = finished }
        await refresh()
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

    /// The top sliver of a cover, to carry it up behind the clock.
    func topEdge(for book: Book) -> UIImage? {
        if let edge = edges[book.id] { return edge }
        guard let cover = cover(for: book)?.cgImage else { return nil }
        let slice = cover.cropping(to: CGRect(x: 0, y: 0, width: cover.width, height: max(2, cover.height / 50))).map { UIImage(cgImage: $0) }
        edges[book.id] = slice
        return slice
    }

    func look(for book: Book) -> Look {
        if let look = looks[book.id] { return look }
        let look = cover(for: book)?.look() ?? Look.drawn(for: book.title)
        looks[book.id] = look
        return look
    }

    func refreshMarks() async {
        guard let book = player.book else { openMarks = []; return }
        openMarks = (try? await marks.marks(for: book.id)) ?? []
    }

    /// Adds files to the library, each as its own book. Says plainly why one was refused.
    func add(_ urls: [URL], move: Bool) async {
        let importer = Importer(library: library, reader: AVBookReader())
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let name = url.lastPathComponent
            do {
                let book = try await importer.add(url, move: move)
                await log.write("book added", ["chapters": String(book.chapters.count), "hours": String(format: "%.1f", book.duration / 3600)])
            } catch ImportError.protected {
                importProblem = ("This file is protected", "\u{201C}\(name)\u{201D} has copy protection, so Gleeman cannot play it. Gleeman plays files without it, such as M4B and MP3.")
                await log.write("book refused", ["why": "protected"])
            } catch ImportError.notAudio {
                importProblem = ("This file could not be added", "\u{201C}\(name)\u{201D} is not an audio file Gleeman can play.")
                await log.write("book refused", ["why": "not audio"])
            } catch ImportError.alreadyHere {
                await log.write("book refused", ["why": "already here"])
                if move { try? FileManager.default.removeItem(at: url) }
            } catch {
                importProblem = ("This file could not be added", "\u{201C}\(name)\u{201D}: \(error.localizedDescription)")
                await log.write("book refused", ["why": "\(error)"])
            }
        }
        await refresh()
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
        guard !ready.isEmpty else { return }
        await add(ready, move: true)
        for url in ready where files.fileExists(atPath: url.path) {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            refused.insert("\(url.lastPathComponent)|\(size)")
        }
        UserDefaults.standard.set(Array(refused), forKey: "refusedFiles")
    }

    func cover(for book: Book) -> UIImage? {
        guard book.hasCover else { return nil }
        if let cover = covers[book.id] { return cover }
        let cover = UIImage(contentsOfFile: library.folder(for: book.id).appending(path: "cover.jpg").path)?.trimmed()
        covers[book.id] = cover
        return cover
    }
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
